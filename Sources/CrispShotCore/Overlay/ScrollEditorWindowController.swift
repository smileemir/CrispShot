import AppKit
import CoreGraphics
import Foundation
import UniformTypeIdentifiers

// MARK: - Scrollable 1:1 Retina Annotation Canvas

private final class ScrollEditorCanvasView: NSView {
    let sourceImage: CGImage
    let logicalImageSize: CGSize
    let backingScaleFactor: CGFloat

    let history = AnnotationHistory()
    private let renderer = AnnotationRenderer()

    var activeTool: AnnotationTool = .arrow {
        didSet {
            if activeTool != .select && activeTool != .text { selectedTextID = nil }
            updateCursor()
            needsDisplay = true
        }
    }
    var activeColor: AnnotationColor = .red
    var strokeWidth: CGFloat = 3.5
    var zoomScale: CGFloat = 1.0 {
        didSet {
            let newW = max(1, (logicalImageSize.width * zoomScale).rounded())
            let newH = max(1, (logicalImageSize.height * zoomScale).rounded())
            setFrameSize(NSSize(width: newW, height: newH))
            needsDisplay = true
        }
    }

    var onStateChanged: (() -> Void)?
    var onRequestCopy: (() -> Void)?
    var onRequestSave: (() -> Void)?
    var onRequestSaveAs: (() -> Void)?
    var onRequestClose: (() -> Void)?

    private var inProgressAnnotation: AnnotationItem?
    private var pixelateCache: [UUID: (CGRect, CGImage)] = [:]
    private var selectedTextID: UUID?
    private var hoveredTextID: UUID?
    private var editingExistingTextOriginal: AnnotationItem?
    private var activeTextField: NSTextField?
    private var activeTextOrigin: CGPoint = .zero

    private var dragOrigin: CGPoint = .zero
    private var draggingTextID: UUID?
    private var draggingTextInitialPos: CGPoint = .zero
    private var isShiftHeld = false
    private var mouseImagePoint: CGPoint?
    private var sizePreviewVisible = false
    private var sizePreviewWorkItem: DispatchWorkItem?
    private var trackingAreaRef: NSTrackingArea?

    private let strokePresets: [CGFloat] = [2.0, 3.5, 6.0, 10.0, 15.0]

