import AppKit
import CoreGraphics
import Foundation

// MARK: - Translucent 1.5px Recording Boundary Frame (Click-through & Excluded from Video)

private final class RecordingBorderView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)

        // Subtle translucent 1.5px border line strictly outside the captured recording pixels
        let strokeRect = bounds.insetBy(dx: 1.0, dy: 1.0)
        ctx.setStrokeColor(NSColor(srgbRed: 1.0, green: 0.28, blue: 0.24, alpha: 0.52).cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(strokeRect)

        // Delicate 0.5px light highlight for visibility over dark apps
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.24).cgColor)
        ctx.setLineWidth(0.5)
        ctx.stroke(strokeRect.insetBy(dx: -0.75, dy: -0.75))
    }
}

private final class RecordingBorderWindow: NSWindow {
    init(recordingAppKitRect: CGRect) {
        // Expand 2pt outward so the 1.5px frame sits cleanly around the recorded region without touching inner pixels
        let outerFrame = recordingAppKitRect.insetBy(dx: -2.0, dy: -2.0)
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
        sharingType = .none // Invisible to ScreenCaptureKit!
        animationBehavior = .none
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = RecordingBorderView(frame: NSRect(origin: .zero, size: outerFrame.size))
    }
}

// MARK: - Live Video Annotation Overlay (INCLUDED in Video, Click-Through when Idle!)

private final class LiveVideoAnnotationView: NSView {
    let history = AnnotationHistory()
    private let renderer = AnnotationRenderer()

    var activeTool: AnnotationTool = .pen
    var activeColor: AnnotationColor = .red
    var strokeWidth: CGFloat = 4.0
    var isDrawingEnabled: Bool = false {
        didSet {
            if !isDrawingEnabled {
                inProgressItem = nil
            }
            needsDisplay = true
        }
    }

    var onExitDrawingMode: (() -> Void)?
    var onAnnotationsChanged: (() -> Void)?
    var onStrokeWidthChanged: ((CGFloat) -> Void)?

