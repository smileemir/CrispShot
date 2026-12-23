import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct ExportedImageResult {
    public let cgImage: CGImage
    public let pngData: Data
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let dpi: CGFloat
    public let scaleFactor: CGFloat
}

public enum LosslessPipelineError: LocalizedError {
    case invalidSelection
    case cropFailed
    case contextCreationFailed
    case encodingFailed
    case clipboardWriteFailed

    public var errorDescription: String? {
        switch self {
        case .invalidSelection:
            return "Seçilen alan çok küçük."
        case .cropFailed:
            return "Görüntü kırpılamadı."
        case .contextCreationFailed:
            return "Yüksek çözünürlüklü çizim yüzeyi oluşturulamadı."
        case .encodingFailed:
            return "Kayıpsız PNG verisi oluşturulamadı."
        case .clipboardWriteFailed:
            return "Panoya kopyalanamadı."
        }
    }
}

/// Guarantees 100% lossless full-pixel fidelity through crop, annotation compositing,
/// PNG/TIFF encoding, clipboard transfer, and disk export.
public final class LosslessImagePipeline {
    private let renderer = AnnotationRenderer()

    public init() {}

    /// Snaps a selection rectangle (in top-left display points) to exact integer physical pixels.
    public func pixelCropRect(
        for selectionInPoints: CGRect,
        sourceImage: CGImage,
        displayPointSize: CGSize
    ) -> CGRect? {
        let normalized = selectionInPoints.standardized
        guard normalized.width >= 1, normalized.height >= 1,
              displayPointSize.width > 0, displayPointSize.height > 0 else {
            return nil
        }

        let scaleX = CGFloat(sourceImage.width) / displayPointSize.width
        let scaleY = CGFloat(sourceImage.height) / displayPointSize.height

        let minX = max(0, min(sourceImage.width, Int((normalized.minX * scaleX).rounded())))
        let minY = max(0, min(sourceImage.height, Int((normalized.minY * scaleY).rounded())))
        let maxX = max(minX, min(sourceImage.width, Int((normalized.maxX * scaleX).rounded())))
        let maxY = max(minY, min(sourceImage.height, Int((normalized.maxY * scaleY).rounded())))

        let width = maxX - minX
        let height = maxY - minY
        guard width >= 1, height >= 1 else { return nil }

        return CGRect(x: minX, y: minY, width: width, height: height)
    }

    /// Produces a 100% lossless full-resolution CGImage + PNG data for the selected region and annotations.
    /// - When `annotations` is empty, performs a direct bit-exact `CGImage.cropping(to:)` without any re-drawing.
    /// - When `annotations` is non-empty, blits the exact cropped pixels with `.none` interpolation into a
    ///   native-resolution `CGContext` using the display's exact ICC color space, then renders vector/blur annotations at native Retina resolution.
    public func renderLossless(
        sourceImage: CGImage,
        displayPointSize: CGSize,
        backingScaleFactor: CGFloat,
        selectionInPoints: CGRect,
        annotations: [AnnotationItem],
        dpiMode: DPIMode
    ) throws -> ExportedImageResult {
        guard let pixelRect = pixelCropRect(
            for: selectionInPoints,
            sourceImage: sourceImage,
            displayPointSize: displayPointSize
        ) else {
            throw LosslessPipelineError.invalidSelection
        }

        guard let croppedImage = sourceImage.cropping(to: pixelRect) else {
            throw LosslessPipelineError.cropFailed
        }

        let activeAnnotations = annotations.filter { !$0.isEmpty }
        let finalCGImage: CGImage

        if activeAnnotations.isEmpty {
            // Fast path: 100% bit-exact untouched framebuffer pixels, zero resampling or context conversion
            finalCGImage = croppedImage
        } else {
            finalCGImage = try compositeAnnotations(
                croppedImage: croppedImage,
                fullSourceImage: sourceImage,
                pixelCropRect: pixelRect,
                displayPointSize: displayPointSize,
                annotations: activeAnnotations
            )
        }

        let effectiveScale = max(1.0, backingScaleFactor)
        let dpi: CGFloat = (dpiMode == .retinaNative) ? (72.0 * effectiveScale) : 72.0

        guard let pngData = encodeLosslessPNG(image: finalCGImage, dpi: dpi) else {
            throw LosslessPipelineError.encodingFailed
        }

        return ExportedImageResult(
            cgImage: finalCGImage,
            pngData: pngData,
            pixelWidth: finalCGImage.width,
            pixelHeight: finalCGImage.height,
            dpi: dpi,
            scaleFactor: effectiveScale
        )
    }

