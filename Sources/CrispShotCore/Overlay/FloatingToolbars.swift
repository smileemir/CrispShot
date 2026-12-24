import AppKit
import Foundation

// MARK: - Custom Redact Icon (macOS Preview style diagonal-hatch box)

enum ToolbarSymbolFactory {
    static func makeRedactIcon() -> NSImage {
        let size = NSSize(width: 15, height: 15)
        let img = NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let box = rect.insetBy(dx: 1.5, dy: 2.0)
            let path = CGPath(roundedRect: box, cornerWidth: 2.2, cornerHeight: 2.2, transform: nil)

            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(1.3)
            ctx.addPath(path)
            ctx.strokePath()

            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            ctx.setLineWidth(1.1)
            for offset in stride(from: -box.height, through: box.width + box.height, by: 3.6) {
                ctx.move(to: CGPoint(x: box.minX + offset, y: box.minY))
                ctx.addLine(to: CGPoint(x: box.minX + offset + box.height, y: box.maxY))
            }
            ctx.strokePath()
            ctx.restoreGState()
            return true
        }
        img.isTemplate = true
        return img
    }

    static func makeCursorHiddenIcon() -> NSImage {
        let size = NSSize(width: 15, height: 15)
        let img = NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let cfg = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold)
            if let arrow = NSImage(systemSymbolName: "cursorarrow", accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg) {
                arrow.draw(in: rect.insetBy(dx: 1.5, dy: 1.5), from: .zero, operation: .sourceOver, fraction: 0.55)
            }
            // Crisp diagonal slash over cursor
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(1.5)
            ctx.setLineCap(.round)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: 2.2, y: 2.2))
            ctx.addLine(to: CGPoint(x: 12.8, y: 12.8))
            ctx.strokePath()
            return true
        }
        img.isTemplate = true
        return img
    }

    static func image(for tool: AnnotationTool) -> NSImage? {
        if tool == .redact {
            return makeRedactIcon()
        }
        let cfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
        return NSImage(systemSymbolName: tool.symbolName, accessibilityDescription: tool.label)?
            .withSymbolConfiguration(cfg)
    }
}

// MARK: - Delayed Floating Tooltip Bubble (1.15s hover delay, zero overlap)

final class DelayedTooltipBubble: NSVisualEffectView {
    private let label = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        isHidden = true

        label.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(text: String, anchoredTo targetView: NSView, in canvasView: NSView, preferAbove: Bool) {
        guard !text.isEmpty else {
            isHidden = true
            return
        }
        label.stringValue = text
        layoutSubtreeIfNeeded()
        let textSize = label.intrinsicContentSize
        let size = NSSize(width: ceil(textSize.width) + 18, height: ceil(textSize.height) + 10)

        let targetFrameInCanvas = canvasView.convert(targetView.bounds, from: targetView)
        let canvasBounds = canvasView.bounds
        let margin: CGFloat = 8

        var x: CGFloat
        var y: CGFloat

        if preferAbove {
            x = targetFrameInCanvas.midX - size.width * 0.5
            y = targetFrameInCanvas.minY - size.height - 8
            if y < margin {
                y = targetFrameInCanvas.maxY + 8
            }
        } else {
            // Vertical toolbar: place beside the button (left first, flip right if clipped)
            x = targetFrameInCanvas.minX - size.width - 10
            if x < margin {
                x = targetFrameInCanvas.maxX + 10
            }
            y = targetFrameInCanvas.midY - size.height * 0.5
        }

        x = max(margin, min(canvasBounds.maxX - size.width - margin, x))
        y = max(margin, min(canvasBounds.maxY - size.height - margin, y))

        frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
        alphaValue = 0
        isHidden = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            animator().alphaValue = 1.0
        }
    }

    func hide() {
        isHidden = true
        alphaValue = 0
    }
}

// MARK: - HUD Icon Button (Zero-overlap hover + 1.15s delayed tooltip)

final class HUDIconButton: NSButton {
    var isSelectedTool: Bool = false {
        didSet { updateAppearance() }
    }

    var accentStyle: AccentStyle = .none {
        didSet { updateAppearance() }
    }

    enum AccentStyle {
        case none
        case primaryBlue
        case recordRed
        case subtleRedTint
    }

    var delayedTooltipText: String = ""
    var tooltipPreferAbove: Bool = false
    var onHoverStarted: ((HUDIconButton) -> Void)?
    var onShowDelayedTooltip: ((NSView, String, Bool) -> Void)?
    var onHideDelayedTooltip: (() -> Void)?

    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?
    private var tooltipWorkItem: DispatchWorkItem?

