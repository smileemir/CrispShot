import CoreGraphics
import Foundation

public struct ScrollStitchFrameOutcome {
    public enum Status: Equatable {
        case initialFrame
        case stitched(deltaPixels: Int)
        case noMovement
        case matchNotFound
        case reachedMaxHeight
    }

    public let status: Status
    public let totalPixelHeight: Int
    public let stickyTopPixels: Int
    public let stickyBottomPixels: Int
}

/// 100% lossless native-resolution pixel row stitcher for full-page scrolling captures.
///
/// Key guarantees:
/// - Operates directly on untouched 8-bit BGRA physical Retina pixels with zero scaling/resampling.
/// - Preserves the display's native ICC color space (e.g. Display P3).
/// - Automatically detects fixed/sticky top headers and sticky bottom bars so they appear ONCE
///   at the top/bottom of the final image rather than repeating on every scroll step.
/// - Ignores the rightmost scrollbar gutter during row alignment so moving scroll thumbs never break matching.
public final class ScrollStitchEngine: @unchecked Sendable {
    public let pixelWidth: Int
    public let framePixelHeight: Int
    public let colorSpace: CGColorSpace
    public let maxOutputPixelHeight: Int

    private let bytesPerRow: Int
    private var accumulatedRows: [UInt8] = []
    private var accumulatedHeight: Int = 0

    // Raw BGRA8 buffer of the last accepted anchor frame (pixelWidth * framePixelHeight * 4)
    private var lastAnchorFrame: [UInt8]?

    // Sticky footer state (held aside and appended exactly once on finalize())
    private var detectedStickyTop: Int = 0
    private var detectedStickyBottom: Int = 0
    private var hasTrimmedInitialFooter: Bool = false
    private var pendingFooterRows: [UInt8] = []

    public init(
        pixelWidth: Int,
        framePixelHeight: Int,
        colorSpace: CGColorSpace,
        maxOutputPixelHeight: Int = 32_768
    ) {
        self.pixelWidth = pixelWidth
        self.framePixelHeight = framePixelHeight
        self.colorSpace = colorSpace
        self.maxOutputPixelHeight = max(framePixelHeight * 2, maxOutputPixelHeight)
        self.bytesPerRow = pixelWidth * 4
    }

    public var currentTotalPixelHeight: Int {
        accumulatedHeight + (pendingFooterRows.count / max(1, bytesPerRow))
    }

    public var frameCountStitched: Int {
        _frameCount
    }
    private var _frameCount: Int = 0

    /// Accepts a captured native-resolution CGImage frame (must match `pixelWidth x framePixelHeight`).
    public func appendFrame(_ image: CGImage) -> ScrollStitchFrameOutcome {
        guard image.width == pixelWidth, image.height == framePixelHeight else {
            return ScrollStitchFrameOutcome(
                status: .matchNotFound,
                totalPixelHeight: currentTotalPixelHeight,
                stickyTopPixels: detectedStickyTop,
                stickyBottomPixels: detectedStickyBottom
            )
        }
        let raw = Self.extractBGRA8(from: image, colorSpace: colorSpace)
        return appendBGRA8Frame(raw)
    }

