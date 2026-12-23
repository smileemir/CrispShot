import AppKit
import CoreGraphics
import Foundation

public enum AnnotationTool: String, CaseIterable {
    case select
    case arrow
    case rectangle
    case pen
    case text
    case redact
    case line
    case ellipse
    case highlighter
    case blur

    /// Primary tools shown directly on the compact annotation toolbar.
    public static let primaryTools: [AnnotationTool] = [
        .arrow, .rectangle, .pen, .text, .redact
    ]

    /// Secondary tools housed cleanly inside the expandable More Tools bar.
    public static let secondaryTools: [AnnotationTool] = [
        .select, .line, .ellipse, .highlighter, .blur
    ]

    public var label: String {
        switch self {
        case .select: return L10n.toolSelect
        case .arrow: return L10n.toolArrow
        case .rectangle: return L10n.toolRectangle
        case .pen: return L10n.toolPen
        case .text: return L10n.toolText
        case .redact: return L10n.toolRedact
        case .line: return L10n.toolLine
        case .ellipse: return L10n.toolEllipse
        case .highlighter: return L10n.toolHighlighter
        case .blur: return L10n.toolBlur
        }
    }

    public var symbolName: String {
        switch self {
        case .select: return "cursorarrow"
        case .arrow: return "arrow.up.right"
        case .rectangle: return "rectangle"
        case .pen: return "pencil.tip"
        case .text: return "textformat"
        case .redact: return "square.slash"
        case .line: return "line.diagonal"
        case .ellipse: return "circle"
        case .highlighter: return "highlighter"
        case .blur: return "checkerboard.rectangle"
        }
    }

    public var shortcutKey: String {
        switch self {
        case .select: return "v"
        case .arrow: return "a"
        case .rectangle: return "r"
        case .pen: return "p"
        case .text: return "t"
        case .redact: return "b"
        case .line: return "l"
        case .ellipse: return "o"
        case .highlighter: return "h"
        case .blur: return "m"
        }
    }
}

public struct AnnotationColor: Equatable {
    public let r: CGFloat
    public let g: CGFloat
    public let b: CGFloat
    public let a: CGFloat

    public init(r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat = 1.0) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    public init(nsColor: NSColor) {
        let converted = nsColor.usingColorSpace(.sRGB) ?? nsColor
        self.r = converted.redComponent
        self.g = converted.greenComponent
        self.b = converted.blueComponent
        self.a = converted.alphaComponent
    }

    public var nsColor: NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    public var cgColor: CGColor {
        CGColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    public func withAlpha(_ alpha: CGFloat) -> AnnotationColor {
        AnnotationColor(r: r, g: g, b: b, a: alpha)
    }

    public static let red = AnnotationColor(r: 1.0, g: 0.23, b: 0.19)
    public static let orange = AnnotationColor(r: 1.0, g: 0.58, b: 0.0)
    public static let yellow = AnnotationColor(r: 1.0, g: 0.84, b: 0.04)
    public static let green = AnnotationColor(r: 0.19, g: 0.82, b: 0.35)
    public static let blue = AnnotationColor(r: 0.04, g: 0.52, b: 1.0)
    public static let white = AnnotationColor(r: 1.0, g: 1.0, b: 1.0)
    public static let black = AnnotationColor(r: 0.08, g: 0.08, b: 0.09)

    public static let palette: [AnnotationColor] = [
        .red, .yellow, .green, .blue, .orange, .white, .black
    ]
}

/// Vector/procedural annotation stored in display-point coordinates (top-left origin).
/// Rendered identically in the live overlay AND at 100% native pixel resolution on export.
public struct AnnotationItem: Equatable {
    public enum Kind: Equatable {
        case freehand(points: [CGPoint], isHighlighter: Bool)
        case line(start: CGPoint, end: CGPoint)
        case arrow(start: CGPoint, end: CGPoint)
        case rectangle(rect: CGRect)
        case ellipse(rect: CGRect)
        case text(position: CGPoint, text: String, fontSize: CGFloat)
        case redact(rect: CGRect)
        case blur(rect: CGRect, mosaicScale: CGFloat)
    }

    public let id: UUID
    public var kind: Kind
    public var color: AnnotationColor
    public var strokeWidth: CGFloat

    public init(id: UUID = UUID(), kind: Kind, color: AnnotationColor, strokeWidth: CGFloat) {
        self.id = id
        self.kind = kind
        self.color = color
        self.strokeWidth = strokeWidth
    }

    public var isEmpty: Bool {
        switch kind {
        case .freehand(let pts, _):
            return pts.count < 2
        case .line(let s, let e), .arrow(let s, let e):
            return hypot(e.x - s.x, e.y - s.y) < 2.0
        case .rectangle(let r), .ellipse(let r), .redact(let r), .blur(let r, _):
            return r.width < 2.0 || r.height < 2.0
        case .text(_, let str, _):
            return str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}

/// Snapshot-based Undo/Redo history supporting add, move, edit, delete, and clear operations seamlessly.
public final class AnnotationHistory {
    public private(set) var items: [AnnotationItem] = []
    private var undoStack: [[AnnotationItem]] = []
    private var redoStack: [[AnnotationItem]] = []

    public init() {}

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    public func recordSnapshot() {
        undoStack.append(items)
        if undoStack.count > 80 {
            undoStack.removeFirst()
        }
        redoStack.removeAll()
    }

    public func push(_ item: AnnotationItem) {
        guard !item.isEmpty else { return }
        recordSnapshot()
        items.append(item)
    }

    /// Pushes an item while enforcing an optional rolling max simultaneous count (e.g. 1 = auto-replace previous).
    /// Records a clean undo snapshot beforehand so Undo always restores the replaced drawing!
    public func push(_ item: AnnotationItem, maxCount: Int) {
        guard !item.isEmpty else { return }
        recordSnapshot()
        items.append(item)
        if maxCount > 0 && items.count > maxCount {
            items.removeFirst(items.count - maxCount)
        }
    }

    /// Trims existing items down to `maxCount` (e.g. when the user lowers the max-drawings limit mid-recording).
    public func trimOldest(toMax maxCount: Int, recordUndo: Bool = true) {
        guard maxCount > 0, items.count > maxCount else { return }
        if recordUndo {
            recordSnapshot()
        }
        items.removeFirst(items.count - maxCount)
    }

    public func updateItem(id: UUID, recordUndo: Bool = false, _ mutate: (inout AnnotationItem) -> Void) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        if recordUndo {
            recordSnapshot()
        }
        mutate(&items[idx])
    }

    public func removeItem(id: UUID, recordUndo: Bool = true) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        if recordUndo {
            recordSnapshot()
        }
        items.remove(at: idx)
    }

    @discardableResult
    public func undo() -> Bool {
        guard let prev = undoStack.popLast() else { return false }
        redoStack.append(items)
        items = prev
        return true
    }

    @discardableResult
    public func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(items)
        items = next
        return true
    }

    public func clearAll(recordUndo: Bool = true) {
        guard !items.isEmpty else { return }
        if recordUndo {
            recordSnapshot()
        } else {
            undoStack.removeAll()
            redoStack.removeAll()
        }
        items.removeAll()
    }

    public func resetCompletely() {
        items.removeAll()
        undoStack.removeAll()
        redoStack.removeAll()
    }
}