    init(
        image: NSImage?,
        tooltip: String,
        preferTooltipAbove: Bool = false,
        target: AnyObject?,
        action: Selector?
    ) {
        self.delayedTooltipText = tooltip
        self.tooltipPreferAbove = preferTooltipAbove
        super.init(frame: .zero)
        self.target = target
        self.action = action
        self.toolTip = nil // Managed by custom 1.15s delayed glass bubble
        self.isBordered = false
        self.bezelStyle = .regularSquare
        self.focusRingType = .none
        self.title = ""
        self.imagePosition = .imageOnly
        self.image = image
        self.wantsLayer = true
        self.layer?.cornerRadius = 6.5
        self.layer?.masksToBounds = true
        updateAppearance()
    }

    convenience init(
        symbolName: String,
        pointSize: CGFloat = 13.5,
        weight: NSFont.Weight = .medium,
        tooltip: String,
        preferTooltipAbove: Bool = false,
        target: AnyObject?,
        action: Selector?
    ) {
        let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: tooltip)?
            .withSymbolConfiguration(cfg)
        self.init(
            image: img,
            tooltip: tooltip,
            preferTooltipAbove: preferTooltipAbove,
            target: target,
            action: action
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isEnabled: Bool {
        didSet {
            if !isEnabled { clearHoverState() }
            updateAppearance()
        }
    }

    func clearHoverState() {
        tooltipWorkItem?.cancel()
        tooltipWorkItem = nil
        if isHovered {
            isHovered = false
            updateAppearance()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverStarted?(self)
        isHovered = true
        updateAppearance()

        tooltipWorkItem?.cancel()
        guard !delayedTooltipText.isEmpty else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isHovered, !self.isHiddenOrHasHiddenAncestor else { return }
            self.onShowDelayedTooltip?(self, self.delayedTooltipText, self.tooltipPreferAbove)
        }
        tooltipWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.15, execute: work)
    }

    override func mouseExited(with event: NSEvent) {
        tooltipWorkItem?.cancel()
        tooltipWorkItem = nil
        isHovered = false
        updateAppearance()
        onHideDelayedTooltip?()
    }

    override func mouseDown(with event: NSEvent) {
        tooltipWorkItem?.cancel()
        tooltipWorkItem = nil
        onHideDelayedTooltip?()
        super.mouseDown(with: event)
    }

    private func updateAppearance() {
        alphaValue = isEnabled ? 1.0 : 0.32

        switch accentStyle {
        case .primaryBlue:
            layer?.backgroundColor = (isHovered
                ? NSColor(srgbRed: 0.14, green: 0.58, blue: 1.0, alpha: 1.0)
                : NSColor(srgbRed: 0.04, green: 0.50, blue: 1.0, alpha: 1.0)
            ).cgColor
            contentTintColor = .white
            return
        case .recordRed:
            layer?.backgroundColor = (isHovered
                ? NSColor(srgbRed: 1.0, green: 0.28, blue: 0.24, alpha: 1.0)
                : NSColor(srgbRed: 0.92, green: 0.20, blue: 0.18, alpha: 1.0)
            ).cgColor
            contentTintColor = .white
            return
        case .subtleRedTint:
            layer?.backgroundColor = (isHovered && isEnabled)
                ? NSColor(srgbRed: 1.0, green: 0.24, blue: 0.20, alpha: 0.25).cgColor
                : NSColor.clear.cgColor
            contentTintColor = NSColor(srgbRed: 1.0, green: 0.36, blue: 0.32, alpha: 0.95)
            return
        case .none:
            break
        }

        if isSelectedTool {
            layer?.backgroundColor = NSColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 0.92).cgColor
            contentTintColor = .white
        } else if isHovered && isEnabled {
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.16).cgColor
            contentTintColor = .white
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            contentTintColor = NSColor.white.withAlphaComponent(0.88)
        }
    }
}

// MARK: - Color Dot Button

final class ColorDotButton: NSButton {
    var dotColor: AnnotationColor {
        didSet { needsDisplay = true }
    }

    var isSelectedDot: Bool = false {
        didSet { needsDisplay = true }
    }

    var delayedTooltipText: String = ""
    var onShowDelayedTooltip: ((NSView, String, Bool) -> Void)?
    var onHideDelayedTooltip: (() -> Void)?

    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?
    private var tooltipWorkItem: DispatchWorkItem?