    /// Accepts a raw BGRA8 (byteOrder32Little | premultipliedFirst) pixel buffer of exact size `pixelWidth * framePixelHeight * 4`.
    public func appendBGRA8Frame(_ frameBytes: [UInt8]) -> ScrollStitchFrameOutcome {
        let expectedCount = bytesPerRow * framePixelHeight
        guard frameBytes.count == expectedCount else {
            return ScrollStitchFrameOutcome(
                status: .matchNotFound,
                totalPixelHeight: currentTotalPixelHeight,
                stickyTopPixels: detectedStickyTop,
                stickyBottomPixels: detectedStickyBottom
            )
        }

        // First frame initializes the stitched canvas directly (100% untouched pixels)
        guard let prev = lastAnchorFrame else {
            accumulatedRows = frameBytes
            accumulatedHeight = framePixelHeight
            lastAnchorFrame = frameBytes
            _frameCount = 1
            return ScrollStitchFrameOutcome(
                status: .initialFrame,
                totalPixelHeight: currentTotalPixelHeight,
                stickyTopPixels: 0,
                stickyBottomPixels: 0
            )
        }

        if currentTotalPixelHeight >= maxOutputPixelHeight {
            return ScrollStitchFrameOutcome(
                status: .reachedMaxHeight,
                totalPixelHeight: currentTotalPixelHeight,
                stickyTopPixels: detectedStickyTop,
                stickyBottomPixels: detectedStickyBottom
            )
        }

        // Exclude rightmost scrollbar gutter (up to 36px) and tiny outer edges from comparisons
        let xStart = min(pixelWidth / 8, 12)
        let xEnd = max(xStart + 16, pixelWidth - min(pixelWidth / 6, 38))

        // 1. Check if the central viewport barely moved at all (end of page or waiting for scroll)
        let checkTop = framePixelHeight / 5
        let checkBottom = framePixelHeight - (framePixelHeight / 6)
        let staticMAD = averageZoneMAD(
            a: prev,
            b: frameBytes,
            yStart: checkTop,
            yEnd: checkBottom,
            xStart: xStart,
            xEnd: xEnd,
            rowStep: 6,
            colStep: 8
        )
        if staticMAD < 0.75 {
            return ScrollStitchFrameOutcome(
                status: .noMovement,
                totalPixelHeight: currentTotalPixelHeight,
                stickyTopPixels: detectedStickyTop,
                stickyBottomPixels: detectedStickyBottom
            )
        }

        // 2. Find exact downward scroll displacement `dy` (pixels) by matching high-entropy scrolling strips
        guard let dy = findScrollDelta(prev: prev, curr: frameBytes, xStart: xStart, xEnd: xEnd) else {
            return ScrollStitchFrameOutcome(
                status: .matchNotFound,
                totalPixelHeight: currentTotalPixelHeight,
                stickyTopPixels: detectedStickyTop,
                stickyBottomPixels: detectedStickyBottom
            )
        }

        guard dy >= 6 else {
            return ScrollStitchFrameOutcome(
                status: .noMovement,
                totalPixelHeight: currentTotalPixelHeight,
                stickyTopPixels: detectedStickyTop,
                stickyBottomPixels: detectedStickyBottom
            )
        }

        // 3. Refine sticky top header & sticky bottom footer boundaries using the verified `dy`
        let frameStickyTop = detectStickyTop(prev: prev, curr: frameBytes, dy: dy, xStart: xStart, xEnd: xEnd)
        let frameStickyBottom = detectStickyBottom(prev: prev, curr: frameBytes, dy: dy, xStart: xStart, xEnd: xEnd)

        if frameStickyTop > detectedStickyTop {
            detectedStickyTop = frameStickyTop
        }

        // Handle sticky footer cleanly so it appears ONCE at the very bottom of the finalized image
        let effectiveStickyBottom: Int
        if !hasTrimmedInitialFooter {
            if frameStickyBottom > 0 && frameStickyBottom < framePixelHeight / 3 {
                detectedStickyBottom = frameStickyBottom
                // Trim the initial frame's sticky footer rows out of the scrolling body and hold them aside
                let trimBytes = detectedStickyBottom * bytesPerRow
                if accumulatedRows.count > trimBytes {
                    accumulatedRows.removeLast(trimBytes)
                    accumulatedHeight -= detectedStickyBottom
                }
                hasTrimmedInitialFooter = true
            }
            effectiveStickyBottom = detectedStickyBottom
        } else {
            effectiveStickyBottom = detectedStickyBottom
        }

        if effectiveStickyBottom > 0 {
            let footerStartRow = framePixelHeight - effectiveStickyBottom
            pendingFooterRows = Array(frameBytes[(footerStartRow * bytesPerRow)..<(framePixelHeight * bytesPerRow)])
        }

        // 4. Append strictly the newly revealed scrolling rows from `curr`:
        //    [scrollBottom - dy ..< scrollBottom] where scrollBottom = framePixelHeight - effectiveStickyBottom
        let scrollBottom = framePixelHeight - effectiveStickyBottom
        let clampedDy = min(dy, max(0, scrollBottom - detectedStickyTop))
        guard clampedDy > 0 else {
            return ScrollStitchFrameOutcome(
                status: .noMovement,
                totalPixelHeight: currentTotalPixelHeight,
                stickyTopPixels: detectedStickyTop,
                stickyBottomPixels: detectedStickyBottom
            )
        }

        let remainingCapacity = max(0, maxOutputPixelHeight - currentTotalPixelHeight)
        let rowsToAppend = min(clampedDy, remainingCapacity)
        guard rowsToAppend > 0 else {
            return ScrollStitchFrameOutcome(
                status: .reachedMaxHeight,
                totalPixelHeight: currentTotalPixelHeight,
                stickyTopPixels: detectedStickyTop,
                stickyBottomPixels: detectedStickyBottom
            )
        }

        let appendStartRow = scrollBottom - clampedDy
        let appendEndRow = appendStartRow + rowsToAppend
        accumulatedRows.append(contentsOf: frameBytes[(appendStartRow * bytesPerRow)..<(appendEndRow * bytesPerRow)])
        accumulatedHeight += rowsToAppend

        lastAnchorFrame = frameBytes
        _frameCount += 1

        let hitCap = currentTotalPixelHeight >= maxOutputPixelHeight
        return ScrollStitchFrameOutcome(
            status: hitCap ? .reachedMaxHeight : .stitched(deltaPixels: rowsToAppend),
            totalPixelHeight: currentTotalPixelHeight,
            stickyTopPixels: detectedStickyTop,
            stickyBottomPixels: detectedStickyBottom
        )
    }

