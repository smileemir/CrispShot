import AppKit
import Foundation
import UniformTypeIdentifiers

/// Orchestrates multi-monitor overlay windows, instant screen freeze, lossless PNG export,
/// clipboard transfer, and seamless handoff to studio-quality video recording.
@MainActor
public final class OverlayCoordinator {
    private let captureEngine = ScreenCaptureEngine()
    private let pipeline = LosslessImagePipeline()

    private var overlayWindows: [OverlayWindow] = []
    private var canvasViews: [OverlayCanvasView] = []
    private var isCapturing = false

    public var onSavedFile: ((URL) -> Void)?
    public var onStartScrollCapture: ((CapturedDisplay, CGRect) -> Void)?
    public var onStartVideoRecording: ((CapturedDisplay, CGRect) -> Void)?

    public init() {}

    public var isOverlayActive: Bool {
        !overlayWindows.isEmpty
    }

    /// Freezes all connected displays instantaneously at 100% native physical pixels and presents the selection overlay.
    public func startInteractiveCapture(mode: OverlayMode = .screenshot) {
        guard !isCapturing else { return }

        if isOverlayActive {
            overlayWindows.first?.makeKeyAndOrderFront(nil)
            return
        }

        // Hide any previous toast immediately so it can never be photographed
        ToastHUD.shared.hideImmediately()

        isCapturing = true
        let showsCursor = (mode == .screenshot) ? AppSettings.shared.showCursor : false

        Task { @MainActor in
            defer { self.isCapturing = false }
            do {
                let displays = try await self.captureEngine.captureAllDisplays(showsCursor: showsCursor)
                self.presentOverlays(for: displays, mode: mode)
            } catch ScreenCaptureError.permissionDenied {
                self.promptScreenRecordingPermission()
            } catch {
                self.presentErrorAlert(message: error.localizedDescription)
            }
        }
    }

    /// Instantly captures the screen under the mouse cursor at 100% lossless full resolution and copies to clipboard.
    public func captureFullScreenToClipboard() {
        guard !isCapturing else { return }
        ToastHUD.shared.hideImmediately()
        isCapturing = true
        let showsCursor = AppSettings.shared.showCursor
        let dpiMode = AppSettings.shared.dpiMode

        Task { @MainActor in
            defer { self.isCapturing = false }
            do {
                let displays = try await self.captureEngine.captureAllDisplays(showsCursor: showsCursor)
                let mouseLoc = NSEvent.mouseLocation
                let target = displays.first(where: { $0.screenFrame.contains(mouseLoc) }) ?? displays[0]

                let fullSelection = CGRect(origin: .zero, size: target.screenFrame.size)
                let exported = try self.pipeline.renderLossless(
                    sourceImage: target.cgImage,
                    displayPointSize: target.screenFrame.size,
                    backingScaleFactor: target.backingScaleFactor,
                    selectionInPoints: fullSelection,
                    annotations: [],
                    dpiMode: dpiMode
                )
                try self.pipeline.copyToClipboard(exported)
                self.playFeedbackSound(named: "Glass")
                ToastHUD.shared.show(
                    title: L10n.toastFullScreenCopiedTitle,
                    subtitle: "\(exported.pixelWidth) × \(exported.pixelHeight) px • \(L10n.losslessTag) • \(Int(exported.dpi)) DPI",
                    onScreen: self.screen(for: target.displayID)
                )
            } catch ScreenCaptureError.permissionDenied {
                self.promptScreenRecordingPermission()
            } catch {
                self.presentErrorAlert(message: error.localizedDescription)
            }
        }
    }

    public func dismissOverlays() {
        for window in overlayWindows {
            window.orderOut(nil)
            window.close()
        }
        overlayWindows.removeAll()
        canvasViews.removeAll()
        NSCursor.arrow.set()
    }

    private func presentOverlays(for displays: [CapturedDisplay], mode: OverlayMode) {
        dismissOverlays()

        let mouseLoc = NSEvent.mouseLocation
        var primaryWindow: OverlayWindow?

        for display in displays {
            let window = OverlayWindow(screenFrame: display.screenFrame)
            let canvas = OverlayCanvasView(capturedDisplay: display, mode: mode)
            canvas.delegate = self
            window.contentView = canvas
            window.orderFrontRegardless()

            overlayWindows.append(window)
            canvasViews.append(canvas)

            if display.screenFrame.contains(mouseLoc) {
                primaryWindow = window
            }
        }

        NSApp.activate(ignoringOtherApps: true)
        let targetWindow = primaryWindow ?? overlayWindows.first
        targetWindow?.makeKeyAndOrderFront(nil)
        if let canvas = targetWindow?.contentView {
            targetWindow?.makeFirstResponder(canvas)
        }
    }