    init(color: AnnotationColor, tooltip: String, target: AnyObject?, action: Selector?) {
        self.dotColor = color
        self.delayedTooltipText = tooltip
        super.init(frame: .zero)
        self.target = target
        self.action = action
        self.toolTip = nil
        self.isBordered = false
        self.title = ""
        self.wantsLayer = true
        self.layer?.cornerRadius = 6.5
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func clearHoverState() {
        tooltipWorkItem?.cancel()
        tooltipWorkItem = nil
        if isHovered {
            isHovered = false
            needsDisplay = true
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
        tooltipWorkItem?.cancel()
        guard !delayedTooltipText.isEmpty else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isHovered, !self.isHiddenOrHasHiddenAncestor else { return }
            self.onShowDelayedTooltip?(self, self.delayedTooltipText, false)
        }
        tooltipWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.15, execute: work)
    }

    override func mouseExited(with event: NSEvent) {
        tooltipWorkItem?.cancel()
        tooltipWorkItem = nil
        isHovered = false
        needsDisplay = true
        onHideDelayedTooltip?()
    }

    override func mouseDown(with event: NSEvent) {
        tooltipWorkItem?.cancel()
        tooltipWorkItem = nil
        onHideDelayedTooltip?()
        super.mouseDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        if isHovered {
            ctx.setFillColor(NSColor.white.withAlphaComponent(0.14).cgColor)
            let bg = CGPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), cornerWidth: 6, cornerHeight: 6, transform: nil)
            ctx.addPath(bg)
            ctx.fillPath()
        }

        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = min(bounds.width, bounds.height) * 0.30

        if isSelectedDot {
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(1.8)
            ctx.addArc(center: center, radius: radius + 3.0, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            ctx.strokePath()
        }

        ctx.setFillColor(dotColor.cgColor)
        ctx.addArc(center: center, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.fillPath()

        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.6).cgColor)
        ctx.setLineWidth(1.0)
        ctx.addArc(center: center, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()
    }
}

// MARK: - Stroke Size Button

final class StrokeSizeButton: NSButton {
    var dotDiameter: CGFloat {
        didSet { needsDisplay = true }
    }

    var delayedTooltipText: String = ""
    var onShowDelayedTooltip: ((NSView, String, Bool) -> Void)?
    var onHideDelayedTooltip: (() -> Void)?

    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?
    private var tooltipWorkItem: DispatchWorkItem?

    init(diameter: CGFloat, tooltip: String, target: AnyObject?, action: Selector?) {
        self.dotDiameter = diameter
        self.delayedTooltipText = tooltip
        super.init(frame: .zero)
        self.target = target
        self.action = action
        self.toolTip = nil
        self.isBordered = false
        self.title = ""
        self.wantsLayer = true
        self.layer?.cornerRadius = 6.5
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func clearHoverState() {
        tooltipWorkItem?.cancel()
        tooltipWorkItem = nil
        if isHovered {
            isHovered = false
            needsDisplay = true
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
        tooltipWorkItem?.cancel()
        guard !delayedTooltipText.isEmpty else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isHovered, !self.isHiddenOrHasHiddenAncestor else { return }
            self.onShowDelayedTooltip?(self, self.delayedTooltipText, false)
        }
        tooltipWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.15, execute: work)
    }

    override func mouseExited(with event: NSEvent) {
        tooltipWorkItem?.cancel()
        tooltipWorkItem = nil
        isHovered = false
        needsDisplay = true
        onHideDelayedTooltip?()
    }

    override func mouseDown(with event: NSEvent) {
        tooltipWorkItem?.cancel()
        tooltipWorkItem = nil
        onHideDelayedTooltip?()
        super.mouseDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        if isHovered {
            ctx.setFillColor(NSColor.white.withAlphaComponent(0.14).cgColor)
            let bg = CGPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), cornerWidth: 6, cornerHeight: 6, transform: nil)
            ctx.addPath(bg)
            ctx.fillPath()
        }
        let r = min(dotDiameter * 0.5, min(bounds.width, bounds.height) * 0.34)
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.92).cgColor)
        ctx.addArc(center: CGPoint(x: bounds.midX, y: bounds.midY), radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.fillPath()
    }
}

// MARK: - Floating Glass Container

class FloatingHUDContainer: NSVisualEffectView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        shadow = {
            let s = NSShadow()
            s.shadowColor = NSColor.black.withAlphaComponent(0.45)
            s.shadowOffset = NSSize(width: 0, height: -3)
            s.shadowBlurRadius = 12
            return s
        }()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
}

// MARK: - Compact Primary Annotation Toolbar (Vertical, Non-overlapping)