    init(sourceImage: CGImage, backingScaleFactor: CGFloat) {
        self.sourceImage = sourceImage
        self.backingScaleFactor = max(1.0, backingScaleFactor)
        self.logicalImageSize = CGSize(
            width: CGFloat(sourceImage.width) / self.backingScaleFactor,
            height: CGFloat(sourceImage.height) / self.backingScaleFactor
        )
        super.init(frame: NSRect(origin: .zero, size: self.logicalImageSize))
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    // MARK: - Coordinate Conversion (View <-> 1:1 Logical Image Points)

    private func toImagePoint(_ viewPoint: CGPoint) -> CGPoint {
        CGPoint(
            x: max(0, min(logicalImageSize.width, viewPoint.x / max(0.01, zoomScale))),
            y: max(0, min(logicalImageSize.height, viewPoint.y / max(0.01, zoomScale)))
        )
    }

    private func toViewPoint(_ imagePoint: CGPoint) -> CGPoint {
        CGPoint(x: imagePoint.x * zoomScale, y: imagePoint.y * zoomScale)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 1. Draw the 100% lossless stitched image crisply
        ctx.saveGState()
        ctx.interpolationQuality = (abs(zoomScale - 1.0) < 0.001) ? .none : .high
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1.0, y: -1.0)
        ctx.draw(sourceImage, in: bounds)
        ctx.restoreGState()

        // 2. Render vector/redaction/blur annotations in 1:1 logical image coordinate space
        var allItems = history.items
        if let cur = inProgressAnnotation { allItems.append(cur) }

        if !allItems.isEmpty {
            ctx.saveGState()
            ctx.scaleBy(x: zoomScale, y: zoomScale)
            withUnsafeMutablePointer(to: &pixelateCache) { ptr in
                renderer.draw(
                    items: allItems,
                    in: ctx,
                    sourceImage: sourceImage,
                    displayPointSize: logicalImageSize,
                    clipRect: nil,
                    pixelateCache: ptr
                )
            }
            drawTextSelectionFrameIfNeeded(in: ctx)
            ctx.restoreGState()
        }

        // 3. Transient brush/text size preview pill
        if sizePreviewVisible, let imgPt = mouseImagePoint {
            drawSizePreview(near: toViewPoint(imgPt), in: ctx)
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
        ctx.setLineWidth((isSelected ? 1.5 : 1.0) / max(0.25, zoomScale))
        if !isSelected { ctx.setLineDash(phase: 0, lengths: [4, 3]) }
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawSizePreview(near cursor: CGPoint, in ctx: CGContext) {
        let isTextMode = (activeTool == .text || selectedTextID != nil || activeTextField != nil)
        let val = isTextMode ? textFontSize(for: strokeWidth) : strokeWidth
        let text = isTextMode
            ? "\(Int(val.rounded())) pt"
            : String(format: "%.1f pt", val).replacingOccurrences(of: ".0", with: "")
        let dotD: CGFloat = isTextMode ? 0 : max(3.5, min(26.0, strokeWidth * 1.4))

        let attrStr = NSAttributedString(
            string: text,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
        )
        let tSize = attrStr.size()
        let pillW = max(56, tSize.width + (isTextMode ? 20 : dotD + 26))
        let pillH = max(26, dotD + 10)

        var x = cursor.x + 16
        var y = cursor.y - pillH - 10
        if x + pillW > bounds.maxX - 8 { x = cursor.x - pillW - 16 }
        if y < 8 { y = cursor.y + 16 }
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
            let center = CGPoint(x: pillRect.minX + 10 + dotD * 0.5, y: pillRect.midY)
            ctx.setFillColor(activeColor.cgColor)
            ctx.addArc(center: center, radius: dotD * 0.5, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            ctx.fillPath()
            textX = pillRect.minX + 10 + dotD + 8
        }

        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        attrStr.draw(at: CGPoint(x: textX, y: pillRect.midY - tSize.height * 0.5))
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }

    // MARK: - Mouse & Scroll Events

    override func scrollWheel(with event: NSEvent) {
        // Hold ⌘ while scrolling OR scroll while actively drawing to resize brush/text live;
        // normal scrolling scrolls the tall full-page screenshot smoothly!
        let resizeActive = event.modifierFlags.contains(.command) || inProgressAnnotation != nil
        guard resizeActive else {
            super.scrollWheel(with: event)
            return
        }

        mouseImagePoint = toImagePoint(convert(event.locationInWindow, from: nil))
        let delta: CGFloat
        if event.hasPreciseScrollingDeltas {
            let dir = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY
            delta = dir * 0.085
        } else {
            delta = event.scrollingDeltaY * 0.55
        }
        guard abs(delta) > 0.001 else { return }

        applyStrokeWidth(max(1.0, min(24.0, strokeWidth + delta)))
    }

    func applyStrokeWidth(_ newWidth: CGFloat) {
        strokeWidth = newWidth
        if var active = inProgressAnnotation {
            active.strokeWidth = strokeWidth
            if case .blur(let rect, _) = active.kind {
                active.kind = .blur(rect: rect, mosaicScale: max(10, strokeWidth * 2.5))
            }
            inProgressAnnotation = active
        }
        if let tf = activeTextField {
            let fs = textFontSize(for: strokeWidth) * zoomScale
            tf.font = NSFont.systemFont(ofSize: fs, weight: .semibold)
            resizeTextFieldToFit(tf)
        } else if let selID = selectedTextID {
            let fs = textFontSize(for: strokeWidth)
            history.updateItem(id: selID, recordUndo: false) { item in
                if case .text(let pos, let str, _) = item.kind {
                    item.kind = .text(position: pos, text: str, fontSize: fs)
                }
            }
        }
        onStateChanged?()
        showTransientSizePreview()
    }

    func applyColor(_ color: AnnotationColor) {
        activeColor = color
        activeTextField?.textColor = color.nsColor
        if let selID = selectedTextID {
            history.updateItem(id: selID, recordUndo: true) { $0.color = color }
            needsDisplay = true
        }
        onStateChanged?()
    }

    func cycleStrokeWidth() {
        let idx = strokePresets.enumerated().min(by: { abs($0.element - strokeWidth) < abs($1.element - strokeWidth) })?.offset ?? 0
        applyStrokeWidth(strokePresets[(idx + 1) % strokePresets.count])
    }

    func commitActiveTextFieldIfNeeded() {
        guard let field = activeTextField else { return }
        let text = field.stringValue
        let origin = activeTextOrigin
        let fontSize = textFontSize(for: strokeWidth)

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
            onStateChanged?()
            needsDisplay = true
        }
    }

    private func cancelActiveTextField() {
        activeTextField?.removeFromSuperview()
        activeTextField = nil
        if let orig = editingExistingTextOriginal {
            history.undo()
            selectedTextID = orig.id
            editingExistingTextOriginal = nil
        }
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        let imgPt = toImagePoint(convert(event.locationInWindow, from: nil))
        mouseImagePoint = imgPt
        let prevHover = hoveredTextID
        if (activeTool == .select || activeTool == .text) && activeTextField == nil {
            hoveredTextID = hitTestText(at: imgPt)?.id
        } else {
            hoveredTextID = nil
        }
        updateCursor()
        if prevHover != hoveredTextID { needsDisplay = true }
    }

    override func mouseDown(with event: NSEvent) {
        let viewPt = convert(event.locationInWindow, from: nil)
        let imgPt = toImagePoint(viewPt)
        mouseImagePoint = imgPt
        isShiftHeld = event.modifierFlags.contains(.shift)
        window?.makeFirstResponder(self)

        if let tf = activeTextField {
            if !tf.frame.contains(viewPt) {
                commitActiveTextFieldIfNeeded()
            } else {
                return
            }
        }

        // Movable & Double-Click Re-Editable Text Box
        if (activeTool == .select || activeTool == .text),
           let hit = hitTestText(at: imgPt),
           case .text(let pos, let str, let fontSize) = hit.kind {
            if event.clickCount == 2 {
                selectedTextID = nil
                hoveredTextID = nil
                editingExistingTextOriginal = hit
                history.removeItem(id: hit.id, recordUndo: true)
                activeColor = hit.color
                onStateChanged?()
                beginInlineTextEntry(at: pos, initialText: str, fontSize: fontSize)
                needsDisplay = true
                return
            } else {
                selectedTextID = hit.id
                history.recordSnapshot()
                draggingTextID = hit.id
                draggingTextInitialPos = pos
                dragOrigin = imgPt
                NSCursor.closedHand.set()
                needsDisplay = true
                return
            }
        }

        if selectedTextID != nil {
            selectedTextID = nil
            needsDisplay = true
        }

        if activeTool == .select { return }
        if activeTool == .text {
            editingExistingTextOriginal = nil
            beginInlineTextEntry(at: imgPt, initialText: "", fontSize: textFontSize(for: strokeWidth))
            return
        }

        dragOrigin = imgPt
        inProgressAnnotation = makeInitialAnnotation(tool: activeTool, at: imgPt)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let imgPt = toImagePoint(convert(event.locationInWindow, from: nil))
        mouseImagePoint = imgPt
        isShiftHeld = event.modifierFlags.contains(.shift)

        // Auto-scroll enclosing NSScrollView smoothly if user drags near top/bottom edge while drawing!
        autoscroll(with: event)

        if let dragID = draggingTextID {
            let newPos = CGPoint(
                x: draggingTextInitialPos.x + (imgPt.x - dragOrigin.x),
                y: draggingTextInitialPos.y + (imgPt.y - dragOrigin.y)
            )
            history.updateItem(id: dragID, recordUndo: false) { item in
                if case .text(_, let text, let fs) = item.kind {
                    item.kind = .text(position: newPos, text: text, fontSize: fs)
                }
            }
            needsDisplay = true
            return
        }

        updateInProgressAnnotation(to: imgPt)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if draggingTextID != nil {
            draggingTextID = nil
            onStateChanged?()
            updateCursor()
            return
        }
        if let item = inProgressAnnotation {
            history.push(item)
            inProgressAnnotation = nil
            onStateChanged?()
            needsDisplay = true
        }
    }

    // MARK: - Keyboard

    override func flagsChanged(with event: NSEvent) {
        isShiftHeld = event.modifierFlags.contains(.shift)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if flags == .command && chars == "s" {
            commitActiveTextFieldIfNeeded()
            onRequestSave?()
            return true
        }
        if flags == [.command, .shift] && chars == "s" {
            commitActiveTextFieldIfNeeded()
            onRequestSaveAs?()
            return true
        }
        if flags == .command && chars == "c" {
            if let tf = activeTextField, let editor = tf.currentEditor(), editor.selectedRange.length > 0 {
                return false
            }
            commitActiveTextFieldIfNeeded()
            onRequestCopy?()
            return true
        }
        if activeTextField == nil {
            if flags == .command && chars == "z" {
                if history.undo() { selectedTextID = nil; onStateChanged?(); needsDisplay = true }
                return true
            }
            if flags == [.command, .shift] && chars == "z" {
                if history.redo() { selectedTextID = nil; onStateChanged?(); needsDisplay = true }
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if event.keyCode == 53 { // Two-stage Esc
            if activeTextField != nil { cancelActiveTextField(); return }
            if activeTool != .select {
                activeTool = .select
                onStateChanged?()
                return
            }
            onRequestClose?()
            return
        }

        if (event.keyCode == 51 || event.keyCode == 117), let selID = selectedTextID {
            history.removeItem(id: selID, recordUndo: true)
            selectedTextID = nil
            hoveredTextID = nil
            onStateChanged?()
            needsDisplay = true
            return
        }

        if (event.keyCode == 36 || event.keyCode == 76) && flags.isEmpty {
            commitActiveTextFieldIfNeeded()
            onRequestCopy?()
            return
        }

        if flags.isEmpty {
            if let tool = AnnotationTool.allCases.first(where: { $0.shortcutKey == chars }) {
                commitActiveTextFieldIfNeeded()
                activeTool = tool
                onStateChanged?()
                return
            }
            if chars == "[" {
                let idx = strokePresets.enumerated().min(by: { abs($0.element - strokeWidth) < abs($1.element - strokeWidth) })?.offset ?? 1
                applyStrokeWidth(strokePresets[max(0, idx - 1)])
                return
            }
            if chars == "]" {
                let idx = strokePresets.enumerated().min(by: { abs($0.element - strokeWidth) < abs($1.element - strokeWidth) })?.offset ?? 1
                applyStrokeWidth(strokePresets[min(strokePresets.count - 1, idx + 1)])
                return
            }
        }
    }

    // MARK: - Helpers

    private func showTransientSizePreview() {
        sizePreviewVisible = true
        needsDisplay = true
        sizePreviewWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.sizePreviewVisible = false
            self?.needsDisplay = true
        }
        sizePreviewWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85, execute: work)
    }

    private func textFontSize(for stroke: CGFloat) -> CGFloat {
        max(14.0, min(64.0, stroke * 2.6 + 10.0))
    }

    private func hitTestText(at pt: CGPoint) -> AnnotationItem? {
        for item in history.items.reversed() {
            if case .text(let pos, let str, let fs) = item.kind {
                let rect = AnnotationRenderer.boundingRect(forText: str, at: pos, fontSize: fs).insetBy(dx: -7, dy: -5)
                if rect.contains(pt) { return item }
            }
        }
        return nil
    }

    private func beginInlineTextEntry(at imagePoint: CGPoint, initialText: String, fontSize: CGFloat) {
        commitActiveTextFieldIfNeeded()
        let viewPt = toViewPoint(imagePoint)
        let scaledFont = fontSize * zoomScale

        let field = NSTextField(frame: CGRect(x: viewPt.x, y: viewPt.y - 3, width: 200, height: scaledFont + 12))
        field.stringValue = initialText
        field.isBordered = false
        field.drawsBackground = true
        field.backgroundColor = NSColor.black.withAlphaComponent(0.38)
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: scaledFont, weight: .semibold)
        field.textColor = activeColor.nsColor
        field.placeholderAttributedString = NSAttributedString(
            string: L10n.textPlaceholder,
            attributes: [
                .font: NSFont.systemFont(ofSize: scaledFont, weight: .medium),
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
        activeTextOrigin = imagePoint
        resizeTextFieldToFit(field)
        window?.makeFirstResponder(field)
        if !initialText.isEmpty { field.currentEditor()?.selectAll(nil) }
    }

    private func resizeTextFieldToFit(_ field: NSTextField) {
        let font = field.font ?? NSFont.systemFont(ofSize: 16, weight: .semibold)
        let sample = field.stringValue.isEmpty ? L10n.textPlaceholder : field.stringValue
        let measured = (sample as NSString).size(withAttributes: [.font: font])
        let w = max(130, min(bounds.maxX - field.frame.minX - 12, measured.width + 28))
        let h = max(font.pointSize + 10, measured.height + 8)
        field.setFrameSize(NSSize(width: w, height: h))
    }

    private func makeInitialAnnotation(tool: AnnotationTool, at point: CGPoint) -> AnnotationItem? {
        switch tool {
        case .select, .text: return nil
        case .pen: return AnnotationItem(kind: .freehand(points: [point], isHighlighter: false), color: activeColor, strokeWidth: strokeWidth)
        case .highlighter:
            let c = (activeColor == .black || activeColor == .white) ? .yellow : activeColor
            return AnnotationItem(kind: .freehand(points: [point], isHighlighter: true), color: c, strokeWidth: strokeWidth)
        case .line: return AnnotationItem(kind: .line(start: point, end: point), color: activeColor, strokeWidth: strokeWidth)
        case .arrow: return AnnotationItem(kind: .arrow(start: point, end: point), color: activeColor, strokeWidth: strokeWidth)
        case .rectangle: return AnnotationItem(kind: .rectangle(rect: CGRect(origin: point, size: .zero)), color: activeColor, strokeWidth: strokeWidth)
        case .ellipse: return AnnotationItem(kind: .ellipse(rect: CGRect(origin: point, size: .zero)), color: activeColor, strokeWidth: strokeWidth)
        case .redact: return AnnotationItem(kind: .redact(rect: CGRect(origin: point, size: .zero)), color: .black, strokeWidth: strokeWidth)
        case .blur: return AnnotationItem(kind: .blur(rect: CGRect(origin: point, size: .zero), mosaicScale: max(10, strokeWidth * 2.5)), color: activeColor, strokeWidth: strokeWidth)
        }
    }

    private func updateInProgressAnnotation(to point: CGPoint) {
        guard var item = inProgressAnnotation else { return }
        switch item.kind {
        case .freehand(var pts, let isHL):
            if let last = pts.last, hypot(point.x - last.x, point.y - last.y) >= 1.5 {
                pts.append(point)
                item.kind = .freehand(points: pts, isHighlighter: isHL)
            }
        case .line(let s, _):
            item.kind = .line(start: s, end: isShiftHeld ? snap45(s, point) : point)
        case .arrow(let s, _):
            item.kind = .arrow(start: s, end: isShiftHeld ? snap45(s, point) : point)
        case .rectangle:
            item.kind = .rectangle(rect: isShiftHeld ? squareRect(dragOrigin, point) : rectFrom(dragOrigin, point))
        case .ellipse:
            item.kind = .ellipse(rect: isShiftHeld ? squareRect(dragOrigin, point) : rectFrom(dragOrigin, point))
        case .redact:
            item.kind = .redact(rect: rectFrom(dragOrigin, point))
        case .blur(_, let scale):
            item.kind = .blur(rect: rectFrom(dragOrigin, point), mosaicScale: scale)
        case .text: break
        }
        inProgressAnnotation = item
    }

    private func rectFrom(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    private func squareRect(_ o: CGPoint, _ p: CGPoint) -> CGRect {
        let dx = p.x - o.x, dy = p.y - o.y
        let side = max(abs(dx), abs(dy))
        return rectFrom(o, CGPoint(x: o.x + (dx >= 0 ? side : -side), y: o.y + (dy >= 0 ? side : -side)))
    }

    private func snap45(_ s: CGPoint, _ e: CGPoint) -> CGPoint {
        let d = hypot(e.x - s.x, e.y - s.y)
        let a = (atan2(e.y - s.y, e.x - s.x) / (.pi / 4.0)).rounded() * (.pi / 4.0)
        return CGPoint(x: s.x + cos(a) * d, y: s.y + sin(a) * d)
    }

    private func updateCursor() {
        if hoveredTextID != nil { NSCursor.openHand.set(); return }
        switch activeTool {
        case .select: NSCursor.arrow.set()
        case .text: NSCursor.iBeam.set()
        default: NSCursor.crosshair.set()
        }
    }
}

extension ScrollEditorCanvasView: NSTextFieldDelegate {
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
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

    func controlTextDidChange(_ obj: Notification) {
        if let tf = activeTextField { resizeTextFieldToFit(tf) }
    }
}

// MARK: - Full-Page Scrollable Annotation Editor Window Controller

@MainActor
public final class ScrollEditorWindowController: NSObject, NSWindowDelegate {
    private let pipeline = LosslessImagePipeline()
    private var window: NSWindow?
    private var canvasView: ScrollEditorCanvasView?
    private var scrollView: NSScrollView?
    private var targetScreen: NSScreen?

    private var toolButtons: [AnnotationTool: HUDIconButton] = [:]
    private var colorBtn: ColorDotButton?
    private var strokeBtn: StrokeSizeButton?
    private var undoBtn: HUDIconButton?
    private var redoBtn: HUDIconButton?
    private var clearBtn: HUDIconButton?
    private var zoomToggleBtn: NSButton?
    private var colorPaletteBar: ColorPaletteBar?
    private var isFitWidth = false

    public var onSavedFile: ((URL) -> Void)?

    public override init() {
        super.init()
    }

    public func present(image: CGImage, backingScaleFactor: CGFloat, onScreen screen: NSScreen?) {
        close()
        self.targetScreen = screen ?? NSScreen.main ?? NSScreen.screens.first

        let scale = max(1.0, backingScaleFactor)
        let logicalW = CGFloat(image.width) / scale
        let logicalH = CGFloat(image.height) / scale

        let visible = (targetScreen?.visibleFrame) ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let toolbarH: CGFloat = 48
        let maxWinW = max(720, visible.width * 0.90)
        let maxWinH = max(520, visible.height * 0.88)

        let winW = max(680, min(maxWinW, logicalW + 40))
        let winH = max(460, min(maxWinH, logicalH + toolbarH + 36))

        let originX = visible.midX - winW * 0.5
        let originY = visible.midY - winH * 0.5

        let win = NSWindow(
            contentRect: NSRect(x: originX, y: originY, width: winW, height: winH),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "\(L10n.scrollEditorTitle) — \(image.width) × \(image.height) px"
        win.appearance = NSAppearance(named: .darkAqua)
        win.backgroundColor = NSColor(white: 0.11, alpha: 1.0)
        win.isReleasedWhenClosed = false
        win.delegate = self

        let root = NSView(frame: NSRect(x: 0, y: 0, width: winW, height: winH))
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor(white: 0.11, alpha: 1.0).cgColor

        // 1. Top Compact Dark Glass Toolbar
        let toolbar = buildTopToolbar(image: image, scale: scale)
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(toolbar)

        // 2. Scrollable 1:1 Retina Canvas
        let sv = NSScrollView()
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = true
        sv.autohidesScrollers = true
        sv.drawsBackground = true
        sv.backgroundColor = NSColor(white: 0.12, alpha: 1.0)
        sv.translatesAutoresizingMaskIntoConstraints = false

        let canvas = ScrollEditorCanvasView(sourceImage: image, backingScaleFactor: scale)
        canvas.onStateChanged = { [weak self] in self?.syncToolbarState() }
        canvas.onRequestCopy = { [weak self] in self?.performCopy() }
        canvas.onRequestSave = { [weak self] in self?.performSave() }
        canvas.onRequestSaveAs = { [weak self] in self?.performSaveAs() }
        canvas.onRequestClose = { [weak self] in self?.close() }

        // Start cleanly fitted to width if the capture is wider than the window (e.g. fullscreen Ultrawide)
        if logicalW > winW - 36 {
            isFitWidth = true
            canvas.zoomScale = (winW - 36) / logicalW
        } else {
            isFitWidth = false
            canvas.zoomScale = 1.0
        }

        sv.documentView = canvas
        // Scroll to the very top of the full-page screenshot!
        canvas.scroll(NSPoint.zero)

        root.addSubview(sv)

        // Color palette popout anchored below toolbar
        let palette = ColorPaletteBar(frame: .zero)
        palette.isHidden = true
        palette.onSelectColor = { [weak self] color in
            self?.canvasView?.applyColor(color)
            self?.colorPaletteBar?.isHidden = true
        }
        palette.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(palette)

        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: root.topAnchor),
            toolbar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            toolbar.heightAnchor.constraint(equalToConstant: toolbarH),

            sv.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            sv.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sv.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            sv.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            palette.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 6),
            palette.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            palette.widthAnchor.constraint(equalToConstant: palette.preferredSize.width),
            palette.heightAnchor.constraint(equalToConstant: palette.preferredSize.height)
        ])

        win.contentView = root
        self.window = win
        self.canvasView = canvas
        self.scrollView = sv
        self.colorPaletteBar = palette

        syncToolbarState()
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        win.makeFirstResponder(canvas)
    }