    /// Produces a single 100% lossless full-resolution CGImage (Display P3 / native ICC) of the entire stitched page.
    public func finalizeImage() -> CGImage? {
        guard accumulatedHeight > 0 else { return nil }

        var finalBytes = accumulatedRows
        var finalHeight = accumulatedHeight

        if !pendingFooterRows.isEmpty {
            finalBytes.append(contentsOf: pendingFooterRows)
            finalHeight += pendingFooterRows.count / bytesPerRow
        }

        let data = Data(finalBytes)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let bitmapInfo = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)

        return CGImage(
            width: pixelWidth,
            height: finalHeight,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    /// Generates a fast lightweight thumbnail preview of the current stitched strip for the live HUD.
    public func makeLivePreviewThumbnail(maxHeight: Int = 260) -> CGImage? {
        guard let full = finalizeImage() else { return nil }
        let scale = min(1.0, CGFloat(maxHeight) / CGFloat(max(1, full.height)))
        let thumbW = max(24, min(140, Int((CGFloat(full.width) * scale).rounded())))
        let thumbH = max(24, Int((CGFloat(full.height) * (CGFloat(thumbW) / CGFloat(full.width))).rounded()))
        let clampedH = min(maxHeight, thumbH)

        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: thumbW,
            height: clampedH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return full
        }
        ctx.interpolationQuality = .medium
        ctx.draw(full, in: CGRect(x: 0, y: 0, width: thumbW, height: clampedH))
        return ctx.makeImage()
    }

    // MARK: - Two-Stage High-Entropy Strip Alignment

