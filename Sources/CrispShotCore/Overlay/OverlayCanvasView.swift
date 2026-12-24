import AppKit
import CoreGraphics
import Foundation

@MainActor
protocol OverlayCanvasViewDelegate: AnyObject {
    func overlayCanvasDidActivateSelection(_ canvas: OverlayCanvasView)
    func overlayCanvas(_ canvas: OverlayCanvasView, didRequestCopy selection: CGRect, annotations: [AnnotationItem])
    func overlayCanvas(_ canvas: OverlayCanvasView, didRequestSaveDesktop selection: CGRect, annotations: [AnnotationItem])
    func overlayCanvas(_ canvas: OverlayCanvasView, didRequestSaveAs selection: CGRect, annotations: [AnnotationItem])
    func overlayCanvas(_ canvas: OverlayCanvasView, didRequestStartScrollCapture selection: CGRect)
    func overlayCanvas(_ canvas: OverlayCanvasView, didRequestStartVideoRecording selection: CGRect)
    func overlayCanvasDidCancel(_ canvas: OverlayCanvasView)
}

/// Interactive Lightshot-style canvas rendering the 1:1 frozen screen, pixel-exact selection,
/// scroll/2-finger thickness adjustment, movable/editable text annotations, macOS Preview redaction,
/// two-stage Escape behavior, and icon-only floating toolbars with 1.15s delayed hover tooltips.
public final class OverlayCanvasView: NSView {
    weak var delegate: OverlayCanvasViewDelegate?

    public let capturedDisplay: CapturedDisplay
    public let mode: OverlayMode

    // Selection state (in flipped top-left view point coordinates)
    private var selectionRect: CGRect?
    private var interactionMode: InteractionMode = .idle
    private var dragOrigin: CGPoint = .zero
    private var initialSelectionRect: CGRect = .zero

    // Annotation state
    private let history = AnnotationHistory()
    private let renderer = AnnotationRenderer()
    private var activeTool: AnnotationTool = .select
    private var activeColor: AnnotationColor = .red
    private var strokeWidth: CGFloat = 3.5
    private let strokePresets: [CGFloat] = [2.0, 3.5, 6.0, 10.0, 15.0]
    private var inProgressAnnotation: AnnotationItem?
    private var pixelateCache: [UUID: (CGRect, CGImage)] = [:]

    // Movable & re-editable text box state
    private var selectedTextID: UUID?
    private var hoveredTextID: UUID?
    private var editingExistingTextOriginal: AnnotationItem?

    // Inline text editor
    private var activeTextField: NSTextField?
    private var activeTextOrigin: CGPoint = .zero

    // Live scroll thickness HUD badge
    private var sizePreviewVisible = false
    private var sizePreviewHideWorkItem: DispatchWorkItem?

    // Cursor & modifiers
    private var mouseLocation: CGPoint?
    private var isShiftHeld: Bool = false
    private var isSpaceHeld: Bool = false
    private var trackingAreaRef: NSTrackingArea?

    // Floating toolbars & popouts
    private let annotationToolbar = AnnotationToolbarView(frame: .zero)
    private let actionToolbar: ActionToolbarView
    private let moreToolsBar = MoreToolsBar(frame: .zero)
    private let colorPaletteBar = ColorPaletteBar(frame: .zero)
    private let tooltipBubble = DelayedTooltipBubble(frame: .zero)
    private var isColorPaletteVisible = false
    private var isMoreToolsVisible = false

    private enum ResizeHandle: CaseIterable {
        case topLeft, top, topRight
        case left, right
        case bottomLeft, bottom, bottomRight
    }

    private enum InteractionMode {
        case idle
        case creatingSelection
        case movingSelection
        case resizingSelection(ResizeHandle)
        case drawingAnnotation
        case draggingText(id: UUID, initialPosition: CGPoint)
    }

    public init(capturedDisplay: CapturedDisplay, mode: OverlayMode = .screenshot) {
        self.capturedDisplay = capturedDisplay
        self.mode = mode
        self.actionToolbar = ActionToolbarView(mode: mode)
        super.init(frame: NSRect(origin: .zero, size: capturedDisplay.screenFrame.size))
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        setupToolbars()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    public func clearSelectionFromOtherMonitor() {
        commitActiveTextFieldIfNeeded()
        selectionRect = nil
        history.resetCompletely()
        pixelateCache.removeAll()
        inProgressAnnotation = nil
        selectedTextID = nil
        hoveredTextID = nil
        activeTool = .select
        isColorPaletteVisible = false
        isMoreToolsVisible = false
        tooltipBubble.hide()
        updateToolbarsVisibilityAndLayout()
        needsDisplay = true
    }

    public func selectEntireScreen() {
        commitActiveTextFieldIfNeeded()
        selectionRect = bounds
        delegate?.overlayCanvasDidActivateSelection(self)
        if mode == .scrollSelection {
            performStartScrollCapture()
            return
        }
        updateToolbarsVisibilityAndLayout()
        needsDisplay = true
    }

    private func setupToolbars() {
        let showTooltip: (NSView, String, Bool) -> Void = { [weak self] view, text, preferAbove in
            guard let self else { return }
            self.tooltipBubble.show(text: text, anchoredTo: view, in: self, preferAbove: preferAbove)
        }
        let hideTooltip: () -> Void = { [weak self] in
            self?.tooltipBubble.hide()
        }

        annotationToolbar.delegate = self
        annotationToolbar.onShowTooltip = showTooltip
        annotationToolbar.onHideTooltip = hideTooltip

        moreToolsBar.delegate = self
        moreToolsBar.onShowTooltip = showTooltip
        moreToolsBar.onHideTooltip = hideTooltip

        actionToolbar.delegate = self
        actionToolbar.onShowTooltip = showTooltip
        actionToolbar.onHideTooltip = hideTooltip

        colorPaletteBar.onSelectColor = { [weak self] color in
            guard let self else { return }
            self.activeColor = color
            self.isColorPaletteVisible = false
            self.activeTextField?.textColor = color.nsColor
            if let textID = self.selectedTextID {
                self.history.updateItem(id: textID, recordUndo: true) { item in
                    item.color = color
                }
                self.needsDisplay = true
            }
            self.syncToolbarState()
            self.updateToolbarsVisibilityAndLayout()
        }

        annotationToolbar.isHidden = true
        actionToolbar.isHidden = true
        moreToolsBar.isHidden = true
        colorPaletteBar.isHidden = true

        addSubview(annotationToolbar)
        addSubview(actionToolbar)
        addSubview(moreToolsBar)
        addSubview(colorPaletteBar)
        addSubview(tooltipBubble)
        syncToolbarState()
    }

    private func syncToolbarState() {
        annotationToolbar.updateState(
            activeTool: activeTool,
            activeColor: activeColor,
            strokeWidth: strokeWidth,
            canUndo: history.canUndo,
            isMoreOpen: isMoreToolsVisible
        )
        moreToolsBar.updateState(
            activeTool: activeTool,
            canRedo: history.canRedo,
            canClear: !history.items.isEmpty
        )
        colorPaletteBar.updateSelectedColor(activeColor)
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    // MARK: - Rendering

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 1. Draw 100% native 1:1 frozen display framebuffer with zero interpolation
        ctx.saveGState()
        ctx.interpolationQuality = .none
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1.0, y: -1.0)
        ctx.draw(capturedDisplay.cgImage, in: bounds)
        ctx.restoreGState()

        // 2. Draw committed + active annotations inside selection
        var allItems = history.items
        if let current = inProgressAnnotation {
            allItems.append(current)
        }
        if !allItems.isEmpty {
            let clip = selectionRect?.standardized
            withUnsafeMutablePointer(to: &pixelateCache) { cachePtr in
                renderer.draw(
                    items: allItems,
                    in: ctx,
                    sourceImage: capturedDisplay.cgImage,
                    displayPointSize: bounds.size,
                    clipRect: clip,
                    pixelateCache: cachePtr
                )
            }
        }

        // 2b. Highlight hovered or selected movable text box
        drawTextSelectionFrameIfNeeded(in: ctx)

        // 3. Dim outside selection
        if let sel = selectionRect?.standardized, sel.width >= 1, sel.height >= 1 {
            ctx.saveGState()
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.46).cgColor)
            let dimPath = CGMutablePath()
            dimPath.addRect(bounds)
            dimPath.addRect(sel)
            ctx.addPath(dimPath)
            ctx.fillPath(using: .evenOdd)
            ctx.restoreGState()