    private var inProgressItem: AnnotationItem?
    private var trimmedOnMouseDown = false
    private var dragOrigin: CGPoint = .zero
    private var isShiftHeld = false
    private var lastScrollLocation: CGPoint?
    private var sizePreviewVisible = false
    private var sizePreviewHideWorkItem: DispatchWorkItem?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)

        var all = history.items
        if let current = inProgressItem {
            all.append(current)
        }
        if !all.isEmpty {
            renderer.draw(
                items: all,
                in: ctx,
                sourceImage: nil,
                displayPointSize: bounds.size,
                clipRect: nil
            )
        }

        if sizePreviewVisible, let loc = lastScrollLocation {
            drawTransientSizeBadge(near: loc, in: ctx)
        }
    }

    private func drawTransientSizeBadge(near cursor: CGPoint, in ctx: CGContext) {
        let label = String(format: "%.1f pt", strokeWidth).replacingOccurrences(of: ".0", with: "")
        let dotDiameter = max(3.5, min(24.0, strokeWidth * 1.35))
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let attrStr = NSAttributedString(string: label, attributes: attrs)
        let textSize = attrStr.size()
        let pillW = max(54, textSize.width + dotDiameter + 24)
        let pillH = max(26, dotDiameter + 10)

        var x = cursor.x + 16
        var y = cursor.y - pillH - 10
        if x + pillW > bounds.maxX - 8 { x = cursor.x - pillW - 16 }
        if y < 8 { y = cursor.y + 16 }

        let pillRect = CGRect(x: x, y: y, width: pillW, height: pillH)
        ctx.saveGState()
        let path = CGPath(roundedRect: pillRect, cornerWidth: pillH * 0.5, cornerHeight: pillH * 0.5, transform: nil)
        ctx.setFillColor(NSColor(white: 0.08, alpha: 0.86).cgColor)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.22).cgColor)
        ctx.setLineWidth(1.0)
        ctx.addPath(path)
        ctx.strokePath()

        let dotCenter = CGPoint(x: pillRect.minX + 9 + dotDiameter * 0.5, y: pillRect.midY)
        ctx.setFillColor(activeColor.cgColor)
        ctx.addArc(center: dotCenter, radius: dotDiameter * 0.5, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.fillPath()

        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        attrStr.draw(at: CGPoint(x: pillRect.minX + 9 + dotDiameter + 7, y: pillRect.midY - textSize.height * 0.5))
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }

    override func scrollWheel(with event: NSEvent) {
        guard isDrawingEnabled else { return }
        lastScrollLocation = convert(event.locationInWindow, from: nil)
        let delta: CGFloat
        if event.hasPreciseScrollingDeltas {
            let dir = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY
            delta = dir * 0.085
        } else {
            delta = event.scrollingDeltaY * 0.55
        }
        guard abs(delta) > 0.001 else { return }
        strokeWidth = max(1.5, min(24.0, strokeWidth + delta))
        if var active = inProgressItem {
            active.strokeWidth = strokeWidth
            inProgressItem = active
        }
        sizePreviewVisible = true
        needsDisplay = true
        sizePreviewHideWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.sizePreviewVisible = false
            self?.needsDisplay = true
        }
        sizePreviewHideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
        onStrokeWidthChanged?(strokeWidth)
    }

    override func mouseDown(with event: NSEvent) {
        guard isDrawingEnabled else { return }
        let loc = convert(event.locationInWindow, from: nil)
        isShiftHeld = event.modifierFlags.contains(.shift)
        dragOrigin = loc

        // Enforce temporary/ephemeral max simultaneous drawings live as the new stroke starts!
        let maxDrawings = AppSettings.shared.videoMaxDrawings.rawValue
        trimmedOnMouseDown = false
        if maxDrawings > 0 && history.items.count >= maxDrawings {
            history.trimOldest(toMax: max(0, maxDrawings - 1), recordUndo: true)
            trimmedOnMouseDown = true
        }

        switch activeTool {
        case .pen:
            inProgressItem = AnnotationItem(kind: .freehand(points: [loc], isHighlighter: false), color: activeColor, strokeWidth: strokeWidth)
        case .highlighter:
            let c = (activeColor == .black || activeColor == .white) ? .yellow : activeColor
            inProgressItem = AnnotationItem(kind: .freehand(points: [loc], isHighlighter: true), color: c, strokeWidth: strokeWidth)
        case .arrow:
            inProgressItem = AnnotationItem(kind: .arrow(start: loc, end: loc), color: activeColor, strokeWidth: strokeWidth)
        case .line:
            inProgressItem = AnnotationItem(kind: .line(start: loc, end: loc), color: activeColor, strokeWidth: strokeWidth)
        case .rectangle:
            inProgressItem = AnnotationItem(kind: .rectangle(rect: CGRect(origin: loc, size: .zero)), color: activeColor, strokeWidth: strokeWidth)
        case .ellipse:
            inProgressItem = AnnotationItem(kind: .ellipse(rect: CGRect(origin: loc, size: .zero)), color: activeColor, strokeWidth: strokeWidth)
        case .redact:
            inProgressItem = AnnotationItem(kind: .redact(rect: CGRect(origin: loc, size: .zero)), color: .black, strokeWidth: strokeWidth)
        default:
            inProgressItem = AnnotationItem(kind: .freehand(points: [loc], isHighlighter: false), color: activeColor, strokeWidth: strokeWidth)
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDrawingEnabled, var item = inProgressItem else { return }
        let loc = convert(event.locationInWindow, from: nil)
        isShiftHeld = event.modifierFlags.contains(.shift)

        switch item.kind {
        case .freehand(var pts, let isHighlighter):
            if let last = pts.last, hypot(loc.x - last.x, loc.y - last.y) >= 1.5 {
                pts.append(loc)
                item.kind = .freehand(points: pts, isHighlighter: isHighlighter)
            }
        case .arrow(let start, _):
            item.kind = .arrow(start: start, end: loc)
        case .line(let start, _):
            item.kind = .line(start: start, end: loc)
        case .rectangle:
            item.kind = .rectangle(rect: CGRect(x: min(dragOrigin.x, loc.x), y: min(dragOrigin.y, loc.y), width: abs(loc.x - dragOrigin.x), height: abs(loc.y - dragOrigin.y)))
        case .ellipse:
            item.kind = .ellipse(rect: CGRect(x: min(dragOrigin.x, loc.x), y: min(dragOrigin.y, loc.y), width: abs(loc.x - dragOrigin.x), height: abs(loc.y - dragOrigin.y)))
        case .redact:
            item.kind = .redact(rect: CGRect(x: min(dragOrigin.x, loc.x), y: min(dragOrigin.y, loc.y), width: abs(loc.x - dragOrigin.x), height: abs(loc.y - dragOrigin.y)))
        default:
            break
        }
        inProgressItem = item
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard isDrawingEnabled else { return }
        if let item = inProgressItem {
            inProgressItem = nil
            if item.isEmpty {
                // Accidental tiny click — restore anything trimmed on mouseDown
                if trimmedOnMouseDown {
                    history.undo()
                }
            } else {
                let maxDrawings = AppSettings.shared.videoMaxDrawings.rawValue
                if trimmedOnMouseDown {
                    // Snapshot already recorded on mouseDown when trimming previous stroke
                    history.push(item, maxCount: maxDrawings)
                } else {
                    history.push(item, maxCount: maxDrawings)
                }
            }
            trimmedOnMouseDown = false
            onAnnotationsChanged?()
            needsDisplay = true
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isDrawingEnabled else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags == .command && chars == "z" {
            if history.undo() {
                onAnnotationsChanged?()
                needsDisplay = true
            }
            return true
        }
        if flags == [.command, .shift] && chars == "z" {
            if history.redo() {
                onAnnotationsChanged?()
                needsDisplay = true
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape exits live video drawing mode back to unobstructed desktop interaction
            onExitDrawingMode?()
            return
        }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags == .command && chars == "z" {
            if history.undo() {
                onAnnotationsChanged?()
                needsDisplay = true
            }
        }
    }
}

private final class LiveVideoAnnotationWindow: NSWindow {
    let annotationView: LiveVideoAnnotationView

    init(recordingAppKitRect: CGRect) {
        self.annotationView = LiveVideoAnnotationView(frame: NSRect(origin: .zero, size: recordingAppKitRect.size))
        super.init(
            contentRect: recordingAppKitRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        setFrame(recordingAppKitRect, display: false)
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true // Starts 100% click-through!
        sharingType = .readOnly   // INCLUDED in ScreenCaptureKit video capture!
        animationBehavior = .none
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = annotationView
    }

    override var canBecomeKey: Bool { !ignoresMouseEvents }
}

// MARK: - Auto-Hiding Unobtrusive Floating Recording Control Panel (Excluded from Video!)

private final class RecordingControlPanel: NSPanel {
    var onStop: (() -> Void)?
    var onTogglePause: (() -> Void)?
    var onToggleDrawMode: (() -> Void)?
    var onToggleSystemAudio: (() -> Void)?
    var onToggleMicrophone: (() -> Void)?
    var onToggleCursor: (() -> Void)?
    var onCycleMaxDrawings: (() -> Void)?
    var onSelectTool: ((AnnotationTool) -> Void)?
    var onSelectColor: ((AnnotationColor) -> Void)?
    var onUndo: (() -> Void)?
    var onClear: (() -> Void)?

    private let effectView = NSVisualEffectView()
    private let mainStack = NSStackView()
    private let timerLabel = NSTextField(labelWithString: "00:00")
    private let redDot = NSView()
    private let pauseBtn: HUDIconButton
    private let stopBtn: HUDIconButton
    private let sysAudioBtn: HUDIconButton
    private let micBtn: HUDIconButton
    private let cursorBtn: HUDIconButton
    private let drawToggleBtn: HUDIconButton
    private let toolsDrawer = NSStackView()
    private var toolButtons: [AnnotationTool: HUDIconButton] = [:]
    private var colorBtn: ColorDotButton!
    private var maxDrawingsBtn: NSButton!
    private var clearBtn: HUDIconButton!
    private var undoBtn: HUDIconButton!

    private var isHovered = false
    private var isDrawingActive = false
    private var isPausedVisual = false
    private var isCollapsed = true
    private var collapseWorkItem: DispatchWorkItem?
    private var trackingAreaRef: NSTrackingArea?
    private var colorIndex = 0
    private var dragStartScreenPoint: CGPoint?
    private var dragStartWindowOrigin: CGPoint?

    private let drawTools: [AnnotationTool] = [.arrow, .pen, .rectangle, .highlighter, .redact]

    init(anchorPoint: CGPoint) {
        self.pauseBtn = HUDIconButton(symbolName: "pause.fill", pointSize: 11.5, weight: .bold, tooltip: L10n.videoPauseTooltip, target: nil, action: nil)
        self.stopBtn = HUDIconButton(symbolName: "stop.fill", pointSize: 11.5, weight: .bold, tooltip: L10n.videoStopTooltip, target: nil, action: nil)
        self.sysAudioBtn = HUDIconButton(symbolName: "speaker.wave.2.fill", pointSize: 12.5, weight: .medium, tooltip: L10n.videoSystemAudioTooltip(true), target: nil, action: nil)
        self.micBtn = HUDIconButton(symbolName: "mic.fill", pointSize: 12.5, weight: .medium, tooltip: L10n.videoMicTooltip(true, deviceName: nil), target: nil, action: nil)
        self.cursorBtn = HUDIconButton(symbolName: "cursorarrow", pointSize: 12.5, weight: .medium, tooltip: L10n.videoCursorTooltip(true), target: nil, action: nil)
        self.drawToggleBtn = HUDIconButton(symbolName: "pencil.tip.crop.circle", pointSize: 14, weight: .medium, tooltip: L10n.videoDrawToggle, target: nil, action: nil)

        super.init(
            contentRect: CGRect(origin: anchorPoint, size: CGSize(width: 262, height: 34)),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        sharingType = .none // NEVER appears in recorded video!
        animationBehavior = .none
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        setupUI()
        // Start clearly visible & expanded at bottom-right with a subtle attention pulse so it's immediately spotted,
        // then smoothly fold into the compact unobtrusive pill after 3.5s.
        applyCollapsedState(collapsed: false, animated: false)
        playIntroAttentionPulse()
        scheduleAutoCollapseIfIdle(delay: 3.5)
    }

    private func setupUI() {
        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.appearance = NSAppearance(named: .darkAqua)
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 17
        effectView.layer?.masksToBounds = true
        effectView.layer?.borderWidth = 1
        effectView.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        contentView = effectView

        // Pulsing red dot
        redDot.wantsLayer = true
        redDot.layer?.backgroundColor = NSColor(srgbRed: 1.0, green: 0.25, blue: 0.22, alpha: 1.0).cgColor
        redDot.layer?.cornerRadius = 4
        redDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            redDot.widthAnchor.constraint(equalToConstant: 8),
            redDot.heightAnchor.constraint(equalToConstant: 8)
        ])

        timerLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        timerLabel.textColor = .white
        timerLabel.setContentHuggingPriority(.required, for: .horizontal)

        pauseBtn.target = self
        pauseBtn.action = #selector(pauseClicked)
        pauseBtn.toolTip = L10n.videoPauseTooltip
        pauseBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            pauseBtn.widthAnchor.constraint(equalToConstant: 24),
            pauseBtn.heightAnchor.constraint(equalToConstant: 24)
        ])

        stopBtn.accentStyle = .recordRed
        stopBtn.target = self
        stopBtn.action = #selector(stopClicked)
        stopBtn.toolTip = L10n.videoStopTooltip
        stopBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stopBtn.widthAnchor.constraint(equalToConstant: 26),
            stopBtn.heightAnchor.constraint(equalToConstant: 24)
        ])

        sysAudioBtn.target = self
        sysAudioBtn.action = #selector(sysAudioClicked)
        sysAudioBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            sysAudioBtn.widthAnchor.constraint(equalToConstant: 24),
            sysAudioBtn.heightAnchor.constraint(equalToConstant: 24)
        ])

        micBtn.target = self
        micBtn.action = #selector(micClicked)
        micBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            micBtn.widthAnchor.constraint(equalToConstant: 24),
            micBtn.heightAnchor.constraint(equalToConstant: 24)
        ])

        cursorBtn.target = self
        cursorBtn.action = #selector(cursorClicked)
        cursorBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            cursorBtn.widthAnchor.constraint(equalToConstant: 24),
            cursorBtn.heightAnchor.constraint(equalToConstant: 24)
        ])

        drawToggleBtn.target = self
        drawToggleBtn.action = #selector(drawToggleClicked)
        drawToggleBtn.toolTip = L10n.videoDrawToggle
        drawToggleBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            drawToggleBtn.widthAnchor.constraint(equalToConstant: 26),
            drawToggleBtn.heightAnchor.constraint(equalToConstant: 24)
        ])

        // Collapsible Live Drawing Tools drawer (hidden completely when not drawing!)
        toolsDrawer.orientation = .horizontal
        toolsDrawer.alignment = .centerY
        toolsDrawer.spacing = 3

        let div = NSView()
        div.wantsLayer = true
        div.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.18).cgColor
        div.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            div.widthAnchor.constraint(equalToConstant: 1),
            div.heightAnchor.constraint(equalToConstant: 16)
        ])
        toolsDrawer.addArrangedSubview(div)

        for (idx, tool) in drawTools.enumerated() {
            let btn = HUDIconButton(
                image: ToolbarSymbolFactory.image(for: tool),
                tooltip: tool.label,
                target: self,
                action: #selector(toolClicked(_:))
            )
            btn.tag = idx
            btn.toolTip = tool.label
            btn.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                btn.widthAnchor.constraint(equalToConstant: 24),
                btn.heightAnchor.constraint(equalToConstant: 24)
            ])
            toolButtons[tool] = btn
            toolsDrawer.addArrangedSubview(btn)
        }

        colorBtn = ColorDotButton(color: .red, tooltip: L10n.toolColor, target: self, action: #selector(cycleColorClicked))
        colorBtn.toolTip = L10n.toolColor
        colorBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            colorBtn.widthAnchor.constraint(equalToConstant: 22),
            colorBtn.heightAnchor.constraint(equalToConstant: 22)
        ])
        toolsDrawer.addArrangedSubview(colorBtn)

        // Compact ephemeral max-drawings cycle pill (∞ / 1 / 2 / 3 / 5)
        maxDrawingsBtn = NSButton(title: AppSettings.shared.videoMaxDrawings.badgeText, target: self, action: #selector(maxDrawingsClicked))
        maxDrawingsBtn.isBordered = false
        maxDrawingsBtn.wantsLayer = true
        maxDrawingsBtn.layer?.cornerRadius = 6
        maxDrawingsBtn.layer?.borderWidth = 1
        maxDrawingsBtn.layer?.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor
        maxDrawingsBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            maxDrawingsBtn.widthAnchor.constraint(equalToConstant: 24),
            maxDrawingsBtn.heightAnchor.constraint(equalToConstant: 22)
        ])
        toolsDrawer.addArrangedSubview(maxDrawingsBtn)
        updateMaxDrawingsBadge(AppSettings.shared.videoMaxDrawings)

        let undoKey = AppSettings.shared.undoVideoDrawingHotkey.displayString
        undoBtn = HUDIconButton(symbolName: "arrow.uturn.backward", pointSize: 12, tooltip: "\(L10n.toolUndo) (\(undoKey))", target: self, action: #selector(undoClicked))
        undoBtn.toolTip = "\(L10n.settingsUndoVideoDrawingShortcut) (\(undoKey))"
        undoBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            undoBtn.widthAnchor.constraint(equalToConstant: 24),
            undoBtn.heightAnchor.constraint(equalToConstant: 24)
        ])
        toolsDrawer.addArrangedSubview(undoBtn)

        let clearKey = AppSettings.shared.clearVideoDrawingsHotkey.displayString
        clearBtn = HUDIconButton(symbolName: "trash", pointSize: 12, tooltip: "\(L10n.videoClearDrawings) (\(clearKey))", target: self, action: #selector(clearClicked))
        clearBtn.toolTip = "\(L10n.settingsClearVideoDrawingsShortcut) (\(clearKey))"
        clearBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            clearBtn.widthAnchor.constraint(equalToConstant: 24),
            clearBtn.heightAnchor.constraint(equalToConstant: 24)
        ])
        toolsDrawer.addArrangedSubview(clearBtn)

        toolsDrawer.isHidden = true

        mainStack.orientation = .horizontal
        mainStack.alignment = .centerY
        mainStack.spacing = 6
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        mainStack.addArrangedSubview(redDot)
        mainStack.addArrangedSubview(timerLabel)
        mainStack.addArrangedSubview(pauseBtn)
        mainStack.addArrangedSubview(stopBtn)
        mainStack.addArrangedSubview(sysAudioBtn)
        mainStack.addArrangedSubview(micBtn)
        mainStack.addArrangedSubview(cursorBtn)
        mainStack.addArrangedSubview(drawToggleBtn)
        mainStack.addArrangedSubview(toolsDrawer)

        effectView.addSubview(mainStack)
        NSLayoutConstraint.activate([
            mainStack.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 10),
            mainStack.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -8),
            mainStack.centerYAnchor.constraint(equalTo: effectView.centerYAnchor)
        ])

        installTrackingArea()
    }

    private func installTrackingArea() {
        if let existing = trackingAreaRef {
            effectView.removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: effectView.bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        effectView.addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        collapseWorkItem?.cancel()
        applyCollapsedState(collapsed: false, animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        scheduleAutoCollapseIfIdle()
    }

    // Allow dragging the unobtrusive pill anywhere on screen
    override func mouseDown(with event: NSEvent) {
        dragStartScreenPoint = NSEvent.mouseLocation
        dragStartWindowOrigin = frame.origin
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let startMouse = dragStartScreenPoint, let startOrigin = dragStartWindowOrigin else { return }
        let cur = NSEvent.mouseLocation
        let newOrigin = CGPoint(x: startOrigin.x + (cur.x - startMouse.x), y: startOrigin.y + (cur.y - startMouse.y))
        setFrameOrigin(newOrigin)
    }

    override func mouseUp(with event: NSEvent) {
        dragStartScreenPoint = nil
        dragStartWindowOrigin = nil
        super.mouseUp(with: event)
    }

    func updateElapsed(seconds: Int, isPaused: Bool) {
        self.isPausedVisual = isPaused
        let m = seconds / 60
        let s = seconds % 60
        timerLabel.stringValue = String(format: "%02d:%02d", m, s)
        if isPaused {
            redDot.layer?.backgroundColor = NSColor.systemOrange.cgColor
            redDot.alphaValue = 1.0
        } else {
            redDot.layer?.backgroundColor = NSColor(srgbRed: 1.0, green: 0.25, blue: 0.22, alpha: 1.0).cgColor
            redDot.alphaValue = (seconds % 2 == 0) ? 1.0 : 0.45
        }
        let cfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .bold)
        pauseBtn.image = NSImage(systemSymbolName: isPaused ? "play.fill" : "pause.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg)
        pauseBtn.isSelectedTool = isPaused
        pauseBtn.toolTip = isPaused ? L10n.videoResumeTooltip : L10n.videoPauseTooltip
    }

    func updateMicSpeakingGlow(_ isSpeaking: Bool) {
        guard micBtn.isEnabled && micBtn.isSelectedTool else { return }
        micBtn.contentTintColor = isSpeaking
            ? NSColor(srgbRed: 0.28, green: 0.92, blue: 0.48, alpha: 1.0)
            : .white
    }

    func updateAudioAndCursorState(systemOn: Bool, micAvailable: Bool, micOn: Bool, micName: String?, cursorOn: Bool) {
        let cfg = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
        sysAudioBtn.image = NSImage(systemSymbolName: systemOn ? "speaker.wave.2.fill" : "speaker.slash", accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg)
        sysAudioBtn.isSelectedTool = systemOn
        sysAudioBtn.toolTip = L10n.videoSystemAudioTooltip(systemOn)

        micBtn.isEnabled = micAvailable
        let activeMic = micAvailable && micOn
        micBtn.image = NSImage(systemSymbolName: activeMic ? "mic.fill" : "mic.slash", accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg)
        micBtn.isSelectedTool = activeMic
        micBtn.toolTip = L10n.videoMicTooltip(activeMic, deviceName: micName)

        cursorBtn.image = cursorOn
            ? NSImage(systemSymbolName: "cursorarrow", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
            : ToolbarSymbolFactory.makeCursorHiddenIcon()
        cursorBtn.isSelectedTool = cursorOn
        cursorBtn.toolTip = L10n.videoCursorTooltip(cursorOn)
    }

    func updateMaxDrawingsBadge(_ option: VideoMaxDrawingsOption) {
        let isLimited = (option != .unlimited)
        maxDrawingsBtn.attributedTitle = NSAttributedString(
            string: option.badgeText,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .bold),
                .foregroundColor: NSColor.white
            ]
        )
        maxDrawingsBtn.layer?.backgroundColor = (isLimited
            ? NSColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 0.85)
            : NSColor.white.withAlphaComponent(0.10)
        ).cgColor
        maxDrawingsBtn.toolTip = L10n.videoMaxDrawingsTooltip(option.rawValue)
    }

    func updateDrawingState(isActive: Bool, tool: AnnotationTool, color: AnnotationColor, hasDrawings: Bool) {
        self.isDrawingActive = isActive
        drawToggleBtn.isSelectedTool = isActive
        toolsDrawer.isHidden = !isActive
        colorBtn.dotColor = color
        undoBtn.isEnabled = hasDrawings
        clearBtn.isEnabled = hasDrawings
        for (t, btn) in toolButtons {
            btn.isSelectedTool = (t == tool)
        }

        if isActive {
            collapseWorkItem?.cancel()
            applyCollapsedState(collapsed: false, animated: true)
        } else {
            resizeToFit(animated: true)
            scheduleAutoCollapseIfIdle()
        }
    }

    private func playIntroAttentionPulse() {
        guard let layer = effectView.layer else { return }
        let borderAnim = CABasicAnimation(keyPath: "borderColor")
        borderAnim.fromValue = NSColor(srgbRed: 1.0, green: 0.32, blue: 0.28, alpha: 0.95).cgColor
        borderAnim.toValue = NSColor.white.withAlphaComponent(0.20).cgColor
        borderAnim.duration = 0.65
        borderAnim.autoreverses = true
        borderAnim.repeatCount = 3

        let widthAnim = CABasicAnimation(keyPath: "borderWidth")
        widthAnim.fromValue = 2.4
        widthAnim.toValue = 1.0
        widthAnim.duration = 0.65
        widthAnim.autoreverses = true
        widthAnim.repeatCount = 3

        layer.add(borderAnim, forKey: "introBorderColorPulse")
        layer.add(widthAnim, forKey: "introBorderWidthPulse")
    }

    private func scheduleAutoCollapseIfIdle(delay: TimeInterval = 1.4) {
        collapseWorkItem?.cancel()
        guard !isHovered && !isDrawingActive else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isHovered, !self.isDrawingActive else { return }
            self.applyCollapsedState(collapsed: true, animated: true)
        }
        collapseWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func applyCollapsedState(collapsed: Bool, animated: Bool) {
        self.isCollapsed = collapsed
        pauseBtn.isHidden = collapsed
        stopBtn.isHidden = collapsed
        sysAudioBtn.isHidden = collapsed
        micBtn.isHidden = collapsed
        cursorBtn.isHidden = collapsed
        drawToggleBtn.isHidden = collapsed
        toolsDrawer.isHidden = collapsed || !isDrawingActive

        let targetAlpha: CGFloat = collapsed ? 0.56 : 0.98
        resizeToFit(animated: animated, targetAlpha: targetAlpha)
    }

    private func resizeToFit(animated: Bool, targetAlpha: CGFloat? = nil) {
        effectView.layoutSubtreeIfNeeded()
        let fit = mainStack.fittingSize
        let targetWidth = max(76, ceil(fit.width) + 20)
        let targetHeight: CGFloat = 34

        var newFrame = frame
        let screenFrame = (self.screen ?? NSScreen.main)?.frame
        let isAnchoredRight = screenFrame.map { frame.midX > $0.midX } ?? true

        newFrame.size = NSSize(width: targetWidth, height: targetHeight)
        if isAnchoredRight {
            // Keep right edge anchored so expanding grows smoothly leftward from the bottom-right corner
            newFrame.origin.x = frame.maxX - targetWidth
        } else {
            newFrame.origin.x = frame.minX
        }

        if let sf = screenFrame {
            let minX = sf.minX + 12
            let maxX = sf.maxX - targetWidth - 16
            newFrame.origin.x = max(minX, min(maxX, newFrame.origin.x))
        }

        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                animator().setFrame(newFrame, display: true)
                if let targetAlpha {
                    animator().alphaValue = targetAlpha
                }
            }
        } else {
            setFrame(newFrame, display: true)
            if let targetAlpha {
                alphaValue = targetAlpha
            }
        }
    }

    @objc private func pauseClicked() { onTogglePause?() }
    @objc private func stopClicked() { onStop?() }
    @objc private func sysAudioClicked() { onToggleSystemAudio?() }
    @objc private func micClicked() { onToggleMicrophone?() }
    @objc private func cursorClicked() { onToggleCursor?() }
    @objc private func maxDrawingsClicked() { onCycleMaxDrawings?() }
    @objc private func drawToggleClicked() { onToggleDrawMode?() }
    @objc private func toolClicked(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < drawTools.count else { return }
        onSelectTool?(drawTools[sender.tag])
    }
    @objc private func cycleColorClicked() {
        let palette = AnnotationColor.palette
        colorIndex = (colorIndex + 1) % palette.count
        onSelectColor?(palette[colorIndex])
    }
    @objc private func undoClicked() { onUndo?() }
    @objc private func clearClicked() { onClear?() }
}

