import AppKit
import ApplicationServices
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit

// MARK: - Translucent Blue Boundary Frame (Click-Through & Invisible to ScreenCaptureKit)

private final class ScrollBorderView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        let strokeRect = bounds.insetBy(dx: 1.0, dy: 1.0)
        ctx.setStrokeColor(NSColor(srgbRed: 0.14, green: 0.58, blue: 1.0, alpha: 0.65).cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(strokeRect)

        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.28).cgColor)
        ctx.setLineWidth(0.5)
        ctx.stroke(strokeRect.insetBy(dx: -0.75, dy: -0.75))
    }
}

private final class ScrollBorderWindow: NSWindow {
    init(appKitRect: CGRect) {
        let outerFrame = appKitRect.insetBy(dx: -2.0, dy: -2.0)
        super.init(
            contentRect: outerFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        setFrame(outerFrame, display: false)
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        sharingType = .none
        animationBehavior = .none
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = ScrollBorderView(frame: NSRect(origin: .zero, size: outerFrame.size))
    }
}

// MARK: - Floating Live Scroll Preview & Controls HUD (Excluded from Capture!)

private final class ScrollCaptureHUDPanel: NSPanel {
    var onEnableAccessibility: (() -> Void)?
    var onFinish: (() -> Void)?
    var onCancel: (() -> Void)?

    private let effectView = NSVisualEffectView()
    private let previewImageView = NSImageView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let sizeLabel = NSTextField(labelWithString: "")
    private let accessibilityBtn = NSButton()
    private let finishBtn = NSButton()
    private let cancelBtn = NSButton()

    private var dragStartMouse: CGPoint?
    private var dragStartOrigin: CGPoint?

    init(frame: CGRect) {
        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        sharingType = .none
        animationBehavior = .none
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        setupUI()
    }