protocol AnnotationToolbarDelegate: AnyObject {
    func annotationToolbar(_ toolbar: AnnotationToolbarView, didSelectTool tool: AnnotationTool)
    func annotationToolbarDidToggleMoreTools(_ toolbar: AnnotationToolbarView)
    func annotationToolbarDidTogglePalette(_ toolbar: AnnotationToolbarView)
    func annotationToolbarDidCycleStrokeWidth(_ toolbar: AnnotationToolbarView)
    func annotationToolbarDidUndo(_ toolbar: AnnotationToolbarView)
}

final class AnnotationToolbarView: FloatingHUDContainer {
    weak var delegate: AnnotationToolbarDelegate?

    var onShowTooltip: ((NSView, String, Bool) -> Void)?
    var onHideTooltip: (() -> Void)?

    private var primaryToolButtons: [AnnotationTool: HUDIconButton] = [:]
    private var moreButton: HUDIconButton!
    private var colorButton: ColorDotButton!
    private var strokeButton: StrokeSizeButton!
    private var undoButton: HUDIconButton!
    private var allIconButtons: [HUDIconButton] = []

    static let width: CGFloat = 40

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func resetAllHovers() {
        for btn in allIconButtons { btn.clearHoverState() }
        colorButton.clearHoverState()
        strokeButton.clearHoverState()
    }

    private func setupUI() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5)
        ])

        for (index, tool) in AnnotationTool.primaryTools.enumerated() {
            let btn = HUDIconButton(
                image: ToolbarSymbolFactory.image(for: tool),
                tooltip: tool.label,
                preferTooltipAbove: false,
                target: self,
                action: #selector(primaryToolClicked(_:))
            )
            btn.tag = index
            configureIconButton(btn, size: 28)
            primaryToolButtons[tool] = btn
            stack.addArrangedSubview(btn)
        }

        moreButton = HUDIconButton(
            symbolName: "ellipsis",
            tooltip: L10n.toolMore,
            preferTooltipAbove: false,
            target: self,
            action: #selector(moreClicked)
        )
        configureIconButton(moreButton, size: 28)
        stack.addArrangedSubview(moreButton)

        stack.addArrangedSubview(makeDivider())

        colorButton = ColorDotButton(
            color: .red,
            tooltip: L10n.toolColor,
            target: self,
            action: #selector(colorButtonClicked)
        )
        colorButton.onShowDelayedTooltip = { [weak self] v, t, above in self?.onShowTooltip?(v, t, above) }
        colorButton.onHideDelayedTooltip = { [weak self] in self?.onHideTooltip?() }
        colorButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            colorButton.widthAnchor.constraint(equalToConstant: 28),
            colorButton.heightAnchor.constraint(equalToConstant: 26)
        ])
        stack.addArrangedSubview(colorButton)

        strokeButton = StrokeSizeButton(
            diameter: 7,
            tooltip: L10n.toolStroke(3.5),
            target: self,
            action: #selector(strokeButtonClicked)
        )
        strokeButton.onShowDelayedTooltip = { [weak self] v, t, above in self?.onShowTooltip?(v, t, above) }
        strokeButton.onHideDelayedTooltip = { [weak self] in self?.onHideTooltip?() }
        strokeButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            strokeButton.widthAnchor.constraint(equalToConstant: 28),
            strokeButton.heightAnchor.constraint(equalToConstant: 24)
        ])
        stack.addArrangedSubview(strokeButton)

        stack.addArrangedSubview(makeDivider())

        undoButton = HUDIconButton(
            symbolName: "arrow.uturn.backward",
            tooltip: L10n.toolUndo,
            preferTooltipAbove: false,
            target: self,
            action: #selector(undoClicked)
        )
        configureIconButton(undoButton, size: 28)
        stack.addArrangedSubview(undoButton)
    }

    private func configureIconButton(_ btn: HUDIconButton, size: CGFloat) {
        btn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            btn.widthAnchor.constraint(equalToConstant: size),
            btn.heightAnchor.constraint(equalToConstant: size)
        ])
        btn.onHoverStarted = { [weak self] active in
            guard let self else { return }
            for other in self.allIconButtons where other !== active {
                other.clearHoverState()
            }
            self.colorButton.clearHoverState()
            self.strokeButton.clearHoverState()
        }
        btn.onShowDelayedTooltip = { [weak self] v, t, above in self?.onShowTooltip?(v, t, above) }
        btn.onHideDelayedTooltip = { [weak self] in self?.onHideTooltip?() }
        allIconButtons.append(btn)
    }

    private func makeDivider() -> NSView {
        let div = NSView()
        div.wantsLayer = true
        div.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.16).cgColor
        div.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            div.widthAnchor.constraint(equalToConstant: 22),
            div.heightAnchor.constraint(equalToConstant: 1)
        ])
        return div
    }

    func updateState(
        activeTool: AnnotationTool,
        activeColor: AnnotationColor,
        strokeWidth: CGFloat,
        canUndo: Bool,
        isMoreOpen: Bool
    ) {
        for (tool, btn) in primaryToolButtons {
            btn.isSelectedTool = (tool == activeTool)
            btn.delayedTooltipText = tool.label
        }

        // If a secondary tool (line, ellipse, highlighter, blur) is active, surface its icon on the More button
        let isSecondaryDrawingActive = AnnotationTool.secondaryTools.contains(activeTool) && activeTool != .select
        if isSecondaryDrawingActive {
            moreButton.image = ToolbarSymbolFactory.image(for: activeTool)
            moreButton.isSelectedTool = true
            moreButton.delayedTooltipText = activeTool.label
        } else {
            let cfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
            moreButton.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: L10n.toolMore)?
                .withSymbolConfiguration(cfg)
            moreButton.isSelectedTool = isMoreOpen
            moreButton.delayedTooltipText = L10n.toolMore
        }

        colorButton.dotColor = activeColor
        colorButton.delayedTooltipText = L10n.toolColor
        strokeButton.dotDiameter = max(4.0, min(16.0, strokeWidth * 1.15 + 2.5))
        strokeButton.delayedTooltipText = L10n.toolStroke(strokeWidth)
        undoButton.isEnabled = canUndo
        undoButton.delayedTooltipText = L10n.toolUndo
    }

    var preferredSize: NSSize {
        layoutSubtreeIfNeeded()
        // 6 buttons * 28 + color 26 + stroke 24 + undo 28 + 2 dividers * 1 + 10 gaps * 4 + 12 padding = 300 pt
        return NSSize(width: Self.width, height: max(298, ceil(fittingSize.height)))
    }

    @objc private func primaryToolClicked(_ sender: NSButton) {
        let tools = AnnotationTool.primaryTools
        guard sender.tag >= 0, sender.tag < tools.count else { return }
        delegate?.annotationToolbar(self, didSelectTool: tools[sender.tag])
    }

    @objc private func moreClicked() {
        delegate?.annotationToolbarDidToggleMoreTools(self)
    }

    @objc private func colorButtonClicked() {
        delegate?.annotationToolbarDidTogglePalette(self)
    }

    @objc private func strokeButtonClicked() {
        delegate?.annotationToolbarDidCycleStrokeWidth(self)
    }

    @objc private func undoClicked() {
        delegate?.annotationToolbarDidUndo(self)
    }
}

