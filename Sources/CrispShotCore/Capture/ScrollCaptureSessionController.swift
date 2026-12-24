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
    var onToggleAutoScroll: (() -> Void)?
    var onFinish: (() -> Void)?
    var onCancel: (() -> Void)?

    private let effectView = NSVisualEffectView()
    private let previewImageView = NSImageView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let sizeLabel = NSTextField(labelWithString: "")
    private let autoToggleBtn = NSButton()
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

        configurePillButton(autoToggleBtn, bg: NSColor.white.withAlphaComponent(0.14), action: #selector(autoClicked))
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
            autoToggleBtn,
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
            autoToggleBtn.widthAnchor.constraint(equalToConstant: 152),
            autoToggleBtn.heightAnchor.constraint(equalToConstant: 26),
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
        isAutoScrolling: Bool,
        needsAccessibility: Bool,
        statusText: String
    ) {
        if let thumb = thumbnail {
            previewImageView.image = NSImage(cgImage: thumb, size: NSSize(width: thumb.width, height: thumb.height))
        }
        let scaleStr = scale > 1.0 ? " • \(Int(scale.rounded()))x" : ""
        sizeLabel.stringValue = "\(pixelWidth) × \(pixelHeight) px\(scaleStr)"
        statusLabel.stringValue = statusText

        if isAutoScrolling {
            setButtonTitle(autoToggleBtn, title: L10n.scrollPauseAuto, symbol: "pause.fill")
            autoToggleBtn.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.32).cgColor
        } else if needsAccessibility {
            setButtonTitle(autoToggleBtn, title: L10n.scrollEnableAuto, symbol: "hand.point.up.left.fill")
            autoToggleBtn.layer?.backgroundColor = NSColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 0.35).cgColor
        } else {
            setButtonTitle(autoToggleBtn, title: L10n.scrollResumeAuto, symbol: "arrow.down.circle.fill")
            autoToggleBtn.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.16).cgColor
        }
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

    @objc private func autoClicked() { onToggleAutoScroll?() }
    @objc private func finishClicked() { onFinish?() }
    @objc private func cancelClicked() { onCancel?() }
}

// MARK: - Native Retina Region Frame Grabber (SCStream, Excludes CrispShot Completely)