    private func setupUI() {
        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.appearance = NSAppearance(named: .darkAqua)
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 12
        effectView.layer?.masksToBounds = true
        effectView.layer?.borderWidth = 1
        effectView.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        contentView = effectView

        let titleLabel = NSTextField(labelWithString: L10n.scrollCaptureTitle)
        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.alignment = .center

        previewImageView.imageScaling = .scaleProportionallyUpOrDown
        previewImageView.imageAlignment = .alignTop
        previewImageView.wantsLayer = true
        previewImageView.layer?.cornerRadius = 6
        previewImageView.layer?.masksToBounds = true
        previewImageView.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.35).cgColor
        previewImageView.layer?.borderWidth = 1
        previewImageView.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        previewImageView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            previewImageView.widthAnchor.constraint(equalToConstant: 152),
            previewImageView.heightAnchor.constraint(equalToConstant: 176)
        ])

        statusLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        statusLabel.textColor = NSColor.white.withAlphaComponent(0.86)
        statusLabel.alignment = .center
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.maximumNumberOfLines = 2

        sizeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        sizeLabel.textColor = NSColor(srgbRed: 0.38, green: 0.72, blue: 1.0, alpha: 1.0)
        sizeLabel.alignment = .center

        configurePillButton(accessibilityBtn, bg: NSColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 0.35), action: #selector(accessibilityClicked))
        setButtonTitle(accessibilityBtn, title: L10n.scrollEnableAuto, symbol: "hand.point.up.left.fill")
        accessibilityBtn.isHidden = true

        configurePillButton(finishBtn, bg: NSColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 0.96), action: #selector(finishClicked))
        configurePillButton(cancelBtn, bg: NSColor.white.withAlphaComponent(0.10), action: #selector(cancelClicked))

        setButtonTitle(finishBtn, title: L10n.scrollDoneButton, symbol: "checkmark")
        setButtonTitle(cancelBtn, title: L10n.cancelButton, symbol: "xmark")

        let bottomRow = NSStackView(views: [finishBtn, cancelBtn])
        bottomRow.orientation = .horizontal
        bottomRow.distribution = .fillEqually
        bottomRow.spacing = 6

        let stack = NSStackView(views: [
            titleLabel,
            previewImageView,
            sizeLabel,
            statusLabel,
            accessibilityBtn,
            bottomRow
        ])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 7
        stack.translatesAutoresizingMaskIntoConstraints = false
        effectView.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: effectView.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: effectView.bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -10),
            accessibilityBtn.widthAnchor.constraint(equalToConstant: 152),
            accessibilityBtn.heightAnchor.constraint(equalToConstant: 26),
            bottomRow.widthAnchor.constraint(equalToConstant: 152),
            finishBtn.heightAnchor.constraint(equalToConstant: 28),
            cancelBtn.heightAnchor.constraint(equalToConstant: 28)
        ])
    }

    private func configurePillButton(_ btn: NSButton, bg: NSColor, action: Selector) {
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 7
        btn.layer?.backgroundColor = bg.cgColor
        btn.target = self
        btn.action = action
        btn.imagePosition = .imageLeading
        btn.contentTintColor = .white
        btn.translatesAutoresizingMaskIntoConstraints = false
    }

    private func setButtonTitle(_ btn: NSButton, title: String, symbol: String) {
        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
            .withSymbolConfiguration(cfg)
        btn.attributedTitle = NSAttributedString(
            string: " \(title)",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
        )
    }

    func update(
        thumbnail: CGImage?,
        pixelWidth: Int,
        pixelHeight: Int,
        scale: CGFloat,
        needsAccessibility: Bool,
        statusText: String
    ) {
        if let thumb = thumbnail {
            previewImageView.image = NSImage(cgImage: thumb, size: NSSize(width: thumb.width, height: thumb.height))
        }
        let scaleStr = scale > 1.0 ? " • \(Int(scale.rounded()))x" : ""
        sizeLabel.stringValue = "\(pixelWidth) × \(pixelHeight) px\(scaleStr)"
        statusLabel.stringValue = statusText
        accessibilityBtn.isHidden = !needsAccessibility
    }

    override func mouseDown(with event: NSEvent) {
        dragStartMouse = NSEvent.mouseLocation
        dragStartOrigin = frame.origin
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let sm = dragStartMouse, let so = dragStartOrigin else { return }
        let cur = NSEvent.mouseLocation
        setFrameOrigin(CGPoint(x: so.x + (cur.x - sm.x), y: so.y + (cur.y - sm.y)))
    }

    override func mouseUp(with event: NSEvent) {
        dragStartMouse = nil
        dragStartOrigin = nil
        super.mouseUp(with: event)
    }

    @objc private func accessibilityClicked() { onEnableAccessibility?() }
    @objc private func finishClicked() { onFinish?() }
    @objc private func cancelClicked() { onCancel?() }
}

// MARK: - Native Retina Region Frame Grabber (SCStream, Excludes CrispShot & Cursor Completely)

private final class ScrollRegionStreamReceiver: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.crispshot.scrollFrames", qos: .userInitiated)
    private var latestPixelBuffer: CVPixelBuffer?
    private var frameSequence: UInt64 = 0
    private var lastManualTick: CFAbsoluteTime = 0
    var onNewFrameForManualMode: (() -> Void)?

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              CMSampleBufferDataIsReady(sampleBuffer),
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let statusRaw = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: statusRaw),
              status == .complete,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }

        latestPixelBuffer = pixelBuffer
        frameSequence &+= 1
        let now = CFAbsoluteTimeGetCurrent()
        if now - lastManualTick >= 0.11 {
            lastManualTick = now
            onNewFrameForManualMode?()
        }
    }

    /// Snapshots the latest native Retina BGRA8 pixel buffer into raw bytes (100% untouched physical pixels).
    func snapshotLatestBGRA8(expectedWidth: Int, expectedHeight: Int) -> (bytes: [UInt8], seq: UInt64)? {
        queue.sync {
            guard let pb = latestPixelBuffer else { return nil }
            let w = CVPixelBufferGetWidth(pb)
            let h = CVPixelBufferGetHeight(pb)
            guard w == expectedWidth, h == expectedHeight else { return nil }

            CVPixelBufferLockBaseAddress(pb, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }

            guard let baseAddr = CVPixelBufferGetBaseAddress(pb) else { return nil }
            let srcBytesPerRow = CVPixelBufferGetBytesPerRow(pb)
            let dstBytesPerRow = w * 4
            var out = [UInt8](repeating: 0, count: dstBytesPerRow * h)

            let srcPtr = baseAddr.assumingMemoryBound(to: UInt8.self)
            out.withUnsafeMutableBytes { dstRaw in
                guard let dstBase = dstRaw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                if srcBytesPerRow == dstBytesPerRow {
                    memcpy(dstBase, srcPtr, dstBytesPerRow * h)
                } else {
                    for y in 0..<h {
                        memcpy(dstBase.advanced(by: y * dstBytesPerRow), srcPtr.advanced(by: y * srcBytesPerRow), dstBytesPerRow)
                    }
                }
            }
            return (out, frameSequence)
        }
    }

    var callbackQueue: DispatchQueue { queue }
}