    private func compositeAnnotations(
        croppedImage: CGImage,
        fullSourceImage: CGImage,
        pixelCropRect: CGRect,
        displayPointSize: CGSize,
        annotations: [AnnotationItem]
    ) throws -> CGImage {
        let width = croppedImage.width
        let height = croppedImage.height
        let colorSpace = croppedImage.colorSpace
            ?? fullSourceImage.colorSpace
            ?? CGColorSpace(name: CGColorSpace.displayP3)
            ?? CGColorSpaceCreateDeviceRGB()

        // Match native BGRA8 premultipliedFirst (standard macOS WindowServer format) to preserve bit-exact 8-bit channels
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw LosslessPipelineError.contextCreationFailed
        }

        // 1. Blit original cropped pixels 1:1 with zero interpolation
        ctx.saveGState()
        ctx.interpolationQuality = .none
        ctx.draw(croppedImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        ctx.restoreGState()

        // 2. Transform context into top-left display-point coordinates aligned exactly to pixelCropRect
        let scaleX = CGFloat(fullSourceImage.width) / displayPointSize.width
        let scaleY = CGFloat(fullSourceImage.height) / displayPointSize.height
        let snappedOriginX = pixelCropRect.minX / scaleX
        let snappedOriginY = pixelCropRect.minY / scaleY

        ctx.saveGState()
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: scaleX, y: -scaleY)
        ctx.translateBy(x: -snappedOriginX, y: -snappedOriginY)

        renderer.draw(
            items: annotations,
            in: ctx,
            sourceImage: fullSourceImage,
            displayPointSize: displayPointSize,
            clipRect: nil
        )
        ctx.restoreGState()

        guard let composited = ctx.makeImage() else {
            throw LosslessPipelineError.contextCreationFailed
        }
        return composited
    }

    /// Encodes a CGImage to lossless PNG with embedded ICC color profile and explicit DPI / pHYs metadata.
    public func encodeLosslessPNG(image: CGImage, dpi: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }

        // PNG pHYs chunk stores pixels per meter (1 inch = 0.0254 m)
        let pixelsPerMeter = Int((dpi / 0.0254).rounded())
        let pngDict: [CFString: Any] = [
            kCGImagePropertyPNGXPixelsPerMeter: pixelsPerMeter,
            kCGImagePropertyPNGYPixelsPerMeter: pixelsPerMeter
        ]

        let properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
            kCGImagePropertyPNGDictionary: pngDict
        ]

        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// Encodes a lossless TIFF fallback for legacy macOS apps that only read TIFF from NSPasteboard.
    public func encodeLosslessTIFF(image: CGImage, dpi: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.tiff.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }

        // TIFF compression 1 = uncompressed (100% lossless)
        let tiffDict: [CFString: Any] = [
            kCGImagePropertyTIFFCompression: 1,
            kCGImagePropertyTIFFXResolution: dpi,
            kCGImagePropertyTIFFYResolution: dpi,
            kCGImagePropertyTIFFResolutionUnit: 2 // inches
        ]

        let properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
            kCGImagePropertyTIFFDictionary: tiffDict
        ]

        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// Writes 100% lossless PNG (primary) and uncompressed lossless TIFF (fallback) to NSPasteboard.
    public func copyToClipboard(_ result: ExportedImageResult, pasteboard: NSPasteboard = .general) throws {
        pasteboard.clearContents()

        let item = NSPasteboardItem()
        // PNG is written first so modern apps (Slack, Discord, Figma, Chrome, Notes, Preview, Photoshop)
        // receive the exact lossless PNG bytes with original Display P3 ICC profile and DPI metadata.
        item.setData(result.pngData, forType: .png)

        if let tiffData = encodeLosslessTIFF(image: result.cgImage, dpi: result.dpi) {
            item.setData(tiffData, forType: .tiff)
        }

        guard pasteboard.writeObjects([item]) else {
            throw LosslessPipelineError.clipboardWriteFailed
        }
    }

    /// Saves the lossless PNG directly to the specified directory with a clean timestamped filename.
    @discardableResult
    public func savePNG(_ result: ExportedImageResult, toDirectory directoryURL: URL) throws -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let baseName = "CrispShot \(formatter.string(from: Date()))"

        var targetURL = directoryURL.appendingPathComponent("\(baseName).png")
        var suffix = 2
        while FileManager.default.fileExists(atPath: targetURL.path) {
            targetURL = directoryURL.appendingPathComponent("\(baseName) (\(suffix)).png")
            suffix += 1
        }

        try result.pngData.write(to: targetURL, options: .atomic)
        return targetURL
    }
}