    private func findScrollDelta(prev: [UInt8], curr: [UInt8], xStart: Int, xEnd: Int) -> Int? {
        // 1. Fast preliminary static top/bottom scan skips BOTH sticky headers/footers AND blank top margins
        let maxScanTop = Int(Double(framePixelHeight) * 0.42)
        var prelimTop = detectedStickyTop
        while prelimTop < maxScanTop {
            let mad = rowMAD(prev: prev, curr: curr, yPrev: prelimTop, yCurr: prelimTop, xStart: xStart, xEnd: xEnd, colStep: 6)
            if mad < 2.2 {
                prelimTop += 1
            } else {
                break
            }
        }

        let maxScanBottom = Int(Double(framePixelHeight) * 0.30)
        var prelimBottom = detectedStickyBottom
        while prelimBottom < maxScanBottom {
            let y = framePixelHeight - 1 - prelimBottom
            let mad = rowMAD(prev: prev, curr: curr, yPrev: y, yCurr: y, xStart: xStart, xEnd: xEnd, colStep: 6)
            if mad < 2.2 {
                prelimBottom += 1
            } else {
                break
            }
        }

        let safeTop = min(framePixelHeight - 64, prelimTop + 4)
        let safeBottom = max(safeTop + 48, framePixelHeight - prelimBottom - 4)
        let bodyH = safeBottom - safeTop
        guard bodyH >= 48 else { return nil }

        let bandH = min(72, max(24, bodyH / 5))

        // Always pick the reference strip in the UPPER 25% of the active scrolling body so we can match
        // large scroll displacements (up to ~75% of the visible scrolling viewport in one step!).
        let searchZoneEnd = min(safeBottom - bandH - 12, safeTop + max(16, bodyH / 4))
        var bestBandY = safeTop
        var bestEntropy: Double = -1

        var y = safeTop
        while y <= searchZoneEnd {
            let e = bandEntropy(bytes: curr, yStart: y, height: bandH, xStart: xStart, xEnd: xEnd)
            if e > bestEntropy {
                bestEntropy = e
                bestBandY = y
            }
            y += max(8, bandH / 4)
        }

        // Secondary verification strip right below bestBandY when space permits
        let secondBandY: Int? = (bestBandY + bandH + 16 <= safeBottom - bandH)
            ? (bestBandY + bandH + 12)
            : nil

        let maxDy = safeBottom - bestBandY - bandH
        guard maxDy >= 8 else { return nil }

        // Stage 1: Coarse search (step = 4 px, sparse columns)
        var candidates: [(dy: Int, score: Double)] = []
        candidates.reserveCapacity(maxDy / 4 + 2)

        var dy = 6
        while dy <= maxDy {
            let mad = stripMAD(
                prev: prev,
                curr: curr,
                currBandY: bestBandY,
                prevBandY: bestBandY + dy,
                bandH: bandH,
                xStart: xStart,
                xEnd: xEnd,
                rowStep: 3,
                colStep: 8
            )
            candidates.append((dy, mad))
            dy += 4
        }

        candidates.sort { $0.score < $1.score }
        let topSeeds = candidates.prefix(6)

        // Stage 2: Exact 1px refinement around the top coarse seeds using dense sampling + secondary verification strip
        var bestDy: Int?
        var bestScore = Double.greatestFiniteMagnitude
        var evaluated = Set<Int>()

        for seed in topSeeds {
            let lo = max(4, seed.dy - 4)
            let hi = min(maxDy, seed.dy + 4)
            for testDy in lo...hi where !evaluated.contains(testDy) {
                evaluated.insert(testDy)
                var score = stripMAD(
                    prev: prev,
                    curr: curr,
                    currBandY: bestBandY,
                    prevBandY: bestBandY + testDy,
                    bandH: bandH,
                    xStart: xStart,
                    xEnd: xEnd,
                    rowStep: 2,
                    colStep: 4
                )
                if let secY = secondBandY, secY + testDy + bandH <= safeBottom {
                    let secMAD = stripMAD(
                        prev: prev,
                        curr: curr,
                        currBandY: secY,
                        prevBandY: secY + testDy,
                        bandH: bandH,
                        xStart: xStart,
                        xEnd: xEnd,
                        rowStep: 3,
                        colStep: 6
                    )
                    score = score * 0.65 + secMAD * 0.35
                }
                if score < bestScore {
                    bestScore = score
                    bestDy = testDy
                }
            }
        }

        // Reject completely unrelated frames (e.g., user jumped 300% or switched tabs)
        guard let matchedDy = bestDy, bestScore < 14.0 else {
            return nil
        }
        return matchedDy
    }