// MARK: - Recording Session Coordinator

@MainActor
public final class ScreenRecordingSessionController {
    private let recorder = ScreenVideoRecorder()
    private var borderWindow: RecordingBorderWindow?
    private var annotationWindow: LiveVideoAnnotationWindow?
    private var controlPanel: RecordingControlPanel?
    private var elapsedTimer: Timer?
    private var lastTickDate: Date?
    private var accumulatedActiveSeconds: TimeInterval = 0
    private var activeScreen: NSScreen?
    private var liveSystemAudioOn: Bool = true
    private var liveMicAvailable: Bool = false
    private var liveMicOn: Bool = false
    private var liveMicName: String?
    private var liveCursorOn: Bool = true

    public private(set) var isRecording = false
    public private(set) var isPaused = false
    public var onRecordingStateChanged: ((Bool, Bool, Int) -> Void)?
    public var onVideoSaved: ((URL) -> Void)?

    public init() {}

    public func startRecording(
        display: CapturedDisplay,
        selectionInDisplayPoints: CGRect
    ) {
        guard !isRecording else { return }

        // Convert top-left display-point selection into global AppKit screen coordinates (bottom-left origin)
        let sel = selectionInDisplayPoints.standardized
        let appKitRect = CGRect(
            x: display.screenFrame.minX + sel.minX,
            y: display.screenFrame.maxY - sel.maxY,
            width: sel.width,
            height: sel.height
        )

        let targetScreen = NSScreen.screens.first { s in
            guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDirectDisplayID(n.uint32Value) == display.displayID
        } ?? NSScreen.main
        self.activeScreen = targetScreen

        // 1. Create translucent 1.5px border window (click-through & excluded from video)
        let borderWin = RecordingBorderWindow(recordingAppKitRect: appKitRect)
        borderWin.orderFrontRegardless()
        self.borderWindow = borderWin

        // 2. Create live video annotation layer (click-through until user toggles Draw, INCLUDED in video)
        let annoWin = LiveVideoAnnotationWindow(recordingAppKitRect: appKitRect)
        annoWin.orderFrontRegardless()
        self.annotationWindow = annoWin

        // 3. Create auto-hiding unobtrusive floating control pill at bottom-right Dock height (empty space!)
        let pillAnchor = Self.computeControlPillAnchor(screen: targetScreen, screenFrame: display.screenFrame)
        let panel = RecordingControlPanel(anchorPoint: pillAnchor)
        panel.orderFrontRegardless()
        self.controlPanel = panel

        wirePanelAndAnnotationCallbacks()

        let annotationWindowID = CGWindowID(annoWin.windowNumber)

        let settings = AppSettings.shared
        self.liveSystemAudioOn = settings.recordSystemAudio
        self.liveMicOn = settings.recordMicrophone
        self.liveMicAvailable = settings.recordMicrophone
        self.liveMicName = AudioDeviceCatalog.activeMicrophoneDisplayName(for: settings.selectedMicrophoneID)
        self.liveCursorOn = settings.recordCursor
        panel.updateAudioAndCursorState(
            systemOn: liveSystemAudioOn,
            micAvailable: liveMicAvailable,
            micOn: liveMicOn,
            micName: liveMicName,
            cursorOn: liveCursorOn
        )

        isRecording = true
        isPaused = false
        accumulatedActiveSeconds = 0
        lastTickDate = Date()
        onRecordingStateChanged?(true, false, 0)

        elapsedTimer?.invalidate()
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isRecording else { return }
                let now = Date()
                if !self.isPaused, let last = self.lastTickDate {
                    self.accumulatedActiveSeconds += now.timeIntervalSince(last)
                }
                self.lastTickDate = now
                let secs = max(0, Int(self.accumulatedActiveSeconds))
                self.controlPanel?.updateElapsed(seconds: secs, isPaused: self.isPaused)
                self.recorder.syncMacMicrophoneMode(MacMicrophoneMode.current())
                self.onRecordingStateChanged?(true, self.isPaused, secs)
            }
        }

        recorder.onUnexpectedStop = { [weak self] error in
            Task { @MainActor in
                self?.cleanupUI()
                if let error {
                    ToastHUD.shared.show(
                        title: L10n.errorTitle,
                        subtitle: error.localizedDescription,
                        symbolName: "exclamationmark.triangle.fill",
                        accentColor: .systemOrange,
                        onScreen: self?.activeScreen
                    )
                }
            }
        }

        recorder.onMicLevel = { [weak self] level in
            let speaking = level > 0.06
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isRecording, self.liveMicOn else { return }
                self.controlPanel?.updateMicSpeakingGlow(speaking)
            }
        }

        recorder.onActiveMicrophoneChanged = { [weak self] newMicName in
            Task { @MainActor in
                guard let self, self.isRecording else { return }
                self.liveMicName = newMicName
                self.controlPanel?.updateAudioAndCursorState(
                    systemOn: self.liveSystemAudioOn,
                    micAvailable: self.liveMicAvailable,
                    micOn: self.liveMicOn,
                    micName: self.liveMicName,
                    cursorOn: self.liveCursorOn
                )
                ToastHUD.shared.show(
                    title: L10n.videoMicSwitchedTitle,
                    subtitle: newMicName,
                    symbolName: "mic.fill",
                    accentColor: .systemGreen,
                    onScreen: self.activeScreen
                )
            }
        }

        Task { @MainActor in
            // Allow 1 frame for LiveVideoAnnotationWindow to register with WindowServer so exceptingWindows matches cleanly
            try? await Task.sleep(nanoseconds: 40_000_000)
            do {
                let audioStatus = try await self.recorder.startRecording(
                    displayID: display.displayID,
                    selectionInDisplayPoints: sel,
                    backingScaleFactor: display.backingScaleFactor,
                    annotationWindowID: annotationWindowID,
                    hideSystemNotifications: settings.hideSystemNotificationsInVideo,
                    hiddenAppBundleIDs: Set(settings.hiddenVideoAppBundleIDs),
                    quality: settings.videoQuality,
                    fps: settings.videoFrameRate,
                    capturesSystemAudio: settings.recordSystemAudio,
                    capturesMicrophone: settings.recordMicrophone,
                    microphoneDeviceID: settings.selectedMicrophoneID.isEmpty ? nil : settings.selectedMicrophoneID,
                    autoDuckSystemAudio: settings.autoDuckSystemAudio,
                    showsCursor: settings.recordCursor,
                    outputDirectory: settings.videoSaveDirectoryURL
                )
                self.liveSystemAudioOn = audioStatus.systemActive
                self.liveMicAvailable = audioStatus.micActive
                self.liveMicOn = audioStatus.micActive
                if let resolvedName = audioStatus.micName {
                    self.liveMicName = resolvedName
                }
                self.controlPanel?.updateAudioAndCursorState(
                    systemOn: self.liveSystemAudioOn,
                    micAvailable: self.liveMicAvailable,
                    micOn: self.liveMicOn,
                    micName: self.liveMicName,
                    cursorOn: self.liveCursorOn
                )
                if audioStatus.micPermissionDenied {
                    ToastHUD.shared.show(
                        title: L10n.settingsMicrophoneInput,
                        subtitle: L10n.settingsMicPermissionMissing,
                        symbolName: "mic.slash.fill",
                        accentColor: .systemOrange,
                        onScreen: self.activeScreen
                    )
                }
            } catch {
                self.cleanupUI()
                if case VideoRecorderError.permissionDenied = error {
                    self.presentPermissionPrompt()
                } else {
                    self.presentError(error.localizedDescription)
                }
            }
        }
    }

    /// Globally triggered via configurable shortcut (active only while recording) to undo the last video annotation.
    public func undoLastVideoDrawing() {
        guard isRecording, let annoView = annotationWindow?.annotationView else { return }
        if annoView.history.undo() {
            annoView.needsDisplay = true
            syncPanelDrawingState()
        }
    }

    /// Globally triggered via configurable shortcut (active only while recording) to clear all video annotations.
    public func clearAllVideoDrawings() {
        guard isRecording, let annoView = annotationWindow?.annotationView else { return }
        guard !annoView.history.items.isEmpty else { return }
        annoView.history.clearAll(recordUndo: true)
        annoView.needsDisplay = true
        syncPanelDrawingState()
    }

    private func syncPanelDrawingState() {
        guard let panel = controlPanel, let annoView = annotationWindow?.annotationView else { return }
        panel.updateDrawingState(
            isActive: annoView.isDrawingEnabled,
            tool: annoView.activeTool,
            color: annoView.activeColor,
            hasDrawings: !annoView.history.items.isEmpty
        )
    }

    public func togglePauseResume() {
        guard isRecording else { return }
        let now = Date()
        if !isPaused, let last = lastTickDate {
            accumulatedActiveSeconds += now.timeIntervalSince(last)
        }
        lastTickDate = now
        isPaused.toggle()
        recorder.setPaused(isPaused)
        let secs = max(0, Int(accumulatedActiveSeconds))
        controlPanel?.updateElapsed(seconds: secs, isPaused: isPaused)
        onRecordingStateChanged?(true, isPaused, secs)
    }

    public func stopRecording() {
        guard isRecording else { return }
        let targetScreen = activeScreen

        // Remove overlays immediately so user gets instant visual confirmation
        cleanupUI()

        ToastHUD.shared.show(
            title: L10n.videoSavingTitle,
            subtitle: "MP4 / MOV",
            symbolName: "film.fill",
            accentColor: .systemBlue,
            onScreen: targetScreen
        )

        Task { @MainActor in
            do {
                let result = try await self.recorder.stopRecording()
                self.onVideoSaved?(result.fileURL)

                var copiedSuffix = ""
                if AppSettings.shared.copyVideoToClipboard {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.writeObjects([result.fileURL as NSURL])
                    copiedSuffix = " • \(L10n.videoCopiedTag)"
                }

                if AppSettings.shared.playSound {
                    NSSound(named: NSSound.Name("Pop"))?.play()
                }
                let durationStr = String(format: "%.1fs", result.durationSeconds)
                ToastHUD.shared.show(
                    title: L10n.videoRecordingToastTitle,
                    subtitle: "\(result.fileURL.lastPathComponent) • \(result.pixelWidth)×\(result.pixelHeight) • \(result.fps) FPS • \(durationStr)\(copiedSuffix)",
                    symbolName: "checkmark.circle.fill",
                    onScreen: targetScreen
                )
            } catch {
                self.presentError(error.localizedDescription)
            }
        }
    }

    private func wirePanelAndAnnotationCallbacks() {
        guard let panel = controlPanel, let annoWin = annotationWindow else { return }
        let annoView = annoWin.annotationView

        let syncState = { [weak panel, weak annoView] in
            guard let panel, let annoView else { return }
            panel.updateDrawingState(
                isActive: annoView.isDrawingEnabled,
                tool: annoView.activeTool,
                color: annoView.activeColor,
                hasDrawings: !annoView.history.items.isEmpty
            )
        }

        panel.onTogglePause = { [weak self] in
            self?.togglePauseResume()
        }

        panel.onStop = { [weak self] in
            self?.stopRecording()
        }

        panel.onToggleSystemAudio = { [weak self] in
            guard let self else { return }
            self.liveSystemAudioOn.toggle()
            self.recorder.setSystemAudioMuted(!self.liveSystemAudioOn)
            self.controlPanel?.updateAudioAndCursorState(
                systemOn: self.liveSystemAudioOn,
                micAvailable: self.liveMicAvailable,
                micOn: self.liveMicOn,
                micName: self.liveMicName,
                cursorOn: self.liveCursorOn
            )
        }

        panel.onToggleMicrophone = { [weak self] in
            guard let self, self.liveMicAvailable else { return }
            self.liveMicOn.toggle()
            self.recorder.setMicrophoneMuted(!self.liveMicOn)
            self.controlPanel?.updateAudioAndCursorState(
                systemOn: self.liveSystemAudioOn,
                micAvailable: self.liveMicAvailable,
                micOn: self.liveMicOn,
                micName: self.liveMicName,
                cursorOn: self.liveCursorOn
            )
        }

        panel.onToggleCursor = { [weak self] in
            guard let self else { return }
            self.liveCursorOn.toggle()
            AppSettings.shared.recordCursor = self.liveCursorOn
            self.recorder.setCursorVisible(self.liveCursorOn)
            self.controlPanel?.updateAudioAndCursorState(
                systemOn: self.liveSystemAudioOn,
                micAvailable: self.liveMicAvailable,
                micOn: self.liveMicOn,
                micName: self.liveMicName,
                cursorOn: self.liveCursorOn
            )
        }

        panel.onCycleMaxDrawings = { [weak self, weak annoView, weak panel] in
            guard let self else { return }
            let nextOption = AppSettings.shared.videoMaxDrawings.next
            AppSettings.shared.videoMaxDrawings = nextOption
            panel?.updateMaxDrawingsBadge(nextOption)
            if nextOption.rawValue > 0, let av = annoView {
                av.history.trimOldest(toMax: nextOption.rawValue, recordUndo: true)
                av.needsDisplay = true
                self.syncPanelDrawingState()
            }
        }

        panel.onToggleDrawMode = { [weak annoWin, weak annoView] in
            guard let annoWin, let annoView else { return }
            let next = !annoView.isDrawingEnabled
            annoView.isDrawingEnabled = next
            annoWin.ignoresMouseEvents = !next
            if next {
                NSApp.activate(ignoringOtherApps: true)
                annoWin.makeKeyAndOrderFront(nil)
                annoWin.makeFirstResponder(annoView)
                NSCursor.crosshair.set()
            } else {
                NSCursor.arrow.set()
            }
            syncState()
        }

        panel.onSelectTool = { [weak annoView] tool in
            annoView?.activeTool = tool
            syncState()
        }

        panel.onSelectColor = { [weak annoView] color in
            annoView?.activeColor = color
            syncState()
        }

        panel.onUndo = { [weak annoView] in
            if annoView?.history.undo() == true {
                annoView?.needsDisplay = true
                syncState()
            }
        }

        panel.onClear = { [weak annoView] in
            annoView?.history.clearAll(recordUndo: true)
            annoView?.needsDisplay = true
            syncState()
        }

        annoView.onExitDrawingMode = { [weak annoWin, weak annoView] in
            annoView?.isDrawingEnabled = false
            annoWin?.ignoresMouseEvents = true
            NSCursor.arrow.set()
            syncState()
        }

        annoView.onAnnotationsChanged = {
            syncState()
        }
    }

    private func cleanupUI() {
        isRecording = false
        isPaused = false
        lastTickDate = nil
        accumulatedActiveSeconds = 0
        elapsedTimer?.invalidate()
        elapsedTimer = nil

        borderWindow?.orderOut(nil)
        borderWindow?.close()
        borderWindow = nil

        annotationWindow?.orderOut(nil)
        annotationWindow?.close()
        annotationWindow = nil

        controlPanel?.orderOut(nil)
        controlPanel?.close()
        controlPanel = nil

        NSCursor.arrow.set()
        onRecordingStateChanged?(false, false, 0)
    }

    private static func computeControlPillAnchor(screen: NSScreen?, screenFrame: CGRect) -> CGPoint {
        let initialWidth: CGFloat = 262
        let pillHeight: CGFloat = 34
        let rightMargin: CGFloat = 22

        // Bottom-right corner aligned cleanly with Dock height (open empty space to the right of the centered macOS Dock).
        // If the user's Dock is positioned on the right edge, stay cleanly to the left of the right Dock.
        let rightEdge = (screen != nil && screen!.visibleFrame.maxX < screenFrame.maxX - 4)
            ? screen!.visibleFrame.maxX
            : screenFrame.maxX

        let dockHeight = screen.map { max(0, $0.visibleFrame.minY - screenFrame.minY) } ?? 0
        let bottomY: CGFloat
        if dockHeight >= 36 {
            // Center vertically right inside the Dock band at the empty bottom-right corner
            bottomY = screenFrame.minY + max(14, (dockHeight - pillHeight) * 0.5)
        } else {
            bottomY = screenFrame.minY + 18
        }

        let x = max(screenFrame.minX + 12, rightEdge - initialWidth - rightMargin)
        return CGPoint(x: x, y: bottomY)
    }

    private func presentPermissionPrompt() {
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

    private func presentError(_ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.errorTitle
        alert.informativeText = message
        alert.addButton(withTitle: L10n.okButton)
        alert.runModal()
    }
}