// MARK: - Secondary More Tools Bar (Horizontal Popout)

protocol MoreToolsBarDelegate: AnyObject {
    func moreToolsBar(_ bar: MoreToolsBar, didSelectTool tool: AnnotationTool)
    func moreToolsBarDidRedo(_ bar: MoreToolsBar)
    func moreToolsBarDidClear(_ bar: MoreToolsBar)
}

final class MoreToolsBar: FloatingHUDContainer {
    weak var delegate: MoreToolsBarDelegate?

    var onShowTooltip: ((NSView, String, Bool) -> Void)?
    var onHideTooltip: (() -> Void)?

    private var toolButtons: [AnnotationTool: HUDIconButton] = [:]
    private var redoButton: HUDIconButton!
    private var clearButton: HUDIconButton!
    private var allButtons: [HUDIconButton] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func resetAllHovers() {
        for b in allButtons { b.clearHoverState() }
    }

    private func setupUI() {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6)
        ])

        for (idx, tool) in AnnotationTool.secondaryTools.enumerated() {
            let btn = HUDIconButton(
                image: ToolbarSymbolFactory.image(for: tool),
                tooltip: tool.label,
                preferTooltipAbove: true,
                target: self,
                action: #selector(toolClicked(_:))
            )
            btn.tag = idx
            configureButton(btn)
            toolButtons[tool] = btn
            stack.addArrangedSubview(btn)
        }

        let div = NSView()
        div.wantsLayer = true
        div.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.16).cgColor
        div.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            div.widthAnchor.constraint(equalToConstant: 1),
            div.heightAnchor.constraint(equalToConstant: 18)
        ])
        stack.addArrangedSubview(div)

        redoButton = HUDIconButton(
            symbolName: "arrow.uturn.forward",
            tooltip: L10n.toolRedo,
            preferTooltipAbove: true,
            target: self,
            action: #selector(redoClicked)
        )
        configureButton(redoButton)
        stack.addArrangedSubview(redoButton)

        clearButton = HUDIconButton(
            symbolName: "trash",
            tooltip: L10n.toolClear,
            preferTooltipAbove: true,
            target: self,
            action: #selector(clearClicked)
        )
        configureButton(clearButton)
        stack.addArrangedSubview(clearButton)
    }

    private func configureButton(_ btn: HUDIconButton) {
        btn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            btn.widthAnchor.constraint(equalToConstant: 28),
            btn.heightAnchor.constraint(equalToConstant: 28)
        ])
        btn.onHoverStarted = { [weak self] active in
            guard let self else { return }
            for other in self.allButtons where other !== active {
                other.clearHoverState()
            }
        }
        btn.onShowDelayedTooltip = { [weak self] v, t, above in self?.onShowTooltip?(v, t, above) }
        btn.onHideDelayedTooltip = { [weak self] in self?.onHideTooltip?() }
        allButtons.append(btn)
    }

    func updateState(activeTool: AnnotationTool, canRedo: Bool, canClear: Bool) {
        for (tool, btn) in toolButtons {
            btn.isSelectedTool = (tool == activeTool)
            btn.delayedTooltipText = tool.label
        }
        redoButton.isEnabled = canRedo
        redoButton.delayedTooltipText = L10n.toolRedo
        clearButton.isEnabled = canClear
        clearButton.delayedTooltipText = L10n.toolClear
    }

    var preferredSize: NSSize {
        layoutSubtreeIfNeeded()
        return NSSize(width: max(240, ceil(fittingSize.width)), height: 38)
    }

    @objc private func toolClicked(_ sender: NSButton) {
        let tools = AnnotationTool.secondaryTools
        guard sender.tag >= 0, sender.tag < tools.count else { return }
        delegate?.moreToolsBar(self, didSelectTool: tools[sender.tag])
    }

    @objc private func redoClicked() {
        delegate?.moreToolsBarDidRedo(self)
    }

    @objc private func clearClicked() {
        delegate?.moreToolsBarDidClear(self)
    }
}