    private func detectStickyTop(prev: [UInt8], curr: [UInt8], dy: Int, xStart: Int, xEnd: Int) -> Int {
        let maxHeader = min(Int(Double(framePixelHeight) * 0.35), framePixelHeight - dy - 24)
        guard maxHeader > 0 else { return 0 }

        var lastStaticRow = -1
        var sawMovingRow = false

        for y in 0..<maxHeader {
            let madSame = rowMAD(prev: prev, curr: curr, yPrev: y, yCurr: y, xStart: xStart, xEnd: xEnd, colStep: 6)
            if madSame < 2.2 {
                // Only count as sticky if this row does NOT also identically match the shifted scrolled row
                // (avoids mistaking a solid blank white page top margin for a sticky header)
                let madShifted = rowMAD(prev: prev, curr: curr, yPrev: y + dy, yCurr: y, xStart: xStart, xEnd: xEnd, colStep: 6)
                let hasTexture = rowHorizontalVariance(bytes: curr, y: y, xStart: xStart, xEnd: xEnd) > 2.0
                if madShifted > 3.5 || hasTexture {
                    lastStaticRow = y
                }
            } else {
                // Allow tiny 2px anti-aliasing border transition inside a header before stopping
                if sawMovingRow { break }
                sawMovingRow = true
            }
        }

        return lastStaticRow >= 4 ? (lastStaticRow + 1) : 0
    }

    private func detectStickyBottom(prev: [UInt8], curr: [UInt8], dy: Int, xStart: Int, xEnd: Int) -> Int {
        let maxFooter = min(Int(Double(framePixelHeight) * 0.25), framePixelHeight - dy - 24)
        guard maxFooter > 0 else { return 0 }

        var stickyCount = 0
        var lastConfirmedFooterCount = 0

        for offset in 0..<maxFooter {
            let y = framePixelHeight - 1 - offset
            guard y - dy >= 0 else { break }
            let madSame = rowMAD(prev: prev, curr: curr, yPrev: y, yCurr: y, xStart: xStart, xEnd: xEnd, colStep: 6)
            if madSame < 2.2 {
                stickyCount += 1
                let madShifted = rowMAD(prev: prev, curr: curr, yPrev: y - dy, yCurr: y, xStart: xStart, xEnd: xEnd, colStep: 6)
                let hasTexture = rowHorizontalVariance(bytes: curr, y: y, xStart: xStart, xEnd: xEnd) > 2.0
                if madShifted > 3.5 || hasTexture {
                    lastConfirmedFooterCount = stickyCount
                }
            } else {
                break
            }
        }

        return lastConfirmedFooterCount >= 6 ? lastConfirmedFooterCount : 0
    }

    // MARK: - Fast Pixel Comparison Helpers

    private func bandEntropy(bytes: [UInt8], yStart: Int, height: Int, xStart: Int, xEnd: Int) -> Double {
        var totalDiff: Int = 0
        var count: Int = 0
        var y = yStart
        let yEnd = min(framePixelHeight - 2, yStart + height)
        while y < yEnd {
            let rowOff = y * bytesPerRow
            let nextRowOff = (y + 2) * bytesPerRow
            var x = xStart
            while x < xEnd - 4 {
                let idx = rowOff + x * 4
                let rightIdx = idx + 16
                let downIdx = nextRowOff + x * 4
                totalDiff += abs(Int(bytes[idx]) - Int(bytes[rightIdx]))
                totalDiff += abs(Int(bytes[idx + 1]) - Int(bytes[rightIdx + 1]))
                totalDiff += abs(Int(bytes[idx + 2]) - Int(bytes[rightIdx + 2]))
                totalDiff += abs(Int(bytes[idx]) - Int(bytes[downIdx]))
                totalDiff += abs(Int(bytes[idx + 1]) - Int(bytes[downIdx + 1]))
                totalDiff += abs(Int(bytes[idx + 2]) - Int(bytes[downIdx + 2]))
                count += 6
                x += 8
            }
            y += 4
        }
        return count > 0 ? Double(totalDiff) / Double(count) : 0
    }

