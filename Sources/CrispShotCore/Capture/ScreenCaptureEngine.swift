import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

public struct CapturedDisplay: @unchecked Sendable {
    public let displayID: CGDirectDisplayID
    public let screenFrame: CGRect
    public let backingScaleFactor: CGFloat
    public let cgImage: CGImage
    public let colorSpace: CGColorSpace

    public var pixelWidth: Int { cgImage.width }
    public var pixelHeight: Int { cgImage.height }
}

public enum ScreenCaptureError: LocalizedError {
    case permissionDenied
    case noDisplaysFound
    case captureFailed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return L10n.permissionMessage
        case .noDisplaysFound:
            return "No active display found."
        case .captureFailed(let message):
            return message
        }
    }
}

/// Captures every connected display at 100% native physical backing pixel resolution
/// while preserving each display's native ICC color space (e.g. Display P3).
/// Uses the ultra-fast direct `SCScreenshotManager.captureScreenshot(rect:)` path on macOS 26+
/// to freeze the screen instantaneously without waiting on window enumeration.
public final class ScreenCaptureEngine {
    public init() {}

    public static func hasScreenCapturePermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    public static func requestScreenCapturePermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    public func captureAllDisplays(showsCursor: Bool) async throws -> [CapturedDisplay] {
        let screenInfoList: [(displayID: CGDirectDisplayID, frame: CGRect, cgBounds: CGRect, scale: CGFloat, pixelSize: CGSize)] =
            await MainActor.run {
                NSScreen.screens.compactMap { screen in
                    guard let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                        return nil
                    }
                    let displayID = CGDirectDisplayID(screenNumber.uint32Value)
                    let backingRect = screen.convertRectToBacking(NSRect(origin: .zero, size: screen.frame.size))
                    return (
                        displayID: displayID,
                        frame: screen.frame,
                        cgBounds: CGDisplayBounds(displayID),
                        scale: screen.backingScaleFactor,
                        pixelSize: CGSize(
                            width: backingRect.width.rounded(),
                            height: backingRect.height.rounded()
                        )
                    )
                }
            }

        guard !screenInfoList.isEmpty else {
            throw ScreenCaptureError.noDisplaysFound
        }