    private func screen(for displayID: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { screen in
            guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return false
            }
            return CGDirectDisplayID(num.uint32Value) == displayID
        }
    }

    private func playFeedbackSound(named name: String) {
        guard AppSettings.shared.playSound else { return }
        NSSound(named: NSSound.Name(name))?.play()
    }

    private func promptScreenRecordingPermission() {
        ScreenCaptureEngine.requestScreenCapturePermission()

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.permissionTitle
        alert.informativeText = L10n.permissionMessage
        alert.addButton(withTitle: L10n.openSystemSettings)
        alert.addButton(withTitle: L10n.cancelButton)

        if alert.runModal() == .alertFirstButtonReturn {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    private func presentErrorAlert(message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.errorTitle
        alert.informativeText = message
        alert.addButton(withTitle: L10n.okButton)
        alert.runModal()
    }
}

// MARK: - OverlayCanvasViewDelegate

extension OverlayCoordinator: OverlayCanvasViewDelegate {
    func overlayCanvasDidActivateSelection(_ canvas: OverlayCanvasView) {
        for other in canvasViews where other !== canvas {
            other.clearSelectionFromOtherMonitor()
        }
    }

    func overlayCanvas(_ canvas: OverlayCanvasView, didRequestCopy selection: CGRect, annotations: [AnnotationItem]) {
        let display = canvas.capturedDisplay
        let dpiMode = AppSettings.shared.dpiMode

        do {
            let exported = try pipeline.renderLossless(
                sourceImage: display.cgImage,
                displayPointSize: canvas.bounds.size,
                backingScaleFactor: display.backingScaleFactor,
                selectionInPoints: selection,
                annotations: annotations,
                dpiMode: dpiMode
            )
            try pipeline.copyToClipboard(exported)
            dismissOverlays()
            playFeedbackSound(named: "Glass")
            ToastHUD.shared.show(
                title: L10n.toastCopiedTitle,
                subtitle: "\(exported.pixelWidth) × \(exported.pixelHeight) px • \(L10n.losslessTag) • \(Int(exported.dpi)) DPI",
                onScreen: screen(for: display.displayID)
            )
        } catch {
            dismissOverlays()
            presentErrorAlert(message: error.localizedDescription)
        }
    }

    func overlayCanvas(_ canvas: OverlayCanvasView, didRequestSaveDesktop selection: CGRect, annotations: [AnnotationItem]) {
        let display = canvas.capturedDisplay
        let dpiMode = AppSettings.shared.dpiMode
        let targetDir = AppSettings.shared.saveDirectoryURL

        do {
            let exported = try pipeline.renderLossless(
                sourceImage: display.cgImage,
                displayPointSize: canvas.bounds.size,
                backingScaleFactor: display.backingScaleFactor,
                selectionInPoints: selection,
                annotations: annotations,
                dpiMode: dpiMode
            )
            let savedURL = try pipeline.savePNG(exported, toDirectory: targetDir)
            onSavedFile?(savedURL)
            dismissOverlays()
            playFeedbackSound(named: "Pop")
            ToastHUD.shared.show(
                title: L10n.toastSavedTitle(savedURL.lastPathComponent),
                subtitle: "\(exported.pixelWidth) × \(exported.pixelHeight) px • \(L10n.losslessTag) • \(Int(exported.dpi)) DPI",
                symbolName: "arrow.down.circle.fill",
                onScreen: screen(for: display.displayID)
            )
        } catch {
            dismissOverlays()
            presentErrorAlert(message: error.localizedDescription)
        }
    }

    func overlayCanvas(_ canvas: OverlayCanvasView, didRequestSaveAs selection: CGRect, annotations: [AnnotationItem]) {
        let display = canvas.capturedDisplay
        let dpiMode = AppSettings.shared.dpiMode

        let exported: ExportedImageResult
        do {
            exported = try pipeline.renderLossless(
                sourceImage: display.cgImage,
                displayPointSize: canvas.bounds.size,
                backingScaleFactor: display.backingScaleFactor,
                selectionInPoints: selection,
                annotations: annotations,
                dpiMode: dpiMode
            )
        } catch {
            dismissOverlays()
            presentErrorAlert(message: error.localizedDescription)
            return
        }

        let targetScreen = screen(for: display.displayID)
        dismissOverlays()

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let defaultFilename = "CrispShot \(formatter.string(from: Date())).png"

        let savePanel = NSSavePanel()
        savePanel.title = L10n.savePanelTitle
        savePanel.nameFieldStringValue = defaultFilename
        savePanel.directoryURL = AppSettings.shared.saveDirectoryURL
        savePanel.allowedContentTypes = [.png]
        savePanel.canCreateDirectories = true
        savePanel.isExtensionHidden = false

        NSApp.activate(ignoringOtherApps: true)
        if savePanel.runModal() == .OK, let destinationURL = savePanel.url {
            do {
                try exported.pngData.write(to: destinationURL, options: .atomic)
                onSavedFile?(destinationURL)
                playFeedbackSound(named: "Pop")
                ToastHUD.shared.show(
                    title: L10n.toastSavedTitle(destinationURL.lastPathComponent),
                    subtitle: "\(exported.pixelWidth) × \(exported.pixelHeight) px • \(L10n.losslessTag) • \(Int(exported.dpi)) DPI",
                    symbolName: "arrow.down.circle.fill",
                    onScreen: targetScreen
                )
            } catch {
                presentErrorAlert(message: error.localizedDescription)
            }
        }
    }

    func overlayCanvas(_ canvas: OverlayCanvasView, didRequestStartScrollCapture selection: CGRect) {
        let display = canvas.capturedDisplay
        dismissOverlays()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            self?.onStartScrollCapture?(display, selection)
        }
    }

    func overlayCanvas(_ canvas: OverlayCanvasView, didRequestStartVideoRecording selection: CGRect) {
        let display = canvas.capturedDisplay
        dismissOverlays()
        // Slight tick so overlay window disappears before first video frame is sampled
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.onStartVideoRecording?(display, selection)
        }
    }

    func overlayCanvasDidCancel(_ canvas: OverlayCanvasView) {
        dismissOverlays()
    }
}