// MARK: - Scrolling Capture Session Controller

@MainActor
public final class ScrollCaptureSessionController {
    private var stream: SCStream?
    private var streamReceiver: ScrollRegionStreamReceiver?
    private var stitchEngine: ScrollStitchEngine?
    private let stitchQueue = DispatchQueue(label: "com.crispshot.scrollStitch", qos: .userInitiated)

    private var borderWindow: ScrollBorderWindow?
    private var hudPanel: ScrollCaptureHUDPanel?
    private var globalKeyMonitor: Any?
    private var localKeyMonitor: Any?
    private var autoScrollTask: Task<Void, Never>?

    private var activeDisplay: CapturedDisplay?
    private var activeSelectionInDisplayPoints: CGRect = .zero
    private var activePixelWidth: Int = 0
    private var activePixelHeight: Int = 0
    private var activeScreen: NSScreen?

    private var isActive = false
    private var isAutoScrolling = false
    private var isFinishing = false

    public var isCapturing: Bool { isActive }
    public var onCompleted: ((CGImage, CGFloat, CGColorSpace, NSScreen?) -> Void)?
    public var onCancelled: (() -> Void)?

    public init() {}

    public func start(display: CapturedDisplay, selectionInDisplayPoints: CGRect) {
        guard !isActive else { return }
        let sel = selectionInDisplayPoints.standardized
        guard sel.width >= 40, sel.height >= 40 else { return }

        let scale = max(1.0, display.backingScaleFactor)
        let pxW = max(2, Int((sel.width * scale).rounded()))
        let pxH = max(2, Int((sel.height * scale).rounded()))

        let alignedOriginX = (sel.minX * scale).rounded() / scale
        let alignedOriginY = (sel.minY * scale).rounded() / scale
        let alignedRect = CGRect(
            x: alignedOriginX,
            y: alignedOriginY,
            width: CGFloat(pxW) / scale,
            height: CGFloat(pxH) / scale
        )

        self.activeDisplay = display
        self.activeSelectionInDisplayPoints = alignedRect
        self.activePixelWidth = pxW
        self.activePixelHeight = pxH
        self.isActive = true
        self.isFinishing = false

        let targetScreen = NSScreen.screens.first { s in
            guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDirectDisplayID(n.uint32Value) == display.displayID
        } ?? NSScreen.main
        self.activeScreen = targetScreen

        let appKitRect = CGRect(
            x: display.screenFrame.minX + alignedRect.minX,
            y: display.screenFrame.maxY - alignedRect.maxY,
            width: alignedRect.width,
            height: alignedRect.height
        )

        let engine = ScrollStitchEngine(
            pixelWidth: pxW,
            framePixelHeight: pxH,
            colorSpace: display.colorSpace,
            maxOutputPixelHeight: 48_000
        )
        self.stitchEngine = engine

        let border = ScrollBorderWindow(appKitRect: appKitRect)
        border.orderFrontRegardless()
        self.borderWindow = border

        let canAutoScroll = AXIsProcessTrusted()
        self.isAutoScrolling = canAutoScroll

        let hudFrame = Self.computeHUDFrame(
            appKitRect: appKitRect,
            screenFrame: display.screenFrame,
            needsAccessibility: !canAutoScroll
        )
        let hud = ScrollCaptureHUDPanel(frame: hudFrame)
        hud.onEnableAccessibility = { [weak self] in self?.promptAccessibilityAndResumeAuto() }
        hud.onFinish = { [weak self] in self?.finishAndOpenEditor() }
        hud.onCancel = { [weak self] in self?.cancel() }
        hud.orderFrontRegardless()
        self.hudPanel = hud

        installKeyMonitors()

        // Always auto-scroll immediately from top to bottom when Accessibility is enabled!
        // Falls back smoothly to live manual scrolling if Accessibility isn't granted yet.

        hud.update(
            thumbnail: nil,
            pixelWidth: pxW,
            pixelHeight: pxH,
            scale: scale,
            needsAccessibility: !canAutoScroll,
            statusText: canAutoScroll ? L10n.scrollStatusAuto : L10n.scrollStatusManual
        )

        Task { @MainActor in
            do {
                try await self.startStream(display: display, sourceRect: alignedRect, pxW: pxW, pxH: pxH)
                // Wait briefly for first live Retina frame (up to 250ms)
                for _ in 0..<8 {
                    if let snap = self.streamReceiver?.snapshotLatestBGRA8(expectedWidth: pxW, expectedHeight: pxH) {
                        await self.stitchRawFrame(snap.bytes)
                        break
                    }
                    try? await Task.sleep(nanoseconds: 30_000_000)
                }

                if self.isActive && self.isAutoScrolling {
                    self.startFastAutoScrollLoop()
                }
            } catch {
                self.cleanup()
                ToastHUD.shared.show(
                    title: L10n.errorTitle,
                    subtitle: error.localizedDescription,
                    symbolName: "exclamationmark.triangle.fill",
                    accentColor: .systemOrange,
                    onScreen: targetScreen
                )
            }
        }
    }