    private func rowHorizontalVariance(bytes: [UInt8], y: Int, xStart: Int, xEnd: Int) -> Double {
        let rowOff = y * bytesPerRow
        var total: Int = 0
        var count: Int = 0
        var x = xStart
        while x < xEnd - 6 {
            let i0 = rowOff + x * 4
            let i1 = i0 + 24
            total += abs(Int(bytes[i0]) - Int(bytes[i1]))
            total += abs(Int(bytes[i0 + 1]) - Int(bytes[i1 + 1]))
            total += abs(Int(bytes[i0 + 2]) - Int(bytes[i1 + 2]))
            count += 3
            x += 8
        }
        return count > 0 ? Double(total) / Double(count) : 0
    }

    private func rowMAD(
        prev: [UInt8],
        curr: [UInt8],
        yPrev: Int,
        yCurr: Int,
        xStart: Int,
        xEnd: Int,
        colStep: Int
    ) -> Double {
        let offP = yPrev * bytesPerRow
        let offC = yCurr * bytesPerRow
        var sum: Int = 0
        var count: Int = 0
        var x = xStart
        while x < xEnd {
            let pIdx = offP + x * 4
            let cIdx = offC + x * 4
            sum += abs(Int(prev[pIdx]) - Int(curr[cIdx]))
            sum += abs(Int(prev[pIdx + 1]) - Int(curr[cIdx + 1]))
            sum += abs(Int(prev[pIdx + 2]) - Int(curr[cIdx + 2]))
            count += 3
            x += colStep
        }
        return count > 0 ? Double(sum) / Double(count) : 0
    }

    private func stripMAD(
        prev: [UInt8],
        curr: [UInt8],
        currBandY: Int,
        prevBandY: Int,
        bandH: Int,
        xStart: Int,
        xEnd: Int,
        rowStep: Int,
        colStep: Int
    ) -> Double {
        var sum: Int = 0
        var count: Int = 0
        var r = 0
        while r < bandH {
            let offP = (prevBandY + r) * bytesPerRow
            let offC = (currBandY + r) * bytesPerRow
            var x = xStart
            while x < xEnd {
                let pIdx = offP + x * 4
                let cIdx = offC + x * 4
                sum += abs(Int(prev[pIdx]) - Int(curr[cIdx]))
                sum += abs(Int(prev[pIdx + 1]) - Int(curr[cIdx + 1]))
                sum += abs(Int(prev[pIdx + 2]) - Int(curr[cIdx + 2]))
                count += 3
                x += colStep
            }
            r += rowStep
        }
        return count > 0 ? Double(sum) / Double(count) : 255.0
    }

    private func averageZoneMAD(
        a: [UInt8],
        b: [UInt8],
        yStart: Int,
        yEnd: Int,
        xStart: Int,
        xEnd: Int,
        rowStep: Int,
        colStep: Int
    ) -> Double {
        var sum: Int = 0
        var count: Int = 0
        var y = max(0, yStart)
        let lim = min(framePixelHeight, yEnd)
        while y < lim {
            let off = y * bytesPerRow
            var x = xStart
            while x < xEnd {
                let idx = off + x * 4
                sum += abs(Int(a[idx]) - Int(b[idx]))
                sum += abs(Int(a[idx + 1]) - Int(b[idx + 1]))
                sum += abs(Int(a[idx + 2]) - Int(b[idx + 2]))
                count += 3
                x += colStep
            }
            y += rowStep
        }
        return count > 0 ? Double(sum) / Double(count) : 0
    }

    public static func extractBGRA8(from image: CGImage, colorSpace: CGColorSpace) -> [UInt8] {
        let w = image.width
        let h = image.height
        let bpr = w * 4
        var buffer = [UInt8](repeating: 0, count: bpr * h)
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(
            data: &buffer,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: bpr,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return buffer
        }
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buffer
    }
}