// MARK: - Color Palette Bar

final class ColorPaletteBar: FloatingHUDContainer {
    var onSelectColor: ((AnnotationColor) -> Void)?
    private var dotButtons: [(AnnotationColor, ColorDotButton)] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func resetAllHovers() {
        for (_, b) in dotButtons { b.clearHoverState() }
    }

    private func setupUI() {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8)
        ])

        for (idx, color) in AnnotationColor.palette.enumerated() {
            let dot = ColorDotButton(
                color: color,
                tooltip: "",
                target: self,
                action: #selector(dotClicked(_:))
            )
            dot.tag = idx
            dot.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                dot.widthAnchor.constraint(equalToConstant: 24),
                dot.heightAnchor.constraint(equalToConstant: 24)
            ])
            dotButtons.append((color, dot))
            stack.addArrangedSubview(dot)
        }
    }

    func updateSelectedColor(_ color: AnnotationColor) {
        for (c, btn) in dotButtons {
            btn.isSelectedDot = (c == color)
        }
    }

    var preferredSize: NSSize {
        NSSize(width: CGFloat(AnnotationColor.palette.count) * 28 + 16, height: 34)
    }

    @objc private func dotClicked(_ sender: NSButton) {
        let palette = AnnotationColor.palette
        guard sender.tag >= 0, sender.tag < palette.count else { return }
        onSelectColor?(palette[sender.tag])
    }
}

// MARK: - Action Toolbar (Icon-Only, Universal Icons, 1.15s Delayed Hover Labels)

public enum OverlayMode {
    case screenshot
    case scrollSelection
    case videoSelection
}

protocol ActionToolbarDelegate: AnyObject {
    func actionToolbarDidRequestCopy(_ toolbar: ActionToolbarView)
    func actionToolbarDidRequestSaveDesktop(_ toolbar: ActionToolbarView)
    func actionToolbarDidRequestSaveAs(_ toolbar: ActionToolbarView)
    func actionToolbarDidRequestScrollCapture(_ toolbar: ActionToolbarView)
    func actionToolbarDidRequestRecordVideo(_ toolbar: ActionToolbarView)
    func actionToolbarDidRequestCancel(_ toolbar: ActionToolbarView)
}

final class ActionToolbarView: FloatingHUDContainer {
    weak var delegate: ActionToolbarDelegate?

    var onShowTooltip: ((NSView, String, Bool) -> Void)?
    var onHideTooltip: (() -> Void)?

    private let mode: OverlayMode
    private var allButtons: [HUDIconButton] = []
    private var systemAudioBtn: HUDIconButton?
    private var micAudioBtn: HUDIconButton?
    private var cursorBtn: HUDIconButton?
    private var hideNotifBtn: HUDIconButton?