    public func close() {
        window?.orderOut(nil)
        window?.close()
        window = nil
        canvasView = nil
        scrollView = nil
        colorPaletteBar = nil
        toolButtons.removeAll()
    }

    public func windowDidResize(_ notification: Notification) {
        guard isFitWidth, let canvas = canvasView, let sv = scrollView else { return }
        let availW = max(200, sv.contentSize.width - 24)
        canvas.zoomScale = min(1.0, availW / max(1, canvas.logicalImageSize.width))
    }

    // MARK: - Top Toolbar

    private func buildTopToolbar(image: CGImage, scale: CGFloat) -> NSView {
        let bar = NSVisualEffectView()
        bar.material = .titlebar
        bar.blendingMode = .withinWindow
        bar.state = .active
        bar.appearance = NSAppearance(named: .darkAqua)

        let leftStack = NSStackView()
        leftStack.orientation = .horizontal
        leftStack.alignment = .centerY
        leftStack.spacing = 3

        let orderedTools: [AnnotationTool] = [
            .select, .arrow, .rectangle, .pen, .text, .redact, .line, .ellipse, .highlighter, .blur
        ]
        for (idx, tool) in orderedTools.enumerated() {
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
                btn.widthAnchor.constraint(equalToConstant: 26),
                btn.heightAnchor.constraint(equalToConstant: 26)
            ])
            toolButtons[tool] = btn
            leftStack.addArrangedSubview(btn)
        }

        leftStack.addArrangedSubview(makeDivider())

        let cBtn = ColorDotButton(color: .red, tooltip: L10n.toolColor, target: self, action: #selector(togglePaletteClicked))
        cBtn.toolTip = L10n.toolColor
        cBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([cBtn.widthAnchor.constraint(equalToConstant: 26), cBtn.heightAnchor.constraint(equalToConstant: 26)])
        colorBtn = cBtn
        leftStack.addArrangedSubview(cBtn)

        let sBtn = StrokeSizeButton(diameter: 7, tooltip: L10n.scrollSizeHint, target: self, action: #selector(cycleStrokeClicked))
        sBtn.toolTip = L10n.scrollSizeHint
        sBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([sBtn.widthAnchor.constraint(equalToConstant: 26), sBtn.heightAnchor.constraint(equalToConstant: 24)])
        strokeBtn = sBtn
        leftStack.addArrangedSubview(sBtn)

        leftStack.addArrangedSubview(makeDivider())

        let uBtn = makeToolbarButton(symbol: "arrow.uturn.backward", tooltip: L10n.toolUndo, action: #selector(undoClicked))
        let rBtn = makeToolbarButton(symbol: "arrow.uturn.forward", tooltip: L10n.toolRedo, action: #selector(redoClicked))
        let clrBtn = makeToolbarButton(symbol: "trash", tooltip: L10n.toolClear, action: #selector(clearClicked))
        undoBtn = uBtn
        redoBtn = rBtn
        clearBtn = clrBtn
        leftStack.addArrangedSubview(uBtn)
        leftStack.addArrangedSubview(rBtn)
        leftStack.addArrangedSubview(clrBtn)

        // Right cluster: Zoom 100%/Fit + Copy / Save / Save As
        let rightStack = NSStackView()
        rightStack.orientation = .horizontal
        rightStack.alignment = .centerY
        rightStack.spacing = 5

        let zBtn = NSButton(title: "100%", target: self, action: #selector(toggleZoomClicked))
        zBtn.isBordered = false
        zBtn.wantsLayer = true
        zBtn.layer?.cornerRadius = 6
        zBtn.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
        zBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([zBtn.widthAnchor.constraint(equalToConstant: 44), zBtn.heightAnchor.constraint(equalToConstant: 24)])
        zoomToggleBtn = zBtn
        rightStack.addArrangedSubview(zBtn)

        rightStack.addArrangedSubview(makeDivider())

        let copyBtn = makeToolbarButton(symbol: "doc.on.doc", tooltip: L10n.actionCopy, action: #selector(copyClicked))
        copyBtn.accentStyle = .primaryBlue
        let saveBtn = makeToolbarButton(symbol: "square.and.arrow.down", tooltip: L10n.actionSave, action: #selector(saveClicked))
        let saveAsBtn = makeToolbarButton(symbol: "folder.badge.plus", tooltip: L10n.actionSaveAs, action: #selector(saveAsClicked))
        rightStack.addArrangedSubview(copyBtn)
        rightStack.addArrangedSubview(saveBtn)
        rightStack.addArrangedSubview(saveAsBtn)

        leftStack.translatesAutoresizingMaskIntoConstraints = false
        rightStack.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(leftStack)
        bar.addSubview(rightStack)

        let sep = NSView()
        sep.wantsLayer = true
        sep.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
        sep.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(sep)

        NSLayoutConstraint.activate([
            leftStack.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 10),
            leftStack.centerYAnchor.constraint(equalTo: bar.centerYAnchor),

            rightStack.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -10),
            rightStack.centerYAnchor.constraint(equalTo: bar.centerYAnchor),

            sep.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            sep.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            sep.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
            sep.heightAnchor.constraint(equalToConstant: 1)
        ])

        return bar
    }

    private func makeToolbarButton(symbol: String, tooltip: String, action: Selector) -> HUDIconButton {
        let btn = HUDIconButton(symbolName: symbol, pointSize: 13.5, weight: .semibold, tooltip: tooltip, target: self, action: action)
        btn.toolTip = tooltip
        btn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            btn.widthAnchor.constraint(equalToConstant: 28),
            btn.heightAnchor.constraint(equalToConstant: 26)
        ])
        return btn
    }

    private func makeDivider() -> NSView {
        let d = NSView()
        d.wantsLayer = true
        d.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.16).cgColor
        d.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([d.widthAnchor.constraint(equalToConstant: 1), d.heightAnchor.constraint(equalToConstant: 18)])
        return d
    }

    private func syncToolbarState() {
        guard let canvas = canvasView else { return }
        for (tool, btn) in toolButtons {
            btn.isSelectedTool = (tool == canvas.activeTool)
        }
        colorBtn?.dotColor = canvas.activeColor
        colorPaletteBar?.updateSelectedColor(canvas.activeColor)
        strokeBtn?.dotDiameter = max(4.0, min(16.0, canvas.strokeWidth * 1.15 + 2.5))
        undoBtn?.isEnabled = canvas.history.canUndo
        redoBtn?.isEnabled = canvas.history.canRedo
        clearBtn?.isEnabled = !canvas.history.items.isEmpty

        let zoomLabel = isFitWidth ? "Fit" : "100%"
        zoomToggleBtn?.attributedTitle = NSAttributedString(
            string: zoomLabel,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
        )
    }

    // MARK: - Actions & 100% Lossless Export

    private func renderExport() throws -> ExportedImageResult {
        guard let canvas = canvasView else { throw LosslessPipelineError.invalidSelection }
        canvas.commitActiveTextFieldIfNeeded()
        return try pipeline.renderLossless(
            sourceImage: canvas.sourceImage,
            displayPointSize: canvas.logicalImageSize,
            backingScaleFactor: canvas.backingScaleFactor,
            selectionInPoints: CGRect(origin: .zero, size: canvas.logicalImageSize),
            annotations: canvas.history.items,
            dpiMode: AppSettings.shared.dpiMode
        )
    }

    private func performCopy() {
        do {
            let exported = try renderExport()
            try pipeline.copyToClipboard(exported)
            let screen = targetScreen
            close()
            if AppSettings.shared.playSound { NSSound(named: NSSound.Name("Glass"))?.play() }
            ToastHUD.shared.show(
                title: L10n.toastCopiedTitle,
                subtitle: "\(exported.pixelWidth) × \(exported.pixelHeight) px • \(L10n.losslessTag) • \(Int(exported.dpi)) DPI",
                onScreen: screen
            )
        } catch {
            presentError(error.localizedDescription)
        }
    }

    private func performSave() {
        do {
            let exported = try renderExport()
            let savedURL = try pipeline.savePNG(exported, toDirectory: AppSettings.shared.saveDirectoryURL)
            onSavedFile?(savedURL)
            let screen = targetScreen
            close()
            if AppSettings.shared.playSound { NSSound(named: NSSound.Name("Pop"))?.play() }
            ToastHUD.shared.show(
                title: L10n.toastSavedTitle(savedURL.lastPathComponent),
                subtitle: "\(exported.pixelWidth) × \(exported.pixelHeight) px • \(L10n.losslessTag) • \(Int(exported.dpi)) DPI",
                symbolName: "arrow.down.circle.fill",
                onScreen: screen
            )
        } catch {
            presentError(error.localizedDescription)
        }
    }

    private func performSaveAs() {
        let exported: ExportedImageResult
        do {
            exported = try renderExport()
        } catch {
            presentError(error.localizedDescription)
            return
        }

        let screen = targetScreen
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let panel = NSSavePanel()
        panel.title = L10n.savePanelTitle
        panel.nameFieldStringValue = "CrispShot FullPage \(formatter.string(from: Date())).png"
        panel.directoryURL = AppSettings.shared.saveDirectoryURL
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true

        if panel.runModal() == .OK, let dest = panel.url {
            do {
                try exported.pngData.write(to: dest, options: .atomic)
                onSavedFile?(dest)
                close()
                if AppSettings.shared.playSound { NSSound(named: NSSound.Name("Pop"))?.play() }
                ToastHUD.shared.show(
                    title: L10n.toastSavedTitle(dest.lastPathComponent),
                    subtitle: "\(exported.pixelWidth) × \(exported.pixelHeight) px • \(L10n.losslessTag) • \(Int(exported.dpi)) DPI",
                    symbolName: "arrow.down.circle.fill",
                    onScreen: screen
                )
            } catch {
                presentError(error.localizedDescription)
            }
        }
    }

    private func presentError(_ msg: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.errorTitle
        alert.informativeText = msg
        alert.addButton(withTitle: L10n.okButton)
        alert.runModal()
    }

    @objc private func toolClicked(_ sender: NSButton) {
        let ordered: [AnnotationTool] = [.select, .arrow, .rectangle, .pen, .text, .redact, .line, .ellipse, .highlighter, .blur]
        guard sender.tag >= 0, sender.tag < ordered.count else { return }
        canvasView?.commitActiveTextFieldIfNeeded()
        canvasView?.activeTool = ordered[sender.tag]
        colorPaletteBar?.isHidden = true
        syncToolbarState()
    }

    @objc private func togglePaletteClicked() {
        colorPaletteBar?.isHidden.toggle()
    }

    @objc private func cycleStrokeClicked() {
        canvasView?.cycleStrokeWidth()
    }

    @objc private func undoClicked() {
        if canvasView?.history.undo() == true {
            canvasView?.needsDisplay = true
            syncToolbarState()
        }
    }

    @objc private func redoClicked() {
        if canvasView?.history.redo() == true {
            canvasView?.needsDisplay = true
            syncToolbarState()
        }
    }

    @objc private func clearClicked() {
        canvasView?.history.clearAll(recordUndo: true)
        canvasView?.needsDisplay = true
        syncToolbarState()
    }

    @objc private func toggleZoomClicked() {
        guard let canvas = canvasView, let sv = scrollView else { return }
        isFitWidth.toggle()
        if isFitWidth {
            let availW = max(200, sv.contentSize.width - 24)
            canvas.zoomScale = min(1.0, availW / max(1, canvas.logicalImageSize.width))
        } else {
            canvas.zoomScale = 1.0
        }
        syncToolbarState()
    }

    @objc private func copyClicked() { performCopy() }
    @objc private func saveClicked() { performSave() }
    @objc private func saveAsClicked() { performSaveAs() }
}