    public func finishAndOpenEditor() {
        guard isActive, !isFinishing else { return }
        isFinishing = true
        autoScrollTask?.cancel()
        autoScrollTask = nil

        let scale = activeDisplay?.backingScaleFactor ?? 2.0
        let colorSpace = activeDisplay?.colorSpace ?? CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        let targetScreen = activeScreen
        let pxW = activePixelWidth
        let pxH = activePixelHeight

        Task { @MainActor in
            if let snap = self.streamReceiver?.snapshotLatestBGRA8(expectedWidth: pxW, expectedHeight: pxH) {
                await self.stitchRawFrame(snap.bytes)
            }

            let engineRef = self.stitchEngine
            let finalImage: CGImage? = await withCheckedContinuation { continuation in
                self.stitchQueue.async {
                    continuation.resume(returning: engineRef?.finalizeImage())
                }
            }

            await self.stopStream()
            self.cleanup()

            if let image = finalImage {
                self.onCompleted?(image, scale, colorSpace, targetScreen)
            } else {
                self.onCancelled?()
            }
        }
    }

    public func cancel() {
        guard isActive else { return }
        isFinishing = true
        autoScrollTask?.cancel()
        autoScrollTask = nil

        Task { @MainActor in
            await self.stopStream()
            self.cleanup()
            self.onCancelled?()
        }
    }

    // MARK: - Stream Setup (30 FPS High-Speed Native Retina BGRA8, CrispShot & Cursor Excluded)

    private func startStream(display: CapturedDisplay, sourceRect: CGRect, pxW: Int, pxH: Int) async throws {
        let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let scDisplay = shareable.displays.first(where: { $0.displayID == display.displayID }) else {
            throw ScreenCaptureError.noDisplaysFound
        }

        let myPID = ProcessInfo.processInfo.processIdentifier
        let excludedApps = shareable.applications.filter { $0.processID == myPID }
        let filter = SCContentFilter(display: scDisplay, excludingApplications: excludedApps, exceptingWindows: [])

        let config = SCStreamConfiguration()
        config.sourceRect = sourceRect
        config.width = pxW
        config.height = pxH
        config.scalesToFit = false
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30) // Fast 30 FPS sampling for quick adaptive settle!
        config.queueDepth = 4
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = false // Mouse cursor NEVER appears in stitched screenshots!
        config.capturesAudio = false
        if let csName = display.colorSpace.name {
            config.colorSpaceName = csName
        } else {
            config.colorSpaceName = CGColorSpace.displayP3
        }

