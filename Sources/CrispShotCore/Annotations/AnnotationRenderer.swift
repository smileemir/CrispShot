import AppKit
import CoreGraphics
import CoreImage
import Foundation

/// High-DPI renderer shared between the live overlay canvas, live video annotation layer,
/// and the native-resolution lossless image exporter.
/// All coordinates passed to `draw(...)` are in top-left-origin display points.
public final class AnnotationRenderer {
    private let ciContext: CIContext

    public init() {
        self.ciContext = CIContext(options: [
            .useSoftwareRenderer: false,
            .cacheIntermediates: false
        ])
    }

    /// Computes the visual bounding rect for a text annotation in top-left display points.
    public static func boundingRect(forText text: String, at position: CGPoint, fontSize: CGFloat) -> CGRect {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let size = (text as NSString).size(withAttributes: attrs)
        return CGRect(
            x: position.x,
            y: position.y,
            width: max(20, ceil(size.width)),
            height: max(fontSize + 4, ceil(size.height))
        )
    }

    /// Renders all annotations into `context`, where `context` is already transformed to top-left display-point space.
    public func draw(
        items: [AnnotationItem],
        in context: CGContext,
        sourceImage: CGImage?,
        displayPointSize: CGSize,
        clipRect: CGRect? = nil,
        pixelateCache: UnsafeMutablePointer<[UUID: (CGRect, CGImage)]>? = nil
    ) {
        guard !items.isEmpty else { return }

        context.saveGState()
        if let clipRect {
            context.clip(to: clipRect)
        }

        // First render mosaic blur regions if a source image is available
        if let sourceImage {
            for item in items {
                if case .blur(let rect, let mosaicScale) = item.kind {
                    drawBlur(
                        id: item.id,
                        rect: rect.standardized,
                        mosaicScale: mosaicScale,
                        in: context,
                        sourceImage: sourceImage,
                        displayPointSize: displayPointSize,
                        cache: pixelateCache
                    )
                }
            }
        }

        // Render macOS Preview-style redactions and vector annotations in draw order
        for item in items {
            switch item.kind {
            case .blur:
                continue
            case .redact(let rect):
                drawMacOSPreviewRedaction(rect: rect.standardized, in: context)
            case .freehand(let points, let isHighlighter):
                drawFreehand(
                    points: points,
                    color: item.color,
                    strokeWidth: item.strokeWidth,
                    isHighlighter: isHighlighter,
                    in: context
                )
            case .line(let start, let end):
                drawLine(start: start, end: end, color: item.color, strokeWidth: item.strokeWidth, in: context)
            case .arrow(let start, let end):
                drawArrow(start: start, end: end, color: item.color, strokeWidth: item.strokeWidth, in: context)
            case .rectangle(let rect):
                drawRectangle(rect: rect.standardized, color: item.color, strokeWidth: item.strokeWidth, in: context)
            case .ellipse(let rect):
                drawEllipse(rect: rect.standardized, color: item.color, strokeWidth: item.strokeWidth, in: context)
            case .text(let position, let text, let fontSize):
                drawText(text, at: position, fontSize: fontSize, color: item.color, in: context)
            }
        }

        context.restoreGState()
    }

    /// macOS Preview PDF-style irreversible redaction: solid jet-black fill with crisp fine 45° diagonal hatch lines.
    private func drawMacOSPreviewRedaction(rect: CGRect, in ctx: CGContext) {
        guard rect.width >= 1, rect.height >= 1 else { return }

        ctx.saveGState()
        let cornerRadius = min(2.0, min(rect.width, rect.height) * 0.1)
        let boxPath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

        // 1. Completely opaque black redaction fill (100% obliterates underlying pixels)
        ctx.setFillColor(CGColor(srgbRed: 0.04, green: 0.04, blue: 0.05, alpha: 1.0))
        ctx.addPath(boxPath)
        ctx.fillPath()

        // 2. Crisp fine diagonal hatch lines clipped strictly inside the black box (macOS Preview Redact aesthetic)
        ctx.saveGState()
        ctx.addPath(boxPath)
        ctx.clip()

        let spacing: CGFloat = 7.0
        let span = rect.width + rect.height

        // Primary fine 45° diagonal lines
        ctx.setStrokeColor(CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.22))
        ctx.setLineWidth(0.85)
        ctx.beginPath()
        var offset: CGFloat = -rect.height
        while offset <= span {
            ctx.move(to: CGPoint(x: rect.minX + offset, y: rect.minY))
            ctx.addLine(to: CGPoint(x: rect.minX + offset + rect.height, y: rect.maxY))
            offset += spacing
        }
        ctx.strokePath()