            drawSelectionChrome(rect: sel, in: ctx)
            drawDimensionBadge(for: sel, in: ctx)
        } else {
            ctx.saveGState()
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.24).cgColor)
            ctx.fill(bounds)
            ctx.restoreGState()

            drawInitialHintBanner(in: ctx)
        }

        // 4. Optional Magnifier Loupe (default OFF, controllable in Settings)
        if AppSettings.shared.showMagnifier, let loc = mouseLocation, shouldShowLoupe() {
            drawMagnifierLoupe(at: loc, in: ctx)
        }

        // 5. Live Scroll Thickness Preview Pill
        if sizePreviewVisible, let loc = mouseLocation {
            drawStrokeSizePreview(near: loc, in: ctx)
        }
    }

    private func drawTextSelectionFrameIfNeeded(in ctx: CGContext) {
        let targetID = selectedTextID ?? hoveredTextID
        guard let targetID,
              let item = history.items.first(where: { $0.id == targetID }),
              case .text(let pos, let text, let fontSize) = item.kind else {
            return
        }

        let box = AnnotationRenderer.boundingRect(forText: text, at: pos, fontSize: fontSize).insetBy(dx: -5, dy: -3)
        let isSelected = (targetID == selectedTextID)

        ctx.saveGState()
        let path = CGPath(roundedRect: box, cornerWidth: 4, cornerHeight: 4, transform: nil)
        ctx.setFillColor(NSColor.white.withAlphaComponent(isSelected ? 0.12 : 0.06).cgColor)
        ctx.addPath(path)
        ctx.fillPath()

        ctx.setStrokeColor(
            (isSelected
                ? NSColor(srgbRed: 0.14, green: 0.62, blue: 1.0, alpha: 0.95)
                : NSColor.white.withAlphaComponent(0.65)
            ).cgColor
        )
        ctx.setLineWidth(isSelected ? 1.5 : 1.0)
        if !isSelected {
            ctx.setLineDash(phase: 0, lengths: [4, 3])
        }
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawStrokeSizePreview(near cursor: CGPoint, in ctx: CGContext) {
        let isTextMode = (activeTool == .text || selectedTextID != nil || activeTextField != nil)
        let displaySize = isTextMode ? textFontSize(for: strokeWidth) : strokeWidth
        let textStr = isTextMode
            ? "\(Int(displaySize.rounded())) pt"
            : String(format: "%.1f pt", displaySize).replacingOccurrences(of: ".0", with: "")

        let dotDiameter: CGFloat = isTextMode ? 0 : max(3.0, min(28.0, strokeWidth * 1.4))
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let attrStr = NSAttributedString(string: textStr, attributes: attrs)
        let textSize = attrStr.size()

        let pillW = max(56, textSize.width + (isTextMode ? 20 : dotDiameter + 26))
        let pillH = max(28, dotDiameter + 12)

        var x = cursor.x + 18
        var y = cursor.y - pillH - 12
        if x + pillW > bounds.maxX - 10 { x = cursor.x - pillW - 18 }
        if y < 10 { y = cursor.y + 18 }

        let pillRect = CGRect(x: x, y: y, width: pillW, height: pillH)
        ctx.saveGState()
        let path = CGPath(roundedRect: pillRect, cornerWidth: pillH * 0.5, cornerHeight: pillH * 0.5, transform: nil)
        ctx.setFillColor(NSColor(white: 0.08, alpha: 0.88).cgColor)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.22).cgColor)
        ctx.setLineWidth(1.0)
        ctx.addPath(path)
        ctx.strokePath()

        var textX = pillRect.minX + 10
        if !isTextMode {
            let dotCenter = CGPoint(x: pillRect.minX + 10 + dotDiameter * 0.5, y: pillRect.midY)
            ctx.setFillColor(activeColor.cgColor)
            ctx.addArc(center: dotCenter, radius: dotDiameter * 0.5, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            ctx.fillPath()
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.5).cgColor)
            ctx.setLineWidth(0.8)
            ctx.addArc(center: dotCenter, radius: dotDiameter * 0.5, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            ctx.strokePath()
            textX = pillRect.minX + 10 + dotDiameter + 8
        }

        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        attrStr.draw(at: CGPoint(x: textX, y: pillRect.midY - textSize.height * 0.5))
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }

    private func shouldShowLoupe() -> Bool {
        if activeTextField != nil { return false }
        switch interactionMode {
        case .creatingSelection, .resizingSelection:
            return true
        case .idle:
            return selectionRect == nil
        case .movingSelection, .drawingAnnotation, .draggingText:
            return false
        }
    }

    private func drawSelectionChrome(rect: CGRect, in ctx: CGContext) {
        let outerRect = rect.insetBy(dx: -0.5, dy: -0.5)

        ctx.saveGState()
        if mode == .videoSelection {
            ctx.setStrokeColor(NSColor(srgbRed: 1.0, green: 0.28, blue: 0.24, alpha: 0.85).cgColor)
            ctx.setLineWidth(1.5)
            ctx.stroke(outerRect)
        } else if mode == .scrollSelection {
            ctx.setStrokeColor(NSColor(srgbRed: 0.14, green: 0.58, blue: 1.0, alpha: 0.90).cgColor)
            ctx.setLineWidth(1.5)
            ctx.stroke(outerRect)
        } else {
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.65).cgColor)
            ctx.setLineWidth(2.0)
            ctx.stroke(outerRect.insetBy(dx: -0.5, dy: -0.5))

            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.95).cgColor)
            ctx.setLineWidth(1.0)
            ctx.stroke(outerRect)
        }
        ctx.restoreGState()

        if case .drawingAnnotation = interactionMode { return }
        if rect.width < 16 || rect.height < 16 { return }

        ctx.saveGState()
        for handle in ResizeHandle.allCases {
            let center = point(for: handle, in: rect)
            let handleRect = CGRect(x: center.x - 4, y: center.y - 4, width: 8, height: 8)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: handleRect)
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.55).cgColor)
            ctx.setLineWidth(1.0)
            ctx.strokeEllipse(in: handleRect)
        }
        ctx.restoreGState()
    }

    private func drawDimensionBadge(for rect: CGRect, in ctx: CGContext) {
        let scaleX = CGFloat(capturedDisplay.pixelWidth) / max(1, bounds.width)
        let scaleY = CGFloat(capturedDisplay.pixelHeight) / max(1, bounds.height)
        let pxW = max(1, Int((rect.width * scaleX).rounded()))
        let pxH = max(1, Int((rect.height * scaleY).rounded()))

        let scaleText = capturedDisplay.backingScaleFactor > 1.0
            ? " • \(Int(capturedDisplay.backingScaleFactor.rounded()))x Retina"
            : ""
        let label = "\(pxW) × \(pxH) px\(scaleText)"

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let attrStr = NSAttributedString(string: label, attributes: attrs)
        let textSize = attrStr.size()
        let pillWidth = textSize.width + 16
        let pillHeight = textSize.height + 8

        var pillX = rect.minX
        var pillY = rect.minY - pillHeight - 8
        if pillY < 8 {
            pillY = rect.minY + 8
            pillX = rect.minX + 8
        }
        if pillX + pillWidth > bounds.maxX - 8 {
            pillX = bounds.maxX - pillWidth - 8
        }

        let pillRect = CGRect(x: pillX, y: pillY, width: pillWidth, height: pillHeight)
        drawGlassPill(in: pillRect, text: attrStr, ctx: ctx)
    }

    private func drawInitialHintBanner(in ctx: CGContext) {
        let text: String
        switch mode {
        case .screenshot: text = L10n.hintScreenshotDrag
        case .scrollSelection: text = L10n.hintScrollDrag
        case .videoSelection: text = L10n.hintVideoDrag
        }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.95)
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let textSize = attrStr.size()
        let pillW = textSize.width + 28
        let pillH = textSize.height + 16
        let pillRect = CGRect(
            x: bounds.midX - pillW * 0.5,
            y: bounds.maxY - pillH - 42,
            width: pillW,
            height: pillH
        )
        drawGlassPill(in: pillRect, text: attrStr, ctx: ctx)
    }

    private func drawGlassPill(in rect: CGRect, text: NSAttributedString, ctx: CGContext) {
        ctx.saveGState()
        let path = CGPath(roundedRect: rect, cornerWidth: 7, cornerHeight: 7, transform: nil)
        ctx.setFillColor(NSColor(white: 0.08, alpha: 0.84).cgColor)
        ctx.addPath(path)
        ctx.fillPath()

        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.18).cgColor)
        ctx.setLineWidth(1.0)
        ctx.addPath(path)
        ctx.strokePath()

        let textSize = text.size()
        let textPoint = CGPoint(
            x: rect.minX + (rect.width - textSize.width) * 0.5,
            y: rect.minY + (rect.height - textSize.height) * 0.5
        )
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        text.draw(at: textPoint)
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }

    private func drawMagnifierLoupe(at cursor: CGPoint, in ctx: CGContext) {
        let diameter: CGFloat = 112
        let offset: CGFloat = 24
        var loupeX = cursor.x + offset
        var loupeY = cursor.y + offset
        if loupeX + diameter + 12 > bounds.maxX { loupeX = cursor.x - diameter - offset }
        if loupeY + diameter + 34 > bounds.maxY { loupeY = cursor.y - diameter - offset - 22 }

        let loupeRect = CGRect(x: loupeX, y: loupeY, width: diameter, height: diameter)
        let scaleX = CGFloat(capturedDisplay.pixelWidth) / max(1, bounds.width)
        let scaleY = CGFloat(capturedDisplay.pixelHeight) / max(1, bounds.height)
        let centerPxX = Int((cursor.x * scaleX).rounded())
        let centerPxY = Int((cursor.y * scaleY).rounded())

        let sampleRadius = max(6, Int((7.0 * scaleX).rounded()))
        let sampleSize = sampleRadius * 2 + 1
        let sampleRect = CGRect(
            x: max(0, min(capturedDisplay.pixelWidth - sampleSize, centerPxX - sampleRadius)),
            y: max(0, min(capturedDisplay.pixelHeight - sampleSize, centerPxY - sampleRadius)),
            width: min(sampleSize, capturedDisplay.pixelWidth),
            height: min(sampleSize, capturedDisplay.pixelHeight)
        )

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 3), blur: 10, color: NSColor.black.withAlphaComponent(0.55).cgColor)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fillEllipse(in: loupeRect)
        ctx.setShadow(offset: .zero, blur: 0, color: nil)

        ctx.saveGState()
        ctx.addEllipse(in: loupeRect)
        ctx.clip()

        if let subImage = capturedDisplay.cgImage.cropping(to: sampleRect) {
            ctx.saveGState()
            ctx.interpolationQuality = .none
            ctx.translateBy(x: loupeRect.minX, y: loupeRect.maxY)
            ctx.scaleBy(x: 1.0, y: -1.0)
            ctx.draw(subImage, in: CGRect(origin: .zero, size: loupeRect.size))
            ctx.restoreGState()
        }

        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.75).cgColor)
        ctx.setLineWidth(1.0)
        ctx.move(to: CGPoint(x: loupeRect.midX, y: loupeRect.minY))
        ctx.addLine(to: CGPoint(x: loupeRect.midX, y: loupeRect.maxY))
        ctx.move(to: CGPoint(x: loupeRect.minX, y: loupeRect.midY))
        ctx.addLine(to: CGPoint(x: loupeRect.maxX, y: loupeRect.midY))
        ctx.strokePath()
        ctx.restoreGState()

        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor)
        ctx.setLineWidth(2.0)
        ctx.strokeEllipse(in: loupeRect)

        let coordText = NSAttributedString(
            string: "\(centerPxX), \(centerPxY) px",
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
        )
        let coordSize = coordText.size()
        let coordPill = CGRect(
            x: loupeRect.midX - (coordSize.width + 14) * 0.5,
            y: loupeRect.maxY + 6,
            width: coordSize.width + 14,
            height: coordSize.height + 6
        )
        drawGlassPill(in: coordPill, text: coordText, ctx: ctx)
        ctx.restoreGState()
    }

    // MARK: - Toolbar Smart Layout

    private func updateToolbarsVisibilityAndLayout() {
        let isDragging: Bool
        switch interactionMode {
        case .creatingSelection, .movingSelection, .resizingSelection, .drawingAnnotation, .draggingText:
            isDragging = true
        case .idle:
            isDragging = false
        }

        guard let sel = selectionRect?.standardized, sel.width >= 12, sel.height >= 12, !isDragging else {
            annotationToolbar.resetAllHovers()
            actionToolbar.resetAllHovers()
            moreToolsBar.resetAllHovers()
            colorPaletteBar.resetAllHovers()
            annotationToolbar.isHidden = true
            actionToolbar.isHidden = true
            moreToolsBar.isHidden = true
            colorPaletteBar.isHidden = true
            tooltipBubble.hide()
            return
        }

        let margin: CGFloat = 10
        let gap: CGFloat = 10

        // 1. Action toolbar (horizontal, prefers below bottom-right of selection)
        let actionSize = actionToolbar.preferredSize
        var actionX = sel.maxX - actionSize.width
        var actionY = sel.maxY + gap

        if actionY + actionSize.height > bounds.maxY - margin {
            let aboveY = sel.minY - actionSize.height - gap
            if aboveY >= margin {
                actionY = aboveY
            } else {
                actionY = sel.maxY - actionSize.height - 14
            }
        }
        actionX = max(margin, min(bounds.maxX - actionSize.width - margin, actionX))
        actionToolbar.frame = CGRect(origin: CGPoint(x: actionX, y: actionY), size: actionSize)
        actionToolbar.isHidden = false

        // Video selection mode does not show screenshot annotation toolbar
        guard mode == .screenshot else {
            annotationToolbar.isHidden = true
            moreToolsBar.isHidden = true
            colorPaletteBar.isHidden = true
            return
        }

        // 2. Compact Annotation toolbar (vertical, prefers right side of selection)
        let annoSize = annotationToolbar.preferredSize
        var annoX = sel.maxX + gap
        if annoX + annoSize.width > bounds.maxX - margin {
            let leftX = sel.minX - annoSize.width - gap
            if leftX >= margin {
                annoX = leftX
            } else {
                annoX = sel.maxX - annoSize.width - 14
            }
        }

        var annoY = sel.maxY - annoSize.height
        if annoY + annoSize.height > actionToolbar.frame.minY - 8 &&
           abs(annoX - actionToolbar.frame.maxX) < annoSize.width + 20 &&
           actionToolbar.frame.minY > sel.minY &&
           actionToolbar.frame.maxY <= sel.maxY {
            annoY = actionToolbar.frame.minY - annoSize.height - 10
        }
        annoY = max(margin, min(bounds.maxY - annoSize.height - margin, annoY))
        annotationToolbar.frame = CGRect(origin: CGPoint(x: annoX, y: annoY), size: annoSize)
        annotationToolbar.isHidden = false

        // 3. Popouts (mutually exclusive so they NEVER overlap)
        if isMoreToolsVisible {
            let moreSize = moreToolsBar.preferredSize
            var moreX = annotationToolbar.frame.minX - moreSize.width - 8
            if moreX < margin { moreX = annotationToolbar.frame.maxX + 8 }
            let moreY = max(margin, min(bounds.maxY - moreSize.height - margin, annotationToolbar.frame.midY - moreSize.height * 0.5))
            moreToolsBar.frame = CGRect(origin: CGPoint(x: moreX, y: moreY), size: moreSize)
            moreToolsBar.isHidden = false
            colorPaletteBar.isHidden = true
        } else if isColorPaletteVisible {
            let palSize = colorPaletteBar.preferredSize
            var palX = annotationToolbar.frame.minX - palSize.width - 8
            if palX < margin { palX = annotationToolbar.frame.maxX + 8 }
            let palY = max(margin, min(bounds.maxY - palSize.height - margin, annotationToolbar.frame.midY - palSize.height * 0.5))
            colorPaletteBar.frame = CGRect(origin: CGPoint(x: palX, y: palY), size: palSize)
            colorPaletteBar.isHidden = false
            moreToolsBar.isHidden = true
        } else {
            moreToolsBar.isHidden = true
            colorPaletteBar.isHidden = true
        }
    }

    // MARK: - Mouse Wheel & 2-Finger Trackpad Thickness Adjustment

    public override func scrollWheel(with event: NSEvent) {
        guard mode == .screenshot, selectionRect != nil else { return }

        let loc = convert(event.locationInWindow, from: nil)
        mouseLocation = loc

        let rawDelta: CGFloat
        if event.hasPreciseScrollingDeltas {
            // Smooth 2-finger trackpad scroll (up = grow, down = shrink regardless of Natural Scrolling)
            let directional = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY
            rawDelta = directional * 0.085
        } else {
            // Mouse scroll wheel ticks
            rawDelta = event.scrollingDeltaY * 0.55
        }

        guard abs(rawDelta) > 0.001 else { return }
        strokeWidth = max(1.0, min(24.0, strokeWidth + rawDelta))

        // Live-resize an in-progress drawing (e.g. while holding mouse down dragging an arrow/rect/pen/highlighter!)
        if var active = inProgressAnnotation {
            active.strokeWidth = strokeWidth
            if case .blur(let rect, _) = active.kind {
                active.kind = .blur(rect: rect, mosaicScale: max(10, strokeWidth * 2.5))
            }
            inProgressAnnotation = active
        }

        // Live resize active text field OR selected text box if applicable
        if let tf = activeTextField {
            let newFontSize = textFontSize(for: strokeWidth)
            tf.font = NSFont.systemFont(ofSize: newFontSize, weight: .semibold)
            resizeTextFieldToFit(tf)
        } else if let selID = selectedTextID {
            let newFontSize = textFontSize(for: strokeWidth)
            history.updateItem(id: selID, recordUndo: false) { item in
                if case .text(let pos, let str, _) = item.kind {
                    item.kind = .text(position: pos, text: str, fontSize: newFontSize)
                }
            }
        }

        syncToolbarState()
        showTransientSizePreview()
    }

    private func showTransientSizePreview() {
        sizePreviewVisible = true
        needsDisplay = true
        sizePreviewHideWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.sizePreviewVisible = false
            self?.needsDisplay = true
        }
        sizePreviewHideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85, execute: work)
    }

    // MARK: - Mouse Events

    public override func mouseMoved(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        mouseLocation = loc

        let prevHoveredText = hoveredTextID
        if mode == .screenshot && (activeTool == .select || activeTool == .text) && activeTextField == nil {
            hoveredTextID = hitTestTextAnnotation(at: loc)?.id
        } else {
            hoveredTextID = nil
        }

        updateCursor(at: loc)

        if selectionRect == nil || prevHoveredText != hoveredTextID {
            needsDisplay = true
        }
    }

    public override func mouseExited(with event: NSEvent) {
        mouseLocation = nil
        hoveredTextID = nil
        if selectionRect == nil {
            needsDisplay = true
        }
    }

    public override func mouseDown(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        mouseLocation = loc
        isShiftHeld = event.modifierFlags.contains(.shift)
        tooltipBubble.hide()

        window?.makeKey()

        // Close popouts if clicking outside them
        if isColorPaletteVisible && !colorPaletteBar.frame.contains(loc) {
            isColorPaletteVisible = false
            updateToolbarsVisibilityAndLayout()
        }
        if isMoreToolsVisible && !moreToolsBar.frame.contains(loc) {
            isMoreToolsVisible = false
            syncToolbarState()
            updateToolbarsVisibilityAndLayout()
        }

        // If user was typing text, commit it if clicking outside the text field
        if let tf = activeTextField {
            if !tf.frame.contains(loc) {
                commitActiveTextFieldIfNeeded()
            } else {
                return
            }
        }

        // Case 1: No selection yet -> drag new selection
        guard let sel = selectionRect?.standardized else {
            interactionMode = .creatingSelection
            dragOrigin = loc
            selectionRect = CGRect(origin: loc, size: .zero)
            delegate?.overlayCanvasDidActivateSelection(self)
            updateToolbarsVisibilityAndLayout()
            needsDisplay = true
            return
        }

        // Case 2: Hit a resize handle -> resize selection
        if let handle = hitTestHandle(at: loc, in: sel) {
            selectedTextID = nil
            interactionMode = .resizingSelection(handle)
            dragOrigin = loc
            initialSelectionRect = sel
            updateToolbarsVisibilityAndLayout()
            needsDisplay = true
            return
        }

        // Case 3: Inside selection
        if sel.contains(loc) {
            // Video or Scroll selection mode: only drag/move selection
            if mode == .videoSelection || mode == .scrollSelection {
                interactionMode = .movingSelection
                dragOrigin = loc
                initialSelectionRect = sel
                NSCursor.closedHand.set()
                updateToolbarsVisibilityAndLayout()
                return
            }

            // Movable & re-editable Text Box interaction (works in BOTH .select AND .text tool!)
            if (activeTool == .select || activeTool == .text) && !isSpaceHeld,
               let hitText = hitTestTextAnnotation(at: loc),
               case .text(let textPos, let str, let fontSize) = hitText.kind {
                if event.clickCount == 2 {
                    // Double-click re-opens inline editor right in place!
                    selectedTextID = nil
                    hoveredTextID = nil
                    editingExistingTextOriginal = hitText
                    history.removeItem(id: hitText.id, recordUndo: true)
                    activeColor = hitText.color
                    syncToolbarState()
                    beginInlineTextEntry(at: textPos, initialText: str, fontSize: fontSize)
                    needsDisplay = true
                    return
                } else {
                    // Single click selects & begins dragging the text box!
                    selectedTextID = hitText.id
                    history.recordSnapshot()
                    interactionMode = .draggingText(id: hitText.id, initialPosition: textPos)
                    dragOrigin = loc
                    NSCursor.closedHand.set()
                    updateToolbarsVisibilityAndLayout()
                    needsDisplay = true
                    return
                }
            }

            // Clicking empty space clears text box selection
            if selectedTextID != nil {
                selectedTextID = nil
                needsDisplay = true
            }

            if activeTool == .select || isSpaceHeld {
                interactionMode = .movingSelection
                dragOrigin = loc
                initialSelectionRect = sel
                NSCursor.closedHand.set()
                updateToolbarsVisibilityAndLayout()
                return
            }

            if activeTool == .text {
                editingExistingTextOriginal = nil
                beginInlineTextEntry(at: loc, initialText: "", fontSize: textFontSize(for: strokeWidth))
                return
            }

            // Start drawing annotation
            interactionMode = .drawingAnnotation
            dragOrigin = loc
            inProgressAnnotation = makeInitialAnnotation(tool: activeTool, at: loc)
            updateToolbarsVisibilityAndLayout()
            needsDisplay = true
            return
        }

        // Case 4: Clicked outside current selection -> start a fresh selection
        history.resetCompletely()
        pixelateCache.removeAll()
        inProgressAnnotation = nil
        selectedTextID = nil
        hoveredTextID = nil
        activeTool = .select
        syncToolbarState()
        interactionMode = .creatingSelection
        dragOrigin = loc
        selectionRect = CGRect(origin: loc, size: .zero)
        delegate?.overlayCanvasDidActivateSelection(self)
        updateToolbarsVisibilityAndLayout()
        needsDisplay = true
    }

    public override func mouseDragged(with event: NSEvent) {
        let loc = clampToBounds(convert(event.locationInWindow, from: nil))
        mouseLocation = loc
        isShiftHeld = event.modifierFlags.contains(.shift)

        switch interactionMode {
        case .idle:
            break

        case .creatingSelection:
            var rect = rectFrom(dragOrigin, to: loc)
            if isShiftHeld {
                rect = constrainToSquare(from: dragOrigin, to: loc)
            }
            selectionRect = rect.intersection(bounds)
            needsDisplay = true

        case .movingSelection:
            let dx = loc.x - dragOrigin.x
            let dy = loc.y - dragOrigin.y
            var moved = initialSelectionRect.offsetBy(dx: dx, dy: dy)
            moved.origin.x = max(0, min(bounds.width - moved.width, moved.origin.x))
            moved.origin.y = max(0, min(bounds.height - moved.height, moved.origin.y))
            selectionRect = moved
            needsDisplay = true

        case .resizingSelection(let handle):
            selectionRect = resizedRect(from: initialSelectionRect, handle: handle, to: loc)
            needsDisplay = true

        case .drawingAnnotation:
            updateInProgressAnnotation(to: loc)
            needsDisplay = true

        case .draggingText(let id, let initialPos):
            let dx = loc.x - dragOrigin.x
            let dy = loc.y - dragOrigin.y
            let newPos = CGPoint(x: initialPos.x + dx, y: initialPos.y + dy)
            history.updateItem(id: id, recordUndo: false) { item in
                if case .text(_, let text, let fontSize) = item.kind {
                    item.kind = .text(position: newPos, text: text, fontSize: fontSize)
                }
            }
            needsDisplay = true
        }
    }

    public override func mouseUp(with event: NSEvent) {
        switch interactionMode {
        case .creatingSelection:
            if let sel = selectionRect?.standardized, sel.width < 6 || sel.height < 6 {
                selectionRect = nil
            } else {
                selectionRect = selectionRect?.standardized
                // In Scrolling Capture mode, start auto-scrolling IMMEDIATELY on mouse release — zero extra "Start" click!
                if mode == .scrollSelection, let valid = selectionRect, valid.width >= 40, valid.height >= 40 {
                    interactionMode = .idle
                    performStartScrollCapture()
                    return
                }
            }
        case .resizingSelection:
            if let sel = selectionRect?.standardized, sel.width >= 6, sel.height >= 6 {
                selectionRect = sel
            } else {
                selectionRect = initialSelectionRect
            }
        case .drawingAnnotation:
            if let item = inProgressAnnotation {
                history.push(item)
                inProgressAnnotation = nil
                syncToolbarState()
            }
        case .draggingText:
            syncToolbarState()
        case .movingSelection, .idle:
            break
        }

        interactionMode = .idle
        updateToolbarsVisibilityAndLayout()
        if let loc = mouseLocation {
            updateCursor(at: loc)
        }
        needsDisplay = true
    }

    // MARK: - Keyboard Events

    public override func flagsChanged(with event: NSEvent) {
        isShiftHeld = event.modifierFlags.contains(.shift)
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if mode == .screenshot {
            if flags == .command && chars == "s" {
                performSaveDesktop()
                return true
            }
            if flags == [.command, .shift] && chars == "s" {
                performSaveAs()
                return true
            }
            if flags == .command && chars == "c" {
                if let tf = activeTextField, let editor = tf.currentEditor(), editor.selectedRange.length > 0 {
                    return false
                }
                if selectionRect != nil {
                    performCopy()
                    return true
                }
            }
            if activeTextField == nil {
                if flags == .command && chars == "z" {
                    if history.undo() {
                        selectedTextID = nil
                        syncToolbarState()
                        needsDisplay = true
                    }
                    return true
                }
                if flags == [.command, .shift] && chars == "z" {
                    if history.redo() {
                        selectedTextID = nil
                        syncToolbarState()
                        needsDisplay = true
                    }
                    return true
                }
            }
        }

        if activeTextField == nil && flags == .command && chars == "a" {
            selectEntireScreen()
            return true
        }

        return super.performKeyEquivalent(with: event)
    }

    public override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        // Two-Stage Escape behavior:
        // 1) If typing text -> exit text field
        // 2) Else if a drawing tool is active -> deselect tool back to hover/select mode (keeps screenshot open!)
        // 3) Else -> cancel & close overlay without saving!
        if event.keyCode == 53 { // Escape
            if activeTextField != nil {
                cancelActiveTextField()
                return
            }
            if activeTool != .select {
                activeTool = .select
                isMoreToolsVisible = false
                isColorPaletteVisible = false
                tooltipBubble.hide()
                syncToolbarState()
                updateToolbarsVisibilityAndLayout()
                if let loc = mouseLocation { updateCursor(at: loc) }
                needsDisplay = true
                return
            }
            delegate?.overlayCanvasDidCancel(self)
            return
        }

        // Delete / Backspace removes currently selected text box
        if (event.keyCode == 51 || event.keyCode == 117), let selID = selectedTextID {
            history.removeItem(id: selID, recordUndo: true)
            selectedTextID = nil
            hoveredTextID = nil
            syncToolbarState()
            needsDisplay = true
            return
        }

        // Return / Enter confirms primary action (Copy in screenshot mode, Start Scroll in scroll mode, Start Recording in video mode)
        if (event.keyCode == 36 || event.keyCode == 76) && flags.isEmpty {
            if selectionRect != nil {
                switch mode {
                case .screenshot: performCopy()
                case .scrollSelection: performStartScrollCapture()
                case .videoSelection: performStartRecording()
                }
            }
            return
        }

        // Space selects full screen when no selection exists, or temporarily enables move mode
        if event.keyCode == 49 && flags.isEmpty {
            if selectionRect == nil {
                selectEntireScreen()
            } else {
                isSpaceHeld = true
                NSCursor.openHand.set()
            }
            return
        }

        // Arrow keys nudge selection
        if let sel = selectionRect, flags.isSubset(of: [.shift]) {
            let step: CGFloat = flags.contains(.shift) ? 10.0 : 1.0
            var nudged = sel
            switch event.keyCode {
            case 123: nudged.origin.x = max(0, nudged.origin.x - step)
            case 124: nudged.origin.x = min(bounds.width - nudged.width, nudged.origin.x + step)
            case 125: nudged.origin.y = min(bounds.height - nudged.height, nudged.origin.y + step)
            case 126: nudged.origin.y = max(0, nudged.origin.y - step)
            default: break
            }
            if nudged != sel {
                selectionRect = nudged
                updateToolbarsVisibilityAndLayout()
                needsDisplay = true
                return
            }
        }

        // Single-key tool shortcuts in screenshot mode
        if mode == .screenshot && flags.isEmpty {
            if let tool = AnnotationTool.allCases.first(where: { $0.shortcutKey == chars }) {
                selectTool(tool)
                return
            }
            if chars == "[" {
                adjustStrokeWidth(delta: -1)
                return
            }
            if chars == "]" {
                adjustStrokeWidth(delta: 1)
                return
            }
        }
    }

    public override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
            isSpaceHeld = false
            if let loc = mouseLocation {
                updateCursor(at: loc)
            }
        }
    }

    // MARK: - Inline Text Editor & Hit-Testing

    private func hitTestTextAnnotation(at point: CGPoint) -> AnnotationItem? {
        for item in history.items.reversed() {
            if case .text(let pos, let text, let fontSize) = item.kind {
                let rect = AnnotationRenderer.boundingRect(forText: text, at: pos, fontSize: fontSize)
                    .insetBy(dx: -7, dy: -5)
                if rect.contains(point) {
                    return item
                }
            }
        }
        return nil
    }

    private func beginInlineTextEntry(at point: CGPoint, initialText: String, fontSize: CGFloat) {
        commitActiveTextFieldIfNeeded()

        let field = NSTextField(frame: CGRect(x: point.x, y: point.y - 3, width: 200, height: fontSize + 12))
        field.stringValue = initialText
        field.isBordered = false
        field.drawsBackground = true
        field.backgroundColor = NSColor.black.withAlphaComponent(0.38)
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        field.textColor = activeColor.nsColor
        field.placeholderAttributedString = NSAttributedString(
            string: L10n.textPlaceholder,
            attributes: [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .medium),
                .foregroundColor: NSColor.white.withAlphaComponent(0.45)
            ]
        )
        field.wantsLayer = true
        field.layer?.cornerRadius = 4
        field.layer?.borderWidth = 1
        field.layer?.borderColor = NSColor.white.withAlphaComponent(0.6).cgColor
        field.delegate = self

        addSubview(field)
        activeTextField = field
        activeTextOrigin = point
        resizeTextFieldToFit(field)
        window?.makeFirstResponder(field)
        if !initialText.isEmpty {
            field.currentEditor()?.selectAll(nil)
        }
    }

    private func resizeTextFieldToFit(_ field: NSTextField) {
        let font = field.font ?? NSFont.systemFont(ofSize: 16, weight: .semibold)
        let sample = field.stringValue.isEmpty ? L10n.textPlaceholder : field.stringValue
        let measured = (sample as NSString).size(withAttributes: [.font: font])
        let newWidth = max(130, min(bounds.maxX - field.frame.minX - 16, measured.width + 28))
        let newHeight = max(font.pointSize + 10, measured.height + 8)
        var frame = field.frame
        frame.size = NSSize(width: newWidth, height: newHeight)
        field.frame = frame
    }

    private func commitActiveTextFieldIfNeeded() {
        guard let field = activeTextField else { return }
        let text = field.stringValue
        let origin = activeTextOrigin
        let fontSize = field.font?.pointSize ?? textFontSize(for: strokeWidth)

        field.removeFromSuperview()
        activeTextField = nil
        editingExistingTextOriginal = nil
        window?.makeFirstResponder(self)

        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let item = AnnotationItem(
                kind: .text(position: origin, text: text, fontSize: fontSize),
                color: activeColor,
                strokeWidth: strokeWidth
            )
            history.push(item)
            selectedTextID = item.id
            syncToolbarState()
            needsDisplay = true
        }
    }

    private func cancelActiveTextField() {
        activeTextField?.removeFromSuperview()
        activeTextField = nil
        // If user cancelled editing an existing text box, restore it cleanly
        if let original = editingExistingTextOriginal {
            history.undo()
            selectedTextID = original.id
            editingExistingTextOriginal = nil
        }
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    private func textFontSize(for stroke: CGFloat) -> CGFloat {
        max(14.0, min(64.0, stroke * 2.6 + 10.0))
    }

    // MARK: - Actions

    private func selectTool(_ tool: AnnotationTool) {
        commitActiveTextFieldIfNeeded()
        if tool != .select && tool != .text {
            selectedTextID = nil
        }
        activeTool = tool
        isMoreToolsVisible = false
        syncToolbarState()
        updateToolbarsVisibilityAndLayout()
        if let loc = mouseLocation {
            updateCursor(at: loc)
        }
        needsDisplay = true
    }

    private func adjustStrokeWidth(delta: Int) {
        let currentIndex = strokePresets.enumerated().min(by: { abs($0.element - strokeWidth) < abs($1.element - strokeWidth) })?.offset ?? 1
        let nextIndex = max(0, min(strokePresets.count - 1, currentIndex + delta))
        strokeWidth = strokePresets[nextIndex]
        if var active = inProgressAnnotation {
            active.strokeWidth = strokeWidth
            inProgressAnnotation = active
        }
        syncToolbarState()
        showTransientSizePreview()
    }

    private func cycleStrokeWidth() {
        let currentIndex = strokePresets.enumerated().min(by: { abs($0.element - strokeWidth) < abs($1.element - strokeWidth) })?.offset ?? 0
        strokeWidth = strokePresets[(currentIndex + 1) % strokePresets.count]
        syncToolbarState()
        showTransientSizePreview()
    }

    private func performCopy() {
        commitActiveTextFieldIfNeeded()
        selectedTextID = nil
        guard let sel = selectionRect?.standardized, sel.width >= 2, sel.height >= 2 else { return }
        delegate?.overlayCanvas(self, didRequestCopy: sel, annotations: history.items)
    }

    private func performSaveDesktop() {
        commitActiveTextFieldIfNeeded()
        selectedTextID = nil
        guard let sel = selectionRect?.standardized, sel.width >= 2, sel.height >= 2 else { return }
        delegate?.overlayCanvas(self, didRequestSaveDesktop: sel, annotations: history.items)
    }

    private func performSaveAs() {
        commitActiveTextFieldIfNeeded()
        selectedTextID = nil
        guard let sel = selectionRect?.standardized, sel.width >= 2, sel.height >= 2 else { return }
        delegate?.overlayCanvas(self, didRequestSaveAs: sel, annotations: history.items)
    }

    private func performStartScrollCapture() {
        commitActiveTextFieldIfNeeded()
        guard let sel = selectionRect?.standardized, sel.width >= 40, sel.height >= 40 else { return }
        delegate?.overlayCanvas(self, didRequestStartScrollCapture: sel)
    }

    private func performStartRecording() {
        commitActiveTextFieldIfNeeded()
        guard let sel = selectionRect?.standardized, sel.width >= 16, sel.height >= 16 else { return }
        delegate?.overlayCanvas(self, didRequestStartVideoRecording: sel)
    }

    // MARK: - Annotation Construction

    private func makeInitialAnnotation(tool: AnnotationTool, at point: CGPoint) -> AnnotationItem? {
        switch tool {
        case .select, .text:
            return nil
        case .pen:
            return AnnotationItem(kind: .freehand(points: [point], isHighlighter: false), color: activeColor, strokeWidth: strokeWidth)
        case .highlighter:
            let hlColor = (activeColor == .black || activeColor == .white) ? .yellow : activeColor
            return AnnotationItem(kind: .freehand(points: [point], isHighlighter: true), color: hlColor, strokeWidth: strokeWidth)
        case .line:
            return AnnotationItem(kind: .line(start: point, end: point), color: activeColor, strokeWidth: strokeWidth)
        case .arrow:
            return AnnotationItem(kind: .arrow(start: point, end: point), color: activeColor, strokeWidth: strokeWidth)
        case .rectangle:
            return AnnotationItem(kind: .rectangle(rect: CGRect(origin: point, size: .zero)), color: activeColor, strokeWidth: strokeWidth)
        case .ellipse:
            return AnnotationItem(kind: .ellipse(rect: CGRect(origin: point, size: .zero)), color: activeColor, strokeWidth: strokeWidth)
        case .redact:
            return AnnotationItem(kind: .redact(rect: CGRect(origin: point, size: .zero)), color: .black, strokeWidth: strokeWidth)
        case .blur:
            return AnnotationItem(kind: .blur(rect: CGRect(origin: point, size: .zero), mosaicScale: max(10, strokeWidth * 2.5)), color: activeColor, strokeWidth: strokeWidth)
        }
    }

    private func updateInProgressAnnotation(to point: CGPoint) {
        guard var item = inProgressAnnotation else { return }

        switch item.kind {
        case .freehand(var pts, let isHighlighter):
            if let last = pts.last, hypot(point.x - last.x, point.y - last.y) >= 1.5 {
                pts.append(point)
                item.kind = .freehand(points: pts, isHighlighter: isHighlighter)
            }
        case .line(let start, _):
            let target = isShiftHeld ? snapAngle45(from: start, to: point) : point
            item.kind = .line(start: start, end: target)
        case .arrow(let start, _):
            let target = isShiftHeld ? snapAngle45(from: start, to: point) : point
            item.kind = .arrow(start: start, end: target)
        case .rectangle:
            let rect = isShiftHeld ? constrainToSquare(from: dragOrigin, to: point) : rectFrom(dragOrigin, to: point)
            item.kind = .rectangle(rect: rect)
        case .ellipse:
            let rect = isShiftHeld ? constrainToSquare(from: dragOrigin, to: point) : rectFrom(dragOrigin, to: point)
            item.kind = .ellipse(rect: rect)
        case .redact:
            let rect = rectFrom(dragOrigin, to: point)
            item.kind = .redact(rect: rect)
        case .blur(_, let mosaicScale):
            let rect = rectFrom(dragOrigin, to: point)
            item.kind = .blur(rect: rect, mosaicScale: mosaicScale)
        case .text:
            break
        }

        inProgressAnnotation = item
    }

    // MARK: - Geometry Helpers

    private func clampToBounds(_ p: CGPoint) -> CGPoint {
        CGPoint(x: max(0, min(bounds.width, p.x)), y: max(0, min(bounds.height, p.y)))
    }

    private func rectFrom(_ a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    private func constrainToSquare(from origin: CGPoint, to point: CGPoint) -> CGRect {
        let dx = point.x - origin.x
        let dy = point.y - origin.y
        let side = max(abs(dx), abs(dy))
        let endX = origin.x + (dx >= 0 ? side : -side)
        let endY = origin.y + (dy >= 0 ? side : -side)
        return rectFrom(origin, to: CGPoint(x: endX, y: endY))
    }

    private func snapAngle45(from start: CGPoint, to end: CGPoint) -> CGPoint {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let dist = hypot(dx, dy)
        let angle = atan2(dy, dx)
        let snapped = (angle / (.pi / 4.0)).rounded() * (.pi / 4.0)
        return CGPoint(x: start.x + cos(snapped) * dist, y: start.y + sin(snapped) * dist)
    }

    private func point(for handle: ResizeHandle, in rect: CGRect) -> CGPoint {
        switch handle {
        case .topLeft:     return CGPoint(x: rect.minX, y: rect.minY)
        case .top:         return CGPoint(x: rect.midX, y: rect.minY)
        case .topRight:    return CGPoint(x: rect.maxX, y: rect.minY)
        case .left:        return CGPoint(x: rect.minX, y: rect.midY)
        case .right:       return CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomLeft:  return CGPoint(x: rect.minX, y: rect.maxY)
        case .bottom:      return CGPoint(x: rect.midX, y: rect.maxY)
        case .bottomRight: return CGPoint(x: rect.maxX, y: rect.maxY)
        }
    }

    private func hitTestHandle(at point: CGPoint, in rect: CGRect) -> ResizeHandle? {
        let hitRadius: CGFloat = 9.0
        for handle in ResizeHandle.allCases {
            let hp = self.point(for: handle, in: rect)
            if hypot(point.x - hp.x, point.y - hp.y) <= hitRadius {
                return handle
            }
        }
        return nil
    }

    private func resizedRect(from rect: CGRect, handle: ResizeHandle, to loc: CGPoint) -> CGRect {
        var minX = rect.minX
        var minY = rect.minY
        var maxX = rect.maxX
        var maxY = rect.maxY

        switch handle {
        case .topLeft:     minX = loc.x; minY = loc.y
        case .top:         minY = loc.y
        case .topRight:    maxX = loc.x; minY = loc.y
        case .left:        minX = loc.x
        case .right:       maxX = loc.x
        case .bottomLeft:  minX = loc.x; maxY = loc.y
        case .bottom:      maxY = loc.y
        case .bottomRight: maxX = loc.x; maxY = loc.y
        }

        let r = CGRect(
            x: min(minX, maxX),
            y: min(minY, maxY),
            width: abs(maxX - minX),
            height: abs(maxY - minY)
        )
        return r.intersection(bounds)
    }

    private func updateCursor(at point: CGPoint) {
        if (!annotationToolbar.isHidden && annotationToolbar.frame.contains(point)) ||
           (!actionToolbar.isHidden && actionToolbar.frame.contains(point)) ||
           (!moreToolsBar.isHidden && moreToolsBar.frame.contains(point)) ||
           (!colorPaletteBar.isHidden && colorPaletteBar.frame.contains(point)) {
            NSCursor.arrow.set()
            return
        }

        guard let sel = selectionRect?.standardized else {
            NSCursor.crosshair.set()
            return
        }

        if let handle = hitTestHandle(at: point, in: sel) {
            switch handle {
            case .left, .right:
                NSCursor.resizeLeftRight.set()
            case .top, .bottom:
                NSCursor.resizeUpDown.set()
            default:
                NSCursor.crosshair.set()
            }
            return
        }

        if sel.contains(point) {
            if mode == .videoSelection || mode == .scrollSelection {
                NSCursor.openHand.set()
                return
            }
            if hoveredTextID != nil && !isSpaceHeld {
                NSCursor.openHand.set()
                return
            }
            if activeTool == .select || isSpaceHeld {
                NSCursor.openHand.set()
            } else if activeTool == .text {
                NSCursor.iBeam.set()
            } else {
                NSCursor.crosshair.set()
            }
        } else {
            NSCursor.crosshair.set()
        }
    }
}

// MARK: - NSTextFieldDelegate

extension OverlayCanvasView: NSTextFieldDelegate {
    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitActiveTextFieldIfNeeded()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelActiveTextField()
            return true
        }
        return false
    }

    public func controlTextDidChange(_ obj: Notification) {
        guard let field = activeTextField else { return }
        resizeTextFieldToFit(field)
    }
}