        let receiver = ScrollRegionStreamReceiver()
        receiver.onNewFrameForManualMode = { [weak self] in
            Task { @MainActor in
                guard let self, self.isActive, !self.isFinishing, !self.isAutoScrolling else { return }
                if let snap = self.streamReceiver?.snapshotLatestBGRA8(expectedWidth: self.activePixelWidth, expectedHeight: self.activePixelHeight) {
                    await self.stitchRawFrame(snap.bytes)
                }
            }
        }

        let scStream = SCStream(filter: filter, configuration: config, delegate: receiver)
        try scStream.addStreamOutput(receiver, type: .screen, sampleHandlerQueue: receiver.callbackQueue)
        try await scStream.startCapture()

        self.streamReceiver = receiver
        self.stream = scStream
    }

    private func stopStream() async {
        if let scStream = stream {
            try? await scStream.stopCapture()
            self.stream = nil
        }
        self.streamReceiver = nil
    }

    // MARK: - Ultra-Fast Adaptive-Settle Auto-Scroll (Zero Mouse Trapping, Reaches True Bottom)

    private func promptAccessibilityAndResumeAuto() {
        if !AXIsProcessTrusted() {
            let promptKey = "AXTrustedCheckOptionPrompt" as CFString
            let opts = [promptKey: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
            updateHUDStatus(statusText: L10n.scrollAccessibilityNeeded)
            return
        }
        isAutoScrolling = true
        updateHUDStatus(statusText: L10n.scrollStatusAuto)
        startFastAutoScrollLoop()
    }

    private func resolveTargetWindowPID(at cgPoint: CGPoint) -> pid_t? {
        let myPID = ProcessInfo.processInfo.processIdentifier
        guard let infoList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        for info in infoList {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  pid != myPID,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  rect.contains(cgPoint) else {
                continue
            }
            return pid
        }
        return nil
    }

    private func startFastAutoScrollLoop() {
        autoScrollTask?.cancel()
        guard let display = activeDisplay else { return }

        // Probe points inside the capture rect (primary: main body away from sidebars & right-edge chat tabs;
        // alternates: center & right-middle in case a page has a fixed left sidebar or non-scrollable column)
        let cgDisplayBounds = CGDisplayBounds(display.displayID)
        let sel = activeSelectionInDisplayPoints
        let probePoints: [CGPoint] = [
            CGPoint(x: cgDisplayBounds.minX + sel.minX + sel.width * 0.35, y: cgDisplayBounds.minY + sel.minY + sel.height * 0.45),
            CGPoint(x: cgDisplayBounds.minX + sel.midX, y: cgDisplayBounds.minY + sel.midY),
            CGPoint(x: cgDisplayBounds.minX + sel.minX + sel.width * 0.68, y: cgDisplayBounds.minY + sel.minY + sel.height * 0.55)
        ]
        var probeIdx = 0
        let targetPID = resolveTargetWindowPID(at: probePoints[0]) ?? resolveTargetWindowPID(at: probePoints[1])

        // Re-activate the target browser/app ONCE so it has a live keyWindow while our non-activating HUD stays on top
        if let pid = targetPID {
            NSRunningApplication(processIdentifier: pid)?.activate()
        }

        // Event source with ZERO local-event suppression so user's physical mouse/trackpad is NEVER frozen or trapped!
        let eventSource = CGEventSource(stateID: .hidSystemState)
        eventSource?.localEventsSuppressionInterval = 0.0

        let captureAppKitBox = CGRect(
            x: display.screenFrame.minX + sel.minX,
            y: display.screenFrame.maxY - sel.maxY,
            width: sel.width,
            height: sel.height
        )

        // Scroll ~38% of viewport height per step (~95-120ms adaptive settle = blazing fast!)
        // Leaves ~62% overlap so even mid-screen floating Live Chat buttons + bottom-right Buy pills
        // move completely clear of sticky headers on the very next frame and are 100% healed!
        var currentStepPoints = max(170, min(460, Int((sel.height * 0.38).rounded())))
        let minStepPoints = max(100, Int((sel.height * 0.22).rounded()))

        autoScrollTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var consecutiveNoMove = 0
            var consecutiveMiss = 0
            var postToPidFailed = false
            var lastMouseAppKit = NSEvent.mouseLocation
            let pxW = self.activePixelWidth
            let pxH = self.activePixelHeight

            while !Task.isCancelled && self.isActive && self.isAutoScrolling && !self.isFinishing {
                let preScrollBytes = self.streamReceiver?.snapshotLatestBGRA8(expectedWidth: pxW, expectedHeight: pxH)?.bytes

                let targetCGPoint = probePoints[probeIdx % probePoints.count]
                let boostMultiplier = (consecutiveNoMove >= 2) ? 2 : 1
                let totalDelta = currentStepPoints * boostMultiplier
                let ticks = 3
                let perTick = -Int32(max(24, totalDelta / ticks))

                // Check current mouse state: NEVER fight the user's hand or disturb hovering over the HUD Done/Cancel buttons!
                let mouseAppKit = NSEvent.mouseLocation
                let isUserMovingMouse = hypot(mouseAppKit.x - lastMouseAppKit.x, mouseAppKit.y - lastMouseAppKit.y) >= 2.0
                lastMouseAppKit = mouseAppKit
                let isHoveringHUD = self.hudPanel?.frame.insetBy(dx: -12, dy: -12).contains(mouseAppKit) ?? false
                let isCursorInsideBox = captureAppKitBox.contains(mouseAppKit)

                var usedPostToPid = false

                if isCursorInsideBox {
                    // Cursor is already inside the target capture area -> post crisp HID scroll burst directly
                    for _ in 0..<ticks {
                        guard !Task.isCancelled && self.isAutoScrolling && !self.isFinishing else { break }
                        if let ev = CGEvent(
                            scrollWheelEvent2Source: eventSource,
                            units: .pixel,
                            wheelCount: 1,
                            wheel1: perTick,
                            wheel2: 0,
                            wheel3: 0
                        ) {
                            ev.location = targetCGPoint
                            ev.post(tap: .cghidEventTap)
                        }
                        try? await Task.sleep(nanoseconds: 7_000_000)
                    }
                } else if let pid = targetPID, !postToPidFailed {
                    // Cursor is OUTSIDE capture area (freely moved by user!) -> post directly to target app PID
                    // without touching or trapping the user's physical mouse cursor at all!
                    usedPostToPid = true
                    for _ in 0..<ticks {
                        guard !Task.isCancelled && self.isAutoScrolling && !self.isFinishing else { break }
                        if let ev = CGEvent(
                            scrollWheelEvent2Source: eventSource,
                            units: .pixel,
                            wheelCount: 1,
                            wheel1: perTick,
                            wheel2: 0,
                            wheel3: 0
                        ) {
                            ev.location = targetCGPoint
                            ev.postToPid(pid)
                        }
                        try? await Task.sleep(nanoseconds: 7_000_000)
                    }
                } else if !isUserMovingMouse && !isHoveringHUD {
                    // Fallback for nested sub-viewports (e.g. Chrome DevTools Device Emulation) that require HID pointer routing:
                    // ONLY when the user's mouse is completely stationary and NOT over the HUD, perform a ~4ms
                    // micro-burst and IMMEDIATELY restore the cursor back to where the user left it!
                    let savedCG = CGEvent(source: nil)?.location
                    CGWarpMouseCursorPosition(targetCGPoint)
                    for _ in 0..<ticks {
                        guard !Task.isCancelled && self.isAutoScrolling && !self.isFinishing else { break }
                        if let ev = CGEvent(
                            scrollWheelEvent2Source: eventSource,
                            units: .pixel,
                            wheelCount: 1,
                            wheel1: perTick,
                            wheel2: 0,
                            wheel3: 0
                        ) {
                            ev.location = targetCGPoint
                            ev.post(tap: .cghidEventTap)
                        }
                        try? await Task.sleep(nanoseconds: 1_500_000)
                    }
                    if let savedCG {
                        CGWarpMouseCursorPosition(savedCG)
                    }
                }

                // Adaptive settle wait:
                // Wait 65ms for browser render, then poll every 30ms until two consecutive frames are motionless!
                try? await Task.sleep(nanoseconds: 65_000_000)
                guard !Task.isCancelled && self.isActive && self.isAutoScrolling && !self.isFinishing else { break }

                var settledBytes: [UInt8]? = nil
                var prevPoll = self.streamReceiver?.snapshotLatestBGRA8(expectedWidth: pxW, expectedHeight: pxH)?.bytes

                for pollIdx in 0..<9 {
                    try? await Task.sleep(nanoseconds: 30_000_000)
                    guard !Task.isCancelled && self.isActive && self.isAutoScrolling && !self.isFinishing else { break }
                    guard let curPoll = self.streamReceiver?.snapshotLatestBGRA8(expectedWidth: pxW, expectedHeight: pxH)?.bytes else {
                        continue
                    }

                    if pollIdx == 0, let pre = preScrollBytes,
                       ScrollStitchEngine.framesAreSettled(pre, curPoll, width: pxW, height: pxH) {
                        prevPoll = curPoll
                        continue
                    }

                    if let prev = prevPoll,
                       ScrollStitchEngine.framesAreSettled(prev, curPoll, width: pxW, height: pxH) {
                        settledBytes = curPoll
                        break
                    }
                    prevPoll = curPoll
                }

                guard !Task.isCancelled && self.isActive && self.isAutoScrolling && !self.isFinishing else { break }
                let frameToStitch = settledBytes ?? prevPoll
                guard let frameBytes = frameToStitch else { continue }

                let outcome = await self.stitchRawFrame(frameBytes)
                guard let outcome else { continue }

                switch outcome.status {
                case .stitched(let dy):
                    consecutiveNoMove = 0
                    consecutiveMiss = 0
                    let scale = self.activeDisplay?.backingScaleFactor ?? 2.0
                    let logicalDy = Double(dy) / Double(max(1.0, scale))
                    let idealDy = Double(sel.height) * 0.38
                    if logicalDy > idealDy * 1.35 {
                        currentStepPoints = max(minStepPoints, Int(Double(currentStepPoints) * 0.78))
                    } else if logicalDy < idealDy * 0.45 && currentStepPoints < 760 {
                        currentStepPoints = min(760, Int(Double(currentStepPoints) * 1.30))
                    }

                case .noMovement:
                    // If user is actively dragging/moving mouse outside box or hovering HUD without sending scroll, wait patiently
                    if !isCursorInsideBox && (isUserMovingMouse || isHoveringHUD) && postToPidFailed {
                        continue
                    }
                    if usedPostToPid && !postToPidFailed {
                        // Browser sub-frame ignored postToPid -> switch to non-trapping stationary micro-burst rescue and retry immediately!
                        postToPidFailed = true
                        continue
                    }
                    consecutiveNoMove += 1
                    probeIdx += 1
                    if consecutiveNoMove == 2 {
                        try? await Task.sleep(nanoseconds: 160_000_000)
                    }
                    if consecutiveNoMove >= 4 {
                        self.isAutoScrolling = false
                        self.updateHUDStatus(statusText: L10n.scrollReachedBottom)
                        try? await Task.sleep(nanoseconds: 150_000_000)
                        if self.isActive && !self.isFinishing {
                            self.finishAndOpenEditor()
                        }
                        return
                    }

                case .matchNotFound:
                    consecutiveMiss += 1
                    currentStepPoints = max(minStepPoints, Int(Double(currentStepPoints) * 0.65))
                    if consecutiveMiss >= 6 {
                        self.isAutoScrolling = false
                        self.updateHUDStatus(statusText: L10n.scrollStatusManual)
                        return
                    }

                case .reachedMaxHeight:
                    self.isAutoScrolling = false
                    self.updateHUDStatus(statusText: L10n.scrollMaxHeightReached)
                    return

                case .initialFrame:
                    break
                }
            }
        }
    }

    @discardableResult
    private func stitchRawFrame(_ rawBytes: [UInt8]) async -> ScrollStitchFrameOutcome? {
        guard let engine = stitchEngine else { return nil }
        let pxW = activePixelWidth

        let result: (ScrollStitchFrameOutcome, CGImage?) = await withCheckedContinuation { continuation in
            stitchQueue.async {
                let outcome = engine.appendBGRA8Frame(rawBytes)
                let thumb: CGImage?
                switch outcome.status {
                case .initialFrame, .stitched, .reachedMaxHeight:
                    thumb = engine.makeLivePreviewThumbnail(maxHeight: 280)
                case .noMovement, .matchNotFound:
                    thumb = nil
                }
                continuation.resume(returning: (outcome, thumb))
            }
        }

        let (outcome, thumb) = result
        let scale = activeDisplay?.backingScaleFactor ?? 2.0
        let statusText: String
        switch outcome.status {
        case .reachedMaxHeight:
            statusText = L10n.scrollMaxHeightReached
        default:
            statusText = isAutoScrolling ? L10n.scrollStatusAuto : L10n.scrollStatusManual
        }

        if thumb != nil || outcome.status == .reachedMaxHeight {
            hudPanel?.update(
                thumbnail: thumb,
                pixelWidth: pxW,
                pixelHeight: outcome.totalPixelHeight,
                scale: scale,
                needsAccessibility: !AXIsProcessTrusted(),
                statusText: statusText
            )
        }

        return outcome
    }

    private func updateHUDStatus(statusText: String) {
        let scale = activeDisplay?.backingScaleFactor ?? 2.0
        let totalH = stitchEngine?.currentTotalPixelHeight ?? activePixelHeight
        hudPanel?.update(
            thumbnail: nil,
            pixelWidth: activePixelWidth,
            pixelHeight: totalH,
            scale: scale,
            needsAccessibility: !AXIsProcessTrusted(),
            statusText: statusText
        )
    }

    // MARK: - Key Monitors & Cleanup

    private func installKeyMonitors() {
        removeKeyMonitors()
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                Task { @MainActor in self?.cancel() }
            } else if event.keyCode == 36 || event.keyCode == 76 {
                Task { @MainActor in self?.finishAndOpenEditor() }
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                self?.cancel()
                return nil
            } else if event.keyCode == 36 || event.keyCode == 76 {
                self?.finishAndOpenEditor()
                return nil
            }
            return event
        }
    }

    private func removeKeyMonitors() {
        if let g = globalKeyMonitor { NSEvent.removeMonitor(g); globalKeyMonitor = nil }
        if let l = localKeyMonitor { NSEvent.removeMonitor(l); localKeyMonitor = nil }
    }

    private func cleanup() {
        isActive = false
        isAutoScrolling = false
        isFinishing = false
        autoScrollTask?.cancel()
        autoScrollTask = nil
        removeKeyMonitors()

        borderWindow?.orderOut(nil)
        borderWindow?.close()
        borderWindow = nil

        hudPanel?.orderOut(nil)
        hudPanel?.close()
        hudPanel = nil

        stitchEngine = nil
        activeDisplay = nil
    }

    private static func computeHUDFrame(appKitRect: CGRect, screenFrame: CGRect, needsAccessibility: Bool) -> CGRect {
        let hudW: CGFloat = 174
        let hudH: CGFloat = needsAccessibility ? 314 : 284
        let gap: CGFloat = 14

        var x = appKitRect.maxX + gap
        if x + hudW > screenFrame.maxX - 12 {
            let leftX = appKitRect.minX - hudW - gap
            if leftX >= screenFrame.minX + 12 {
                x = leftX
            } else {
                x = screenFrame.maxX - hudW - 18
            }
        }
        var y = appKitRect.midY - hudH * 0.5
        y = max(screenFrame.minY + 42, min(screenFrame.maxY - hudH - 38, y))
        return CGRect(x: x, y: y, width: hudW, height: hudH)
    }
}