private final class ScrollRegionStreamReceiver: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.crispshot.scrollFrames", qos: .userInitiated)
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])
    private let colorSpace: CGColorSpace

    private var latestPixelBuffer: CVPixelBuffer?
    private var lastFrameTick: CFAbsoluteTime = 0
    var onNewFrameForManualMode: (() -> Void)?

    init(colorSpace: CGColorSpace) {
        self.colorSpace = colorSpace
        super.init()
    }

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
        let now = CFAbsoluteTimeGetCurrent()
        if now - lastFrameTick >= 0.14 {
            lastFrameTick = now
            onNewFrameForManualMode?()
        }
    }

    /// Snapshots the latest native Retina BGRA8 pixel buffer into raw bytes (100% untouched physical pixels).
    func snapshotLatestBGRA8(expectedWidth: Int, expectedHeight: Int) -> [UInt8]? {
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
            return out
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

        // Convert top-left display points -> AppKit screen coordinates
        let appKitRect = CGRect(
            x: display.screenFrame.minX + alignedRect.minX,
            y: display.screenFrame.maxY - alignedRect.maxY,
            width: alignedRect.width,
            height: alignedRect.height
        )

        // 1. Initialize lossless stitch engine with initial frozen frame (0th frame from CapturedDisplay or first SCStream frame)
        let engine = ScrollStitchEngine(
            pixelWidth: pxW,
            framePixelHeight: pxH,
            colorSpace: display.colorSpace,
            maxOutputPixelHeight: 32_768
        )
        self.stitchEngine = engine

        // 2. Show subtle translucent blue boundary frame (click-through & excluded from capture)
        let border = ScrollBorderWindow(appKitRect: appKitRect)
        border.orderFrontRegardless()
        self.borderWindow = border

        // 3. Show live preview HUD panel positioned outside selection (or top-right if full screen)
        let hudFrame = Self.computeHUDFrame(appKitRect: appKitRect, screenFrame: display.screenFrame)
        let hud = ScrollCaptureHUDPanel(frame: hudFrame)
        hud.onToggleAutoScroll = { [weak self] in self?.toggleAutoScrollClicked() }
        hud.onFinish = { [weak self] in self?.finishAndOpenEditor() }
        hud.onCancel = { [weak self] in self?.cancel() }
        hud.orderFrontRegardless()
        self.hudPanel = hud

        installKeyMonitors()

        // Default to Auto-Scroll when macOS Accessibility is trusted; otherwise run live Manual Scroll right away
        let canAutoScroll = AXIsProcessTrusted()
        self.isAutoScrolling = canAutoScroll

        hud.update(
            thumbnail: nil,
            pixelWidth: pxW,
            pixelHeight: pxH,
            scale: scale,
            isAutoScrolling: canAutoScroll,
            needsAccessibility: !canAutoScroll,
            statusText: canAutoScroll ? L10n.scrollStatusAuto : L10n.scrollStatusManual
        )

        Task { @MainActor in
            do {
                try await self.startStream(display: display, sourceRect: alignedRect, pxW: pxW, pxH: pxH)
                // Seed initial frame once stream delivers first clean live frame
                try? await Task.sleep(nanoseconds: 140_000_000)
                await self.captureAndStitchCurrentFrame(allowTinyMove: true)

                if self.isActive && self.isAutoScrolling {
                    self.startAutoScrollLoop()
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

        Task { @MainActor in
            // Grab one final settled frame before finalizing
            await self.captureAndStitchCurrentFrame(allowTinyMove: true)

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

    // MARK: - Stream Setup (100% Native Retina BGRA8, CrispShot Excluded)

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
        config.minimumFrameInterval = CMTime(value: 1, timescale: 15) // 15 FPS lightweight high-res sampling
        config.queueDepth = 4
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = false // Never capture mouse cursor inside stitched webpage!
        config.capturesAudio = false
        if let csName = display.colorSpace.name {
            config.colorSpaceName = csName
        } else {
            config.colorSpaceName = CGColorSpace.displayP3
        }

        let receiver = ScrollRegionStreamReceiver(colorSpace: display.colorSpace)
        receiver.onNewFrameForManualMode = { [weak self] in
            Task { @MainActor in
                guard let self, self.isActive, !self.isFinishing, !self.isAutoScrolling else { return }
                await self.captureAndStitchCurrentFrame(allowTinyMove: false)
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

    // MARK: - Auto-Scroll Engine (Smooth Browser-Friendly Scroll Bursts + Bottom Detection)

    private func toggleAutoScrollClicked() {
        if isAutoScrolling {
            // Pause Auto-Scroll -> User can continue manually or click Done!
            isAutoScrolling = false
            autoScrollTask?.cancel()
            autoScrollTask = nil
            updateHUDStatus(statusText: L10n.scrollStatusManual)
            return
        }

        // Check macOS Accessibility permission needed to dispatch synthetic scroll wheel events
        if !AXIsProcessTrusted() {
            let promptKey = "AXTrustedCheckOptionPrompt" as CFString
            let opts = [promptKey: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
            updateHUDStatus(statusText: L10n.scrollAccessibilityNeeded)
            return
        }

        isAutoScrolling = true
        updateHUDStatus(statusText: L10n.scrollStatusAuto)
        startAutoScrollLoop()
    }

    private func startAutoScrollLoop() {
        autoScrollTask?.cancel()
        guard let display = activeDisplay else { return }

        // Compute target scroll center in top-left global CGDisplay coordinates
        let cgDisplayBounds = CGDisplayBounds(display.displayID)
        let targetCGPoint = CGPoint(
            x: cgDisplayBounds.minX + activeSelectionInDisplayPoints.midX,
            y: cgDisplayBounds.minY + activeSelectionInDisplayPoints.minY + activeSelectionInDisplayPoints.height * 0.48
        )

        // Position cursor once inside the webpage viewport so Safari/Chrome/Opera/Slack receive scroll events cleanly
        // (Remember: showsCursor = false on SCStream, so cursor never appears in the stitched PNG!)
        CGWarpMouseCursorPosition(targetCGPoint)
        CGAssociateMouseAndMouseCursorPosition(boolean_t(1))

        // Scroll ~38% of viewport height per step so ~62% overlap guarantees rock-solid lossless pixel alignment
        let stepPoints = max(140, min(420, Int((activeSelectionInDisplayPoints.height * 0.38).rounded())))

        autoScrollTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var consecutiveNoMove = 0

            while !Task.isCancelled && self.isActive && self.isAutoScrolling && !self.isFinishing {
                // Dispatch smooth segmented pixel wheel burst (6 micro-ticks)
                let ticks = 6
                let perTick = -Int32(max(12, stepPoints / ticks))
                for _ in 0..<ticks {
                    guard !Task.isCancelled && self.isAutoScrolling else { break }
                    if let ev = CGEvent(
                        scrollWheelEvent2Source: nil,
                        units: .pixel,
                        wheelCount: 1,
                        wheel1: perTick,
                        wheel2: 0,
                        wheel3: 0
                    ) {
                        ev.location = targetCGPoint
                        ev.post(tap: .cghidEventTap)
                    }
                    try? await Task.sleep(nanoseconds: 22_000_000) // 22ms smooth cadence
                }

                // Wait for browser smooth-scroll inertia & lazy images to settle crisply
                try? await Task.sleep(nanoseconds: 280_000_000)
                guard !Task.isCancelled && self.isActive && self.isAutoScrolling && !self.isFinishing else { break }

                let outcome = await self.captureAndStitchCurrentFrame(allowTinyMove: false)
                guard let outcome else { continue }

                switch outcome.status {
                case .stitched:
                    consecutiveNoMove = 0
                case .noMovement:
                    consecutiveNoMove += 1
                    if consecutiveNoMove >= 3 {
                        // Reached the exact bottom of the webpage -> auto-finish cleanly into the annotation editor!
                        self.isAutoScrolling = false
                        self.updateHUDStatus(statusText: L10n.scrollReachedBottom)
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        if self.isActive && !self.isFinishing {
                            self.finishAndOpenEditor()
                        }
                        return
                    }
                case .reachedMaxHeight:
                    self.isAutoScrolling = false
                    self.updateHUDStatus(statusText: L10n.scrollMaxHeightReached)
                    return
                case .initialFrame, .matchNotFound:
                    consecutiveNoMove += 1
                    if consecutiveNoMove >= 4 {
                        self.isAutoScrolling = false
                        self.updateHUDStatus(statusText: L10n.scrollStatusManual)
                        return
                    }
                }
            }
        }
    }

    @discardableResult
    private func captureAndStitchCurrentFrame(allowTinyMove: Bool) async -> ScrollStitchFrameOutcome? {
        guard let receiver = streamReceiver, let engine = stitchEngine else { return nil }
        let pxW = activePixelWidth
        let pxH = activePixelHeight
        guard let rawBytes = receiver.snapshotLatestBGRA8(expectedWidth: pxW, expectedHeight: pxH) else {
            return nil
        }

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
                isAutoScrolling: isAutoScrolling,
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
            isAutoScrolling: isAutoScrolling,
            needsAccessibility: !AXIsProcessTrusted(),
            statusText: statusText
        )
    }

    // MARK: - Key Monitors & Cleanup

    private func installKeyMonitors() {
        removeKeyMonitors()
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Esc cancels
                Task { @MainActor in self?.cancel() }
            } else if event.keyCode == 36 || event.keyCode == 76 { // Enter finishes & opens editor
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

    private static func computeHUDFrame(appKitRect: CGRect, screenFrame: CGRect) -> CGRect {
        let hudW: CGFloat = 174
        let hudH: CGFloat = 338
        let gap: CGFloat = 14

        var x = appKitRect.maxX + gap
        if x + hudW > screenFrame.maxX - 12 {
            let leftX = appKitRect.minX - hudW - gap
            if leftX >= screenFrame.minX + 12 {
                x = leftX
            } else {
                // Full-screen selection: anchor cleanly at bottom-right Dock-aligned area (never blocks center content)
                x = screenFrame.maxX - hudW - 18
            }
        }
        var y = appKitRect.midY - hudH * 0.5
        y = max(screenFrame.minY + 42, min(screenFrame.maxY - hudH - 38, y))
        return CGRect(x: x, y: y, width: hudW, height: hudH)
    }
}