        // Subtle opposing cross-hatch hairline matching macOS Preview PDF redaction texture
        ctx.setStrokeColor(CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.11))
        ctx.setLineWidth(0.65)
        ctx.beginPath()
        offset = -rect.height
        while offset <= span {
            ctx.move(to: CGPoint(x: rect.minX + offset + rect.height, y: rect.minY))
            ctx.addLine(to: CGPoint(x: rect.minX + offset, y: rect.maxY))
            offset += spacing
        }
        ctx.strokePath()
        ctx.restoreGState()

        // 3. Crisp dark perimeter stroke
        ctx.setStrokeColor(CGColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.9))
        ctx.setLineWidth(1.0)
        ctx.addPath(boxPath)
        ctx.strokePath()

        ctx.restoreGState()
    }

    private func drawFreehand(
        points: [CGPoint],
        color: AnnotationColor,
        strokeWidth: CGFloat,
        isHighlighter: Bool,
        in ctx: CGContext
    ) {
        guard points.count >= 2 else { return }

        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        if isHighlighter {
            ctx.setStrokeColor(color.withAlpha(0.38).cgColor)
            ctx.setLineWidth(max(14.0, strokeWidth * 4.8))
        } else {
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(strokeWidth)
        }

        let path = CGMutablePath()
        path.move(to: points[0])
        if points.count == 2 {
            path.addLine(to: points[1])
        } else {
            for i in 1..<(points.count - 1) {
                let mid = CGPoint(
                    x: (points[i].x + points[i + 1].x) * 0.5,
                    y: (points[i].y + points[i + 1].y) * 0.5
                )
                path.addQuadCurve(to: mid, control: points[i])
            }
            if let last = points.last {
                path.addLine(to: last)
            }
        }

        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawLine(
        start: CGPoint,
        end: CGPoint,
        color: AnnotationColor,
        strokeWidth: CGFloat,
        in ctx: CGContext
    ) {
        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(strokeWidth)
        ctx.setLineCap(.round)
        ctx.move(to: start)
        ctx.addLine(to: end)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawArrow(
        start: CGPoint,
        end: CGPoint,
        color: AnnotationColor,
        strokeWidth: CGFloat,
        in ctx: CGContext
    ) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length >= 2 else { return }

        let angle = atan2(dy, dx)
        let headLength = min(length * 0.65, max(12.0, strokeWidth * 4.2))
        let headWidth = max(9.5, strokeWidth * 3.3)
        let notchInset = headLength * 0.22

        let ux = cos(angle)
        let uy = sin(angle)
        let px = -uy
        let py = ux

        let tip = end
        let baseCenter = CGPoint(x: tip.x - ux * headLength, y: tip.y - uy * headLength)
        let notchPoint = CGPoint(x: tip.x - ux * (headLength - notchInset), y: tip.y - uy * (headLength - notchInset))
        let leftWing = CGPoint(x: baseCenter.x + px * (headWidth * 0.5), y: baseCenter.y + py * (headWidth * 0.5))
        let rightWing = CGPoint(x: baseCenter.x - px * (headWidth * 0.5), y: baseCenter.y - py * (headWidth * 0.5))

        ctx.saveGState()

        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(strokeWidth)
        ctx.setLineCap(.round)
        ctx.move(to: start)
        ctx.addLine(to: notchPoint)
        ctx.strokePath()

        ctx.setFillColor(color.cgColor)
        ctx.beginPath()
        ctx.move(to: tip)
        ctx.addLine(to: leftWing)
        ctx.addLine(to: notchPoint)
        ctx.addLine(to: rightWing)
        ctx.closePath()
        ctx.fillPath()

        ctx.restoreGState()
    }

    private func drawRectangle(
        rect: CGRect,
        color: AnnotationColor,
        strokeWidth: CGFloat,
        in ctx: CGContext
    ) {
        guard rect.width >= 1, rect.height >= 1 else { return }
        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(strokeWidth)
        ctx.setLineJoin(.round)
        let cornerRadius = min(4.0, min(rect.width, rect.height) * 0.15)
        let path = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawEllipse(
        rect: CGRect,
        color: AnnotationColor,
        strokeWidth: CGFloat,
        in ctx: CGContext
    ) {
        guard rect.width >= 1, rect.height >= 1 else { return }
        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(strokeWidth)
        ctx.strokeEllipse(in: rect)
        ctx.restoreGState()
    }

    private func drawText(
        _ text: String,
        at position: CGPoint,
        fontSize: CGFloat,
        color: AnnotationColor,
        in ctx: CGContext
    ) {
        guard !text.isEmpty else { return }

        ctx.saveGState()
        let nsContext = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsContext

        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 2.0

        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color.nsColor,
            .shadow: shadow
        ]

        let attrString = NSAttributedString(string: text, attributes: attributes)
        attrString.draw(at: position)

        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }

    private func drawBlur(
        id: UUID,
        rect: CGRect,
        mosaicScale: CGFloat,
        in ctx: CGContext,
        sourceImage: CGImage,
        displayPointSize: CGSize,
        cache: UnsafeMutablePointer<[UUID: (CGRect, CGImage)]>?
    ) {
        guard rect.width >= 2, rect.height >= 2,
              displayPointSize.width > 0, displayPointSize.height > 0 else { return }

        let scaleX = CGFloat(sourceImage.width) / displayPointSize.width
        let scaleY = CGFloat(sourceImage.height) / displayPointSize.height

        let pxMinX = max(0, min(sourceImage.width, Int((rect.minX * scaleX).rounded())))
        let pxMinY = max(0, min(sourceImage.height, Int((rect.minY * scaleY).rounded())))
        let pxMaxX = max(pxMinX, min(sourceImage.width, Int((rect.maxX * scaleX).rounded())))
        let pxMaxY = max(pxMinY, min(sourceImage.height, Int((rect.maxY * scaleY).rounded())))
        let pixelRect = CGRect(x: pxMinX, y: pxMinY, width: pxMaxX - pxMinX, height: pxMaxY - pxMinY)
        guard pixelRect.width >= 1, pixelRect.height >= 1 else { return }

        let pixelatedCG: CGImage?
        if let cache, let cached = cache.pointee[id], cached.0 == pixelRect {
            pixelatedCG = cached.1
        } else {
            pixelatedCG = makePixelatedSubimage(
                from: sourceImage,
                pixelRect: pixelRect,
                pixelBlockSize: max(8.0, mosaicScale * scaleX)
            )
            if let cache, let img = pixelatedCG {
                cache.pointee[id] = (pixelRect, img)
            }
        }

        guard let pixelatedCG else { return }

        let snappedPointRect = CGRect(
            x: CGFloat(pxMinX) / scaleX,
            y: CGFloat(pxMinY) / scaleY,
            width: CGFloat(pxMaxX - pxMinX) / scaleX,
            height: CGFloat(pxMaxY - pxMinY) / scaleY
        )

        ctx.saveGState()
        ctx.interpolationQuality = .none
        ctx.translateBy(x: snappedPointRect.minX, y: snappedPointRect.maxY)
        ctx.scaleBy(x: 1.0, y: -1.0)
        ctx.draw(pixelatedCG, in: CGRect(origin: .zero, size: snappedPointRect.size))
        ctx.restoreGState()
    }

    private func makePixelatedSubimage(
        from sourceImage: CGImage,
        pixelRect: CGRect,
        pixelBlockSize: CGFloat
    ) -> CGImage? {
        guard let subCG = sourceImage.cropping(to: pixelRect) else { return nil }
        let ciImage = CIImage(cgImage: subCG)
        let extent = ciImage.extent

        guard let filter = CIFilter(name: "CIPixellate") else { return subCG }
        filter.setValue(ciImage.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(pixelBlockSize, forKey: kCIInputScaleKey)
        filter.setValue(CIVector(x: extent.midX, y: extent.midY), forKey: kCIInputCenterKey)

        guard let output = filter.outputImage?.cropped(to: extent) else { return subCG }
        let targetCS = sourceImage.colorSpace ?? CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        return ciContext.createCGImage(output, from: extent, format: .BGRA8, colorSpace: targetCS)
    }
}