        // Fast path on macOS 26+ SDK (Swift 6.2+): direct display-rect capture skips window enumeration
        // for near-instant screen freeze (~15-30ms).
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            do {
                let fastResults = try await captureAllDisplaysFast(screenInfoList: screenInfoList, showsCursor: showsCursor)
                if !fastResults.isEmpty {
                    return fastResults
                }
            } catch {
                if !Self.hasScreenCapturePermission() {
                    throw ScreenCaptureError.permissionDenied
                }
                // Fall through to SCShareableContent path
            }
        }
        #endif

        // Standard ScreenCaptureKit path (macOS 14+ fallback)
        let shareableContent: SCShareableContent
        do {
            shareableContent = try await SCShareableContent.excludingDesktopWindows(
                false,
                onScreenWindowsOnly: true
            )
        } catch {
            if !Self.hasScreenCapturePermission() {
                throw ScreenCaptureError.permissionDenied
            }
            throw ScreenCaptureError.captureFailed(error.localizedDescription)
        }

        let myPID = ProcessInfo.processInfo.processIdentifier
        let excludedApps = shareableContent.applications.filter { $0.processID == myPID }

        var results: [CapturedDisplay] = []

        try await withThrowingTaskGroup(of: CapturedDisplay?.self) { group in
            for info in screenInfoList {
                guard let scDisplay = shareableContent.displays.first(where: { $0.displayID == info.displayID }) else {
                    continue
                }

                group.addTask {
                    try await self.captureSingleDisplay(
                        scDisplay: scDisplay,
                        excludedApps: excludedApps,
                        screenFrame: info.frame,
                        backingScaleFactor: info.scale,
                        targetPixelSize: info.pixelSize,
                        showsCursor: showsCursor
                    )
                }
            }

            for try await captured in group {
                if let captured {
                    results.append(captured)
                }
            }
        }

        guard !results.isEmpty else {
            throw ScreenCaptureError.noDisplaysFound
        }

        return results
    }

    #if compiler(>=6.2)
    @available(macOS 26.0, *)
    private func captureAllDisplaysFast(
        screenInfoList: [(displayID: CGDirectDisplayID, frame: CGRect, cgBounds: CGRect, scale: CGFloat, pixelSize: CGSize)],
        showsCursor: Bool
    ) async throws -> [CapturedDisplay] {
        var results: [CapturedDisplay] = []

        try await withThrowingTaskGroup(of: CapturedDisplay.self) { group in
            for info in screenInfoList {
                group.addTask {
                    let pixelWidth = max(1, Int(info.pixelSize.width))
                    let pixelHeight = max(1, Int(info.pixelSize.height))
                    let displayColorSpace = CGDisplayCopyColorSpace(info.displayID)

                    let config = SCScreenshotConfiguration()
                    config.width = pixelWidth
                    config.height = pixelHeight
                    config.showsCursor = showsCursor
                    config.displayIntent = .local
                    config.dynamicRange = .sdr
                    config.includeChildWindows = true

                    let output = try await SCScreenshotManager.captureScreenshot(
                        rect: info.cgBounds,
                        configuration: config
                    )
                    guard let rawImage = output.sdrImage else {
                        throw ScreenCaptureError.captureFailed("Empty SDR image returned.")
                    }

                    let (finalImage, finalColorSpace) = Self.tagColorSpace(rawImage, fallback: displayColorSpace)
                    return CapturedDisplay(
                        displayID: info.displayID,
                        screenFrame: info.frame,
                        backingScaleFactor: info.scale,
                        cgImage: finalImage,
                        colorSpace: finalColorSpace
                    )
                }
            }

            for try await captured in group {
                results.append(captured)
            }
        }

        return results
    }
    #endif

    private func captureSingleDisplay(
        scDisplay: SCDisplay,
        excludedApps: [SCRunningApplication],
        screenFrame: CGRect,
        backingScaleFactor: CGFloat,
        targetPixelSize: CGSize,
        showsCursor: Bool
    ) async throws -> CapturedDisplay {
        let filter = SCContentFilter(
            display: scDisplay,
            excludingApplications: excludedApps,
            exceptingWindows: []
        )

        let pixelWidth = max(1, Int(targetPixelSize.width))
        let pixelHeight = max(1, Int(targetPixelSize.height))
        let displayColorSpace = CGDisplayCopyColorSpace(scDisplay.displayID)

        let rawImage: CGImage
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let config = SCScreenshotConfiguration()
            config.width = pixelWidth
            config.height = pixelHeight
            config.showsCursor = showsCursor
            config.displayIntent = .local
            config.dynamicRange = .sdr
            config.includeChildWindows = true

            let output = try await SCScreenshotManager.captureScreenshot(
                contentFilter: filter,
                configuration: config
            )
            guard let sdrImage = output.sdrImage else {
                throw ScreenCaptureError.captureFailed("Empty SDR image returned.")
            }
            rawImage = sdrImage
        } else {
            rawImage = try await captureLegacySCStreamImage(
                filter: filter,
                pixelWidth: pixelWidth,
                pixelHeight: pixelHeight,
                showsCursor: showsCursor,
                displayColorSpace: displayColorSpace
            )
        }
        #else
        rawImage = try await captureLegacySCStreamImage(
            filter: filter,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            showsCursor: showsCursor,
            displayColorSpace: displayColorSpace
        )
        #endif

        let (finalImage, finalColorSpace) = Self.tagColorSpace(rawImage, fallback: displayColorSpace)
        return CapturedDisplay(
            displayID: scDisplay.displayID,
            screenFrame: screenFrame,
            backingScaleFactor: backingScaleFactor,
            cgImage: finalImage,
            colorSpace: finalColorSpace
        )
    }

    private func captureLegacySCStreamImage(
        filter: SCContentFilter,
        pixelWidth: Int,
        pixelHeight: Int,
        showsCursor: Bool,
        displayColorSpace: CGColorSpace
    ) async throws -> CGImage {
        let config = SCStreamConfiguration()
        config.width = pixelWidth
        config.height = pixelHeight
        config.scalesToFit = false
        config.showsCursor = showsCursor
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.shouldBeOpaque = true
        if let name = displayColorSpace.name {
            config.colorSpaceName = name
        } else {
            config.colorSpaceName = CGColorSpace.displayP3
        }

        return try await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: config
        )
    }

    private static func tagColorSpace(_ rawImage: CGImage, fallback: CGColorSpace) -> (CGImage, CGColorSpace) {
        if let imageCS = rawImage.colorSpace {
            return (rawImage, imageCS)
        } else if let tagged = rawImage.copy(colorSpace: fallback) {
            return (tagged, fallback)
        } else {
            return (rawImage, fallback)
        }
    }
}