// MARK: - Toolbar Delegates

extension OverlayCanvasView: AnnotationToolbarDelegate {
    func annotationToolbar(_ toolbar: AnnotationToolbarView, didSelectTool tool: AnnotationTool) {
        // Clicking the already-active tool deselects it cleanly back to hover/select mode!
        if activeTool == tool {
            selectTool(.select)
        } else {
            selectTool(tool)
        }
    }

    func annotationToolbarDidToggleMoreTools(_ toolbar: AnnotationToolbarView) {
        isMoreToolsVisible.toggle()
        if isMoreToolsVisible { isColorPaletteVisible = false }
        syncToolbarState()
        updateToolbarsVisibilityAndLayout()
    }

    func annotationToolbarDidTogglePalette(_ toolbar: AnnotationToolbarView) {
        isColorPaletteVisible.toggle()
        if isColorPaletteVisible { isMoreToolsVisible = false }
        syncToolbarState()
        updateToolbarsVisibilityAndLayout()
    }

    func annotationToolbarDidCycleStrokeWidth(_ toolbar: AnnotationToolbarView) {
        cycleStrokeWidth()
    }

    func annotationToolbarDidUndo(_ toolbar: AnnotationToolbarView) {
        if history.undo() {
            selectedTextID = nil
            syncToolbarState()
            needsDisplay = true
        }
    }
}