    init(mode: OverlayMode) {
        self.mode = mode
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func resetAllHovers() {
        for btn in allButtons { btn.clearHoverState() }
    }

    private func setupUI() {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6)
        ])

        switch mode {
        case .screenshot:
            let copyBtn = makeActionButton(
                symbol: "doc.on.doc",
                tooltip: L10n.actionCopy,
                accent: .primaryBlue,
                action: #selector(copyClicked)
            )
            let saveBtn = makeActionButton(
                symbol: "square.and.arrow.down",
                tooltip: L10n.actionSave,
                accent: .none,
                action: #selector(saveClicked)
            )
            let saveAsBtn = makeActionButton(
                symbol: "folder.badge.plus",
                tooltip: L10n.actionSaveAs,
                accent: .none,
                action: #selector(saveAsClicked)
            )
            let scrollBtn = makeActionButton(
                symbol: "arrow.up.and.down.text.horizontal",
                tooltip: L10n.actionScrollCapture,
                accent: .none,
                action: #selector(scrollCaptureClicked)
            )
            let recordBtn = makeActionButton(
                symbol: "record.circle",
                tooltip: L10n.actionRecordSelected,
                accent: .subtleRedTint,
                action: #selector(recordClicked)
            )
            let cancelBtn = makeActionButton(
                symbol: "xmark",
                tooltip: L10n.actionCancel,
                accent: .none,
                action: #selector(cancelClicked)
            )

            stack.addArrangedSubview(copyBtn)
            stack.addArrangedSubview(saveBtn)
            stack.addArrangedSubview(saveAsBtn)
            stack.addArrangedSubview(scrollBtn)
            stack.addArrangedSubview(recordBtn)
            stack.addArrangedSubview(makeVerticalDivider())
            stack.addArrangedSubview(cancelBtn)

        case .scrollSelection:
            let startScrollBtn = makeActionButton(
                symbol: "arrow.down.to.line.circle.fill",
                tooltip: L10n.actionStartScrollCapture,
                accent: .primaryBlue,
                action: #selector(scrollCaptureClicked)
            )
            let cancelBtn = makeActionButton(
                symbol: "xmark",
                tooltip: L10n.actionCancel,
                accent: .none,
                action: #selector(cancelClicked)
            )

            stack.addArrangedSubview(startScrollBtn)
            stack.addArrangedSubview(makeVerticalDivider())
            stack.addArrangedSubview(cancelBtn)

        case .videoSelection:
            let sysBtn = makeActionButton(
                symbol: "speaker.wave.2.fill",
                tooltip: L10n.videoSystemAudioTooltip(AppSettings.shared.recordSystemAudio),
                accent: .none,
                action: #selector(toggleSystemAudioClicked)
            )
            let micBtn = makeActionButton(
                symbol: "mic.fill",
                tooltip: L10n.videoMicTooltip(
                    AppSettings.shared.recordMicrophone,
                    deviceName: AudioDeviceCatalog.activeMicrophoneDisplayName(for: AppSettings.shared.selectedMicrophoneID)
                ),
                accent: .none,
                action: #selector(toggleMicAudioClicked)
            )
            self.systemAudioBtn = sysBtn
            self.micAudioBtn = micBtn

            let curBtn = makeActionButton(
                symbol: "cursorarrow",
                tooltip: L10n.videoCursorTooltip(AppSettings.shared.recordCursor),
                accent: .none,
                action: #selector(toggleCursorClicked)
            )
            self.cursorBtn = curBtn

            let notifBtn = makeActionButton(
                symbol: "bell.slash.fill",
                tooltip: L10n.videoHideNotificationsTooltip(AppSettings.shared.hideSystemNotificationsInVideo),
                accent: .none,
                action: #selector(toggleHideNotificationsClicked)
            )
            self.hideNotifBtn = notifBtn

            let startRecBtn = makeActionButton(
                symbol: "record.circle.fill",
                tooltip: L10n.actionStartRecording,
                accent: .recordRed,
                action: #selector(recordClicked)
            )
            let cancelBtn = makeActionButton(
                symbol: "xmark",
                tooltip: L10n.actionCancel,
                accent: .none,
                action: #selector(cancelClicked)
            )

            stack.addArrangedSubview(sysBtn)
            stack.addArrangedSubview(micBtn)
            stack.addArrangedSubview(curBtn)
            stack.addArrangedSubview(notifBtn)
            stack.addArrangedSubview(makeVerticalDivider())
            stack.addArrangedSubview(startRecBtn)
            stack.addArrangedSubview(makeVerticalDivider())
            stack.addArrangedSubview(cancelBtn)
            syncAudioToggleButtons()
        }
    }

    func syncAudioToggleButtons() {
        let settings = AppSettings.shared
        let cfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
        if let sysBtn = systemAudioBtn {
            let on = settings.recordSystemAudio
            sysBtn.image = NSImage(systemSymbolName: on ? "speaker.wave.2.fill" : "speaker.slash", accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg)
            sysBtn.isSelectedTool = on
            sysBtn.delayedTooltipText = L10n.videoSystemAudioTooltip(on)
        }
        if let micBtn = micAudioBtn {
            let on = settings.recordMicrophone
            let devName = AudioDeviceCatalog.activeMicrophoneDisplayName(for: settings.selectedMicrophoneID)
            micBtn.image = NSImage(systemSymbolName: on ? "mic.fill" : "mic.slash", accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg)
            micBtn.isSelectedTool = on
            micBtn.delayedTooltipText = L10n.videoMicTooltip(on, deviceName: devName)
        }
        if let curBtn = cursorBtn {
            let on = settings.recordCursor
            curBtn.image = on
                ? NSImage(systemSymbolName: "cursorarrow", accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
                : ToolbarSymbolFactory.makeCursorHiddenIcon()
            curBtn.isSelectedTool = on
            curBtn.delayedTooltipText = L10n.videoCursorTooltip(on)
        }
        if let notifBtn = hideNotifBtn {
            let hidden = settings.hideSystemNotificationsInVideo
            notifBtn.image = NSImage(systemSymbolName: hidden ? "bell.slash.fill" : "bell", accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg)
            notifBtn.isSelectedTool = hidden
            notifBtn.delayedTooltipText = L10n.videoHideNotificationsTooltip(hidden)
        }
    }

    @objc private func toggleSystemAudioClicked() {
        AppSettings.shared.recordSystemAudio.toggle()
        syncAudioToggleButtons()
    }

    @objc private func toggleMicAudioClicked() {
        AppSettings.shared.recordMicrophone.toggle()
        syncAudioToggleButtons()
    }

    @objc private func toggleCursorClicked() {
        AppSettings.shared.recordCursor.toggle()
        syncAudioToggleButtons()
    }

    @objc private func toggleHideNotificationsClicked() {
        AppSettings.shared.hideSystemNotificationsInVideo.toggle()
        syncAudioToggleButtons()
    }

    private func makeActionButton(
        symbol: String,
        tooltip: String,
        accent: HUDIconButton.AccentStyle,
        action: Selector
    ) -> HUDIconButton {
        let btn = HUDIconButton(
            symbolName: symbol,
            pointSize: 14,
            weight: .semibold,
            tooltip: tooltip,
            preferTooltipAbove: true,
            target: self,
            action: action
        )
        btn.accentStyle = accent
        btn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            btn.widthAnchor.constraint(equalToConstant: 30),
            btn.heightAnchor.constraint(equalToConstant: 28)
        ])
        btn.onHoverStarted = { [weak self] active in
            guard let self else { return }
            for other in self.allButtons where other !== active {
                other.clearHoverState()
            }
        }
        btn.onShowDelayedTooltip = { [weak self] v, t, above in self?.onShowTooltip?(v, t, above) }
        btn.onHideDelayedTooltip = { [weak self] in self?.onHideTooltip?() }
        allButtons.append(btn)
        return btn
    }

    private func makeVerticalDivider() -> NSView {
        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.16).cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            divider.widthAnchor.constraint(equalToConstant: 1),
            divider.heightAnchor.constraint(equalToConstant: 18)
        ])
        return divider
    }

    var preferredSize: NSSize {
        layoutSubtreeIfNeeded()
        switch mode {
        case .screenshot:
            return NSSize(width: max(222, ceil(fittingSize.width)), height: 38)
        case .scrollSelection:
            return NSSize(width: max(84, ceil(fittingSize.width)), height: 38)
        case .videoSelection:
            return NSSize(width: max(232, ceil(fittingSize.width)), height: 38)
        }
    }

    @objc private func copyClicked() {
        delegate?.actionToolbarDidRequestCopy(self)
    }

    @objc private func saveClicked() {
        delegate?.actionToolbarDidRequestSaveDesktop(self)
    }

    @objc private func saveAsClicked() {
        delegate?.actionToolbarDidRequestSaveAs(self)
    }

    @objc private func scrollCaptureClicked() {
        delegate?.actionToolbarDidRequestScrollCapture(self)
    }

    @objc private func recordClicked() {
        delegate?.actionToolbarDidRequestRecordVideo(self)
    }

    @objc private func cancelClicked() {
        delegate?.actionToolbarDidRequestCancel(self)
    }
}