extension OverlayCanvasView: MoreToolsBarDelegate {
    func moreToolsBar(_ bar: MoreToolsBar, didSelectTool tool: AnnotationTool) {
        selectTool(tool)
    }

    func moreToolsBarDidRedo(_ bar: MoreToolsBar) {
        if history.redo() {
            selectedTextID = nil
            syncToolbarState()
            needsDisplay = true
        }
    }

    func moreToolsBarDidClear(_ bar: MoreToolsBar) {
        history.clearAll(recordUndo: true)
        pixelateCache.removeAll()
        selectedTextID = nil
        hoveredTextID = nil
        isMoreToolsVisible = false
        syncToolbarState()
        updateToolbarsVisibilityAndLayout()
        needsDisplay = true
    }
}

extension OverlayCanvasView: ActionToolbarDelegate {
    func actionToolbarDidRequestCopy(_ toolbar: ActionToolbarView) {
        performCopy()
    }

    func actionToolbarDidRequestSaveDesktop(_ toolbar: ActionToolbarView) {
        performSaveDesktop()
    }

    func actionToolbarDidRequestSaveAs(_ toolbar: ActionToolbarView) {
        performSaveAs()
    }

    func actionToolbarDidRequestScrollCapture(_ toolbar: ActionToolbarView) {
        performStartScrollCapture()
    }

    func actionToolbarDidRequestRecordVideo(_ toolbar: ActionToolbarView) {
        performStartRecording()
    }

    func actionToolbarDidRequestCancel(_ toolbar: ActionToolbarView) {
        delegate?.overlayCanvasDidCancel(self)
    }
}
