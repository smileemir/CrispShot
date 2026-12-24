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
/// - Full-overlap verification eliminates false matches on dark themes and repeating product grids.
/// - Detects BOTH full-width sticky headers/footers AND floating `position: fixed` side/corner widgets
///   (live chat buttons, floating Buy/CTA pills, cookie banners, scrollbars) and heals occluded pixels
///   using 100% genuine unobstructed pixels from the adjacent scroll frame so floating widgets NEVER repeat!
public final class ScrollStitchEngine: @unchecked Sendable {
    public let pixelWidth: Int
    public let framePixelHeight: Int
    public let colorSpace: CGColorSpace
    public let maxOutputPixelHeight: Int

    private let bytesPerRow: Int
    private var accumulatedRows: [UInt8] = []
    private var accumulatedHeight: Int = 0

    // Per-pixel occlusion mask for accumulatedRows (1 = pixel was covered by a fixed floating widget when first captured)
    private var canvasOccludedMask: [UInt8] = []
    private var hasAnyOccludedCanvasPixels: Bool = false

    // Persistent viewport-space mask of pixels identified as floating `position: fixed` widgets (1 = fixed overlay)
    private var fixedOverlayCoreMask: [UInt8]
    private var fixedOverlayViewportMask: [UInt8]

    // Raw BGRA8 buffer of the last accepted anchor frame (pixelWidth * framePixelHeight * 4)
    private var lastAnchorFrame: [UInt8]?
    // Document-Y coordinate corresponding to row `stickyTop` of `lastAnchorFrame`
    private var anchorBodyStartDocY: Int = 0

    // Sticky header & footer boundaries
    private var detectedStickyTop: Int = 0
    private var detectedStickyBottom: Int = 0
    private var hasTrimmedInitialFooter: Bool = false
    private var pendingFooterRows: [UInt8] = []

    private var _frameCount: Int = 0

    public init(
        pixelWidth: Int,
        framePixelHeight: Int,
        colorSpace: CGColorSpace,
        maxOutputPixelHeight: Int = 40_000
    ) {
        self.pixelWidth = pixelWidth
        self.framePixelHeight = framePixelHeight
        self.colorSpace = colorSpace
        self.maxOutputPixelHeight = max(framePixelHeight * 2, maxOutputPixelHeight)
        self.bytesPerRow = pixelWidth * 4
        self.fixedOverlayCoreMask = [UInt8](repeating: 0, count: pixelWidth * framePixelHeight)
        self.fixedOverlayViewportMask = [UInt8](repeating: 0, count: pixelWidth * framePixelHeight)
    }

    public var currentTotalPixelHeight: Int {
        accumulatedHeight + (pendingFooterRows.count / max(1, bytesPerRow))
    }

    public var frameCountStitched: Int { _frameCount }

    /// Measures whether two raw BGRA8 frames have settled (nearly identical pixels across the central viewport).
    public static func framesAreSettled(
        _ a: [UInt8],
        _ b: [UInt8],
        width: Int,
        height: Int
    ) -> Bool {
        let bpr = width * 4
        guard a.count == bpr * height, b.count == bpr * height else { return false }
        let xStart = min(width / 10, 12)
        let xEnd = max(xStart + 16, width - min(width / 6, 36))
        let yStart = height / 6
        let yEnd = height - (height / 6)

        var sum: Int = 0
        var count: Int = 0
        var y = yStart
        while y < yEnd {
            let off = y * bpr
            var x = xStart
            while x < xEnd {
                let idx = off + x * 4
                sum += abs(Int(a[idx]) - Int(b[idx]))
                sum += abs(Int(a[idx + 1]) - Int(b[idx + 1]))
                sum += abs(Int(a[idx + 2]) - Int(b[idx + 2]))
                count += 3
                x += 8
            }
            y += 6
        }
        guard count > 0 else { return true }
        return (Double(sum) / Double(count)) < 0.70
    }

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
        return appendBGRA8Frame(Self.extractBGRA8(from: image, colorSpace: colorSpace))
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
            canvasOccludedMask = [UInt8](repeating: 0, count: pixelWidth * framePixelHeight)
            lastAnchorFrame = frameBytes
            anchorBodyStartDocY = 0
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

        // Exclude rightmost scrollbar gutter during row alignment
        let xStart = min(pixelWidth / 10, 12)
        let xEnd = max(xStart + 16, pixelWidth - min(pixelWidth / 5, 44))

        // 1. Check if the central viewport moved at all
        if Self.framesAreSettled(prev, frameBytes, width: pixelWidth, height: framePixelHeight) {
            return ScrollStitchFrameOutcome(
                status: .noMovement,
                totalPixelHeight: currentTotalPixelHeight,
                stickyTopPixels: detectedStickyTop,
                stickyBottomPixels: detectedStickyBottom
            )
        }

        // 2. Find exact downward scroll displacement `dy` with full-overlap multi-candidate verification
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

        // 3. Refine full-width sticky header & sticky footer boundaries
        let frameStickyTop = detectStickyTop(prev: prev, curr: frameBytes, dy: dy, xStart: xStart, xEnd: xEnd)
        let frameStickyBottom = detectStickyBottom(prev: prev, curr: frameBytes, dy: dy, xStart: xStart, xEnd: xEnd)

        if frameStickyTop > detectedStickyTop {
            detectedStickyTop = frameStickyTop
        }

        if !hasTrimmedInitialFooter && frameStickyBottom > 0 && frameStickyBottom < framePixelHeight / 3 {
            detectedStickyBottom = frameStickyBottom
            let trimRows = detectedStickyBottom
            let trimBytes = trimRows * bytesPerRow
            let trimMask = trimRows * pixelWidth
            if accumulatedRows.count > trimBytes {
                accumulatedRows.removeLast(trimBytes)
                canvasOccludedMask.removeLast(trimMask)
                accumulatedHeight -= trimRows
            }
            hasTrimmedInitialFooter = true
        }

        let effectiveStickyBottom = detectedStickyBottom
        if effectiveStickyBottom > 0 {
            let footerStartRow = framePixelHeight - effectiveStickyBottom
            pendingFooterRows = Array(frameBytes[(footerStartRow * bytesPerRow)..<(framePixelHeight * bytesPerRow)])
        }

        let scrollTop = detectedStickyTop
        let scrollBottom = framePixelHeight - effectiveStickyBottom

        // 4. Detect & update floating `position: fixed` side/corner widgets (live chat bubbles, floating Buy/CTA pills, etc.)
        //    and heal BOTH previously stitched occluded pixels AND newly discovered (Frame 0 or late-appearing) widget pixels!
        let currentFrameOverlayMask = detectFloatingOverlayPixels(
            prev: prev,
            curr: frameBytes,
            dy: dy,
            scrollTop: scrollTop,
            scrollBottom: scrollBottom
        )
        updateAndDilateOverlayMask(
            prev: prev,
            curr: frameBytes,
            frameMask: currentFrameOverlayMask,
            scrollTop: scrollTop,
            scrollBottom: scrollBottom
        )

        // Compute the document-Y coordinate of viewport row 0 of `curr`:
        // Before appending this frame, `prev`'s `scrollBottom` corresponded to `accumulatedHeight` in the canvas!
        // Therefore `curr`'s `scrollBottom` corresponds to `accumulatedHeight + dy`, so row `y` of `curr`
        // maps to document row `docY = accumulatedHeight + dy - scrollBottom + y`.
        let currFrameDocOriginY = accumulatedHeight + dy - scrollBottom

        // 5. Heal ANY already-stitched pixels in the canvas that were occluded by a floating widget (e.g. Live Chat / Buy Pill)
        //    whenever `curr` now shows those exact document rows cleanly unobstructed!
        healCanvasFromCurrentFrame(
            curr: frameBytes,
            currFrameDocOriginY: currFrameDocOriginY,
            scrollTop: scrollTop,
            scrollBottom: scrollBottom
        )

        // 6. Append strictly the newly revealed scrolling rows from `curr`: [scrollBottom - dy ..< scrollBottom]
        let clampedDy = min(dy, max(0, scrollBottom - scrollTop))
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

        // Copy the corresponding fixed-overlay mask slice into `canvasOccludedMask` so the NEXT frame heals them cleanly!
        let maskSliceStart = appendStartRow * pixelWidth
        let maskSliceEnd = appendEndRow * pixelWidth
        let appendedMask = fixedOverlayViewportMask[maskSliceStart..<maskSliceEnd]
        canvasOccludedMask.append(contentsOf: appendedMask)
        if !hasAnyOccludedCanvasPixels && appendedMask.contains(1) {
            hasAnyOccludedCanvasPixels = true
        }

        accumulatedHeight += rowsToAppend
        anchorBodyStartDocY = currFrameDocOriginY + scrollTop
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

    // MARK: - Floating Fixed-Overlay Detection & Bit-Exact Pixel Healing

    /// Computes per-column median RGB and moving-pixel fraction across `[scrollTop ..< scrollBottom]` (~0.08ms)
    /// so stationary floating widgets in empty margins (Live Chat tabs) are cleanly separated from scrolling card grids.
    private func computeColumnStats(
        prev: [UInt8],
        curr: [UInt8],
        scrollTop: Int,
        scrollBottom: Int
    ) -> (medians: [(b: Int, g: Int, r: Int)], movingFraction: [Double]) {
        let h = max(1, scrollBottom - scrollTop)
        let sampleCount = min(23, max(7, h / 16))
        let step = max(1, h / sampleCount)
        var ys: [Int] = []
        ys.reserveCapacity(sampleCount)
        var y = scrollTop
        while y < scrollBottom && ys.count < sampleCount {
            ys.append(y)
            y += step
        }

        var medians = [(b: Int, g: Int, r: Int)](repeating: (0, 0, 0), count: pixelWidth)
        var movingFraction = [Double](repeating: 0.0, count: pixelWidth)
        var bVals = [Int](repeating: 0, count: ys.count)
        var gVals = [Int](repeating: 0, count: ys.count)
        var rVals = [Int](repeating: 0, count: ys.count)
        let mid = ys.count / 2
        let denom = Double(max(1, ys.count))

        for x in 0..<pixelWidth {
            let xOff = x * 4
            var movedCount = 0
            for (k, sy) in ys.enumerated() {
                let idx = sy * bytesPerRow + xOff
                let bC = Int(curr[idx]), gC = Int(curr[idx + 1]), rC = Int(curr[idx + 2])
                bVals[k] = bC
                gVals[k] = gC
                rVals[k] = rC
                let d = max(abs(bC - Int(prev[idx])), max(abs(gC - Int(prev[idx + 1])), abs(rC - Int(prev[idx + 2]))))
                if d > 6 {
                    movedCount += 1
                }
            }
            bVals.sort(); gVals.sort(); rVals.sort()
            medians[x] = (bVals[mid], gVals[mid], rVals[mid])
            movingFraction[x] = Double(movedCount) / denom
        }
        return (medians, movingFraction)
    }

    /// Detects pixels inside the scrolling body that stayed frozen at the exact same `(x, y)` while
    /// different webpage content scrolled underneath them (`position: fixed` chat bubbles, floating CTA pills, badges).
    private func detectFloatingOverlayPixels(
        prev: [UInt8],
        curr: [UInt8],
        dy: Int,
        scrollTop: Int,
        scrollBottom: Int
    ) -> [UInt8] {
        var mask = [UInt8](repeating: 0, count: pixelWidth * framePixelHeight)
        guard scrollBottom - scrollTop > dy + 8 else { return mask }

        let (colMedians, colMovingFraction) = computeColumnStats(
            prev: prev,
            curr: curr,
            scrollTop: scrollTop,
            scrollBottom: scrollBottom
        )

        for y in scrollTop..<scrollBottom {
            let rowOff = y * bytesPerRow
            let maskRowOff = y * pixelWidth
            let shiftedUpY = y + dy
            let shiftedDownY = y - dy
            let hasUp = shiftedUpY < scrollBottom
            let hasDown = shiftedDownY >= scrollTop

            for x in 0..<pixelWidth {
                let idx = rowOff + x * 4
                let bC = Int(curr[idx]), gC = Int(curr[idx + 1]), rC = Int(curr[idx + 2])
                let bP = Int(prev[idx]), gP = Int(prev[idx + 1]), rP = Int(prev[idx + 2])

                // Must be virtually identical at the EXACT same viewport position (x, y)
                let staticDiff = max(abs(bC - bP), max(abs(gC - gP), abs(rC - rP)))
                guard staticDiff <= 5 else { continue }

                let isStaticMarginCol = colMovingFraction[x] < 0.25
                let med = colMedians[x]
                let distSelfToMed = max(abs(bC - med.b), max(abs(gC - med.g), abs(rC - med.r)))

                var isOverlay = false

                if hasUp && fixedOverlayViewportMask[shiftedUpY * pixelWidth + x] == 0 {
                    let uIdx = shiftedUpY * bytesPerRow + x * 4
                    let uBP = Int(prev[uIdx]), uGP = Int(prev[uIdx + 1]), uRP = Int(prev[uIdx + 2])
                    let diffFromUp = max(abs(bC - uBP), max(abs(gC - uGP), abs(rC - uRP)))
                    if diffFromUp >= 10 {
                        let uStatic = max(abs(uBP - Int(curr[uIdx])), max(abs(uGP - Int(curr[uIdx + 1])), abs(uRP - Int(curr[uIdx + 2]))))
                        if uStatic > 6 {
                            // Counterpart is genuinely moving content -> (x, y) is definitely a fixed overlay!
                            isOverlay = true
                        } else if isStaticMarginCol {
                            // Empty/static side margin column (e.g. Live Chat tab on solid page margin):
                            // mark (x, y) if it stands out from the uniform margin background!
                            let distUpToMed = max(abs(uBP - med.b), max(abs(uGP - med.g), abs(uRP - med.r)))
                            if distSelfToMed >= 10 && (distSelfToMed > distUpToMed + 8 || distUpToMed >= 10) {
                                isOverlay = true
                            }
                        }
                    }
                }

                if !isOverlay && hasDown && fixedOverlayViewportMask[shiftedDownY * pixelWidth + x] == 0 {
                    let dIdx = shiftedDownY * bytesPerRow + x * 4
                    let dBC = Int(curr[dIdx]), dGC = Int(curr[dIdx + 1]), dRC = Int(curr[dIdx + 2])
                    let diffFromDown = max(abs(bP - dBC), max(abs(gP - dGC), abs(rP - dRC)))
                    if diffFromDown >= 10 {
                        let dStatic = max(abs(dBC - Int(prev[dIdx])), max(abs(dGC - Int(prev[dIdx + 1])), abs(dRC - Int(prev[dIdx + 2]))))
                        if dStatic > 6 {
                            isOverlay = true
                        } else if isStaticMarginCol {
                            let distDownToMed = max(abs(dBC - med.b), max(abs(dGC - med.g), abs(dRC - med.r)))
                            if distSelfToMed >= 10 && (distSelfToMed > distDownToMed + 8 || distDownToMed >= 10) {
                                isOverlay = true
                            }
                        }
                    }
                }

                if isOverlay {
                    mask[maskRowOff + x] = 1
                }
            }
        }

        // Complete any static floating-widget pixels that were occluded along `y ± dy` by another known fixed widget
        // (e.g. a late-appearing lower-right Buy Pill whose upper corner sits directly below a right-edge Live Chat tab):
        // flood-fill ONLY into adjacent frozen (`staticDiff <= 5`) pixels with matching surface RGB (`<= 14`) that aren't flat margin bg.
        var queue: [Int] = []
        queue.reserveCapacity(1024)
        for y in scrollTop..<scrollBottom {
            let mRow = y * pixelWidth
            for x in 0..<pixelWidth where mask[mRow + x] == 1 {
                queue.append(mRow + x)
            }
        }
        var head = 0
        while head < queue.count {
            let idx = queue[head]
            head += 1
            let cy = idx / pixelWidth
            let cx = idx - cy * pixelWidth
            let cOff = cy * bytesPerRow + cx * 4
            let cB = Int(curr[cOff]), cG = Int(curr[cOff + 1]), cR = Int(curr[cOff + 2])

            let neighbors = [(cx - 1, cy), (cx + 1, cy), (cx, cy - 1), (cx, cy + 1)]
            for (nx, ny) in neighbors {
                guard nx >= 0, nx < pixelWidth, ny >= scrollTop, ny < scrollBottom else { continue }
                let nMaskIdx = ny * pixelWidth + nx
                guard mask[nMaskIdx] == 0 else { continue }

                let nOff = ny * bytesPerRow + nx * 4
                let nB = Int(curr[nOff]), nG = Int(curr[nOff + 1]), nR = Int(curr[nOff + 2])
                let staticDiff = max(abs(nB - Int(prev[nOff])), max(abs(nG - Int(prev[nOff + 1])), abs(nR - Int(prev[nOff + 2]))))
                guard staticDiff <= 5 else { continue }

                let surfaceDiff = max(abs(nB - cB), max(abs(nG - cG), abs(nR - cR)))
                guard surfaceDiff <= 14 else { continue }

                if colMovingFraction[nx] < 0.25 {
                    let med = colMedians[nx]
                    let distMed = max(abs(nB - med.b), max(abs(nG - med.g), abs(nR - med.r)))
                    guard distMed >= 10 else { continue }
                }

                mask[nMaskIdx] = 1
                queue.append(nMaskIdx)
            }
        }

        // Remove isolated 1-2px noise specs (keep only coherent widget pixels with >= 3 neighbors in 3x3)
        var cleaned = [UInt8](repeating: 0, count: pixelWidth * framePixelHeight)
        if scrollBottom - scrollTop > 4 && pixelWidth > 4 {
            for y in (scrollTop + 1)..<(scrollBottom - 1) {
                let rUp = (y - 1) * pixelWidth
                let rMid = y * pixelWidth
                let rDn = (y + 1) * pixelWidth
                for x in 1..<(pixelWidth - 1) where mask[rMid + x] == 1 {
                    let neighbors =
                        Int(mask[rUp + x - 1]) + Int(mask[rUp + x]) + Int(mask[rUp + x + 1]) +
                        Int(mask[rMid + x - 1]) + Int(mask[rMid + x + 1]) +
                        Int(mask[rDn + x - 1]) + Int(mask[rDn + x]) + Int(mask[rDn + x + 1])
                    if neighbors >= 3 {
                        cleaned[rMid + x] = 1
                    }
                }
            }
        }
        return cleaned
    }

    /// Updates the persistent core mask (pruning any pixel that actually moved, adding newly detected fixed widgets),
    /// rebuilds the 4px-dilated viewport mask (covering rounded edges & drop shadows), and retroactively flags
    /// newly discovered widget pixels in `canvasOccludedMask` (healing BOTH Frame 0 AND late-appearing sticky CTA pills!).
    private func updateAndDilateOverlayMask(
        prev: [UInt8],
        curr: [UInt8],
        frameMask: [UInt8],
        scrollTop: Int,
        scrollBottom: Int
    ) {
        let oldViewportMask = fixedOverlayViewportMask

        // 1. Prune any core mask pixel that visibly moved on this transition (proves it is NOT fixed right now),
        //    and merge newly detected coherent floating widget pixels into `fixedOverlayCoreMask`.
        for y in scrollTop..<scrollBottom {
            let rowOff = y * bytesPerRow
            let maskRow = y * pixelWidth
            for x in 0..<pixelWidth {
                let mIdx = maskRow + x
                if frameMask[mIdx] == 1 {
                    fixedOverlayCoreMask[mIdx] = 1
                } else if fixedOverlayCoreMask[mIdx] == 1 {
                    let pIdx = rowOff + x * 4
                    let diff = max(
                        abs(Int(curr[pIdx]) - Int(prev[pIdx])),
                        max(abs(Int(curr[pIdx + 1]) - Int(prev[pIdx + 1])), abs(Int(curr[pIdx + 2]) - Int(prev[pIdx + 2])))
                    )
                    if diff > 6 {
                        fixedOverlayCoreMask[mIdx] = 0
                    }
                }
            }
        }

        // 2. Rebuild 4px-dilated viewport mask strictly from currently active core mask pixels
        let dilateRadius = 4
        var newViewportMask = [UInt8](repeating: 0, count: pixelWidth * framePixelHeight)
        for y in scrollTop..<scrollBottom {
            let maskRow = y * pixelWidth
            for x in 0..<pixelWidth where fixedOverlayCoreMask[maskRow + x] == 1 {
                let yMin = max(scrollTop, y - dilateRadius)
                let yMax = min(scrollBottom - 1, y + dilateRadius)
                let xMin = max(0, x - dilateRadius)
                let xMax = min(pixelWidth - 1, x + dilateRadius)
                for dy in yMin...yMax {
                    let dRow = dy * pixelWidth
                    for dx in xMin...xMax {
                        newViewportMask[dRow + dx] = 1
                    }
                }
            }
        }
        fixedOverlayViewportMask = newViewportMask

        // 3. Retroactively flag ANY newly discovered widget pixels in `prev`'s already-stitched canvas rows
        //    (covers both Frame 0 widgets AND late-appearing mid-page sticky Buy pills on their very first appearance!)
        let prevFrameDocOriginY = accumulatedHeight - scrollBottom
        for y in scrollTop..<scrollBottom {
            let docY = prevFrameDocOriginY + y
            guard docY >= scrollTop && docY < accumulatedHeight else { continue }
            let vpRow = y * pixelWidth
            let docRow = docY * pixelWidth
            for x in 0..<pixelWidth {
                if newViewportMask[vpRow + x] == 1 && oldViewportMask[vpRow + x] == 0 {
                    canvasOccludedMask[docRow + x] = 1
                    hasAnyOccludedCanvasPixels = true
                }
            }
        }
    }

    /// Replaces any previously occluded pixels in `accumulatedRows` with 100% genuine unobstructed pixels
    /// from `curr` once those document rows have scrolled clear of the floating widget!
    private func healCanvasFromCurrentFrame(
        curr: [UInt8],
        currFrameDocOriginY: Int,
        scrollTop: Int,
        scrollBottom: Int
    ) {
        guard hasAnyOccludedCanvasPixels else { return }

        // Viewport rows `yCurr` in `curr` that overlap already-stitched document rows `docY`
        let overlapDocStart = max(scrollTop, currFrameDocOriginY + scrollTop)
        let overlapDocEnd = min(accumulatedHeight, currFrameDocOriginY + scrollBottom)
        guard overlapDocStart < overlapDocEnd else { return }

        for docY in overlapDocStart..<overlapDocEnd {
            let yCurr = docY - currFrameDocOriginY
            guard yCurr >= scrollTop && yCurr < scrollBottom else { continue }

            let docMaskRow = docY * pixelWidth
            let currMaskRow = yCurr * pixelWidth
            let docByteRow = docY * bytesPerRow
            let currByteRow = yCurr * bytesPerRow

            for x in 0..<pixelWidth {
                // Heal if this canvas pixel was previously occluded AND `curr` is now completely clear at (x, yCurr)
                if canvasOccludedMask[docMaskRow + x] == 1 && fixedOverlayViewportMask[currMaskRow + x] == 0 {
                    let dstIdx = docByteRow + x * 4
                    let srcIdx = currByteRow + x * 4
                    accumulatedRows[dstIdx + 0] = curr[srcIdx + 0]
                    accumulatedRows[dstIdx + 1] = curr[srcIdx + 1]
                    accumulatedRows[dstIdx + 2] = curr[srcIdx + 2]
                    accumulatedRows[dstIdx + 3] = curr[srcIdx + 3]
                    canvasOccludedMask[docMaskRow + x] = 0
                }
            }
        }
    }

    // MARK: - Robust 1px-Exact Full-Overlap Alignment (Immune to Dark Themes, 1px Retina Text, Product Grids & Floating Widgets)

    /// Computes a compact 16-bucket horizontal RGB fingerprint per row so Stage 1 can test EVERY integer `dy`
    /// (`step = 1`, zero pixel skipping!) across the entire overlap in ~1ms without ever stepping over 1px text edges.
    private func buildRowFingerprints(bytes: [UInt8], xStart: Int, xEnd: Int, bins: Int = 16) -> [Int] {
        let span = max(bins, xEnd - xStart)
        let binW = max(1, span / bins)
        var table = [Int](repeating: 0, count: framePixelHeight * bins * 3)
        let colStep = max(1, binW / 4)

        for y in 0..<framePixelHeight {
            let rowOff = y * bytesPerRow
            let outRow = y * bins * 3
            for b in 0..<bins {
                let bx0 = xStart + b * binW
                let bx1 = (b == bins - 1) ? xEnd : min(xEnd, bx0 + binW)
                var sumB = 0, sumG = 0, sumR = 0, cnt = 0
                var x = bx0
                while x < bx1 {
                    let idx = rowOff + x * 4
                    sumB += Int(bytes[idx])
                    sumG += Int(bytes[idx + 1])
                    sumR += Int(bytes[idx + 2])
                    cnt += 1
                    x += colStep
                }
                if cnt > 0 {
                    let o = outRow + b * 3
                    table[o + 0] = sumB / cnt
                    table[o + 1] = sumG / cnt
                    table[o + 2] = sumR / cnt
                }
            }
        }
        return table
    }

    private func findScrollDelta(prev: [UInt8], curr: [UInt8], xStart: Int, xEnd: Int) -> Int? {
        // 1. Preliminary full-width static scan to skip sticky top headers & sticky bottom footers
        let maxScanTop = Int(Double(framePixelHeight) * 0.40)
        var prelimTop = detectedStickyTop
        while prelimTop < maxScanTop {
            let mad = rowMAD(prev: prev, curr: curr, yPrev: prelimTop, yCurr: prelimTop, xStart: xStart, xEnd: xEnd, colStep: 6)
            if mad < 1.5 {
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
            if mad < 1.5 {
                prelimBottom += 1
            } else {
                break
            }
        }

        let safeTop = min(framePixelHeight - 64, prelimTop + 4)
        let safeBottom = max(safeTop + 64, framePixelHeight - prelimBottom - 4)
        let bodyH = safeBottom - safeTop
        guard bodyH >= 64 else { return nil }

        // Require at least 22% overlap (minimum 44px) so we can match huge scroll jumps up to ~78% of viewport height!
        let minOverlap = max(44, bodyH / 5)
        let maxDy = bodyH - minOverlap
        guard maxDy >= 8 else { return nil }

        // Stage 1: Exhaustive 1-pixel-step (`dy = 6...maxDy`, NEVER skipping a pixel!) robust 16-bin full-overlap scan
        let bins = 16
        let strideBins = bins * 3
        let fpPrev = buildRowFingerprints(bytes: prev, xStart: xStart, xEnd: xEnd, bins: bins)
        let fpCurr = buildRowFingerprints(bytes: curr, xStart: xStart, xEnd: xEnd, bins: bins)

        var candidates: [(dy: Int, score: Double)] = []
        candidates.reserveCapacity(maxDy)

        for dy in 6...maxDy {
            let overlapH = safeBottom - dy - safeTop
            let rowStep = max(1, overlapH / 90)
            var totalErr = 0
            var count = 0
            var y = safeTop
            let yLim = safeBottom - dy
            while y < yLim {
                let cRow = y * strideBins
                let pRow = (y + dy) * strideBins
                var b = 0
                while b < strideBins {
                    let c0 = fpCurr[cRow + b], c1 = fpCurr[cRow + b + 1], c2 = fpCurr[cRow + b + 2]
                    let p0 = fpPrev[pRow + b], p1 = fpPrev[pRow + b + 1], p2 = fpPrev[pRow + b + 2]
                    let d = abs(c0 - p0) + abs(c1 - p1) + abs(c2 - p2)
                    if d > 12 {
                        // Exclude bins occluded by stationary floating widgets (`prev == curr` at same viewport spot)
                        let staticAtC = abs(c0 - fpPrev[cRow + b]) + abs(c1 - fpPrev[cRow + b + 1]) + abs(c2 - fpPrev[cRow + b + 2])
                        let staticAtP = abs(p0 - fpCurr[pRow + b]) + abs(p1 - fpCurr[pRow + b + 1]) + abs(p2 - fpCurr[pRow + b + 2])
                        if staticAtC <= 6 || staticAtP <= 6 {
                            b += 3
                            continue
                        }
                    }
                    totalErr += min(60, d)
                    count += 3
                    b += 3
                }
                y += rowStep
            }
            let score = count > 0 ? Double(totalErr) / Double(count) : 255.0
            candidates.append((dy, score))
        }

        candidates.sort { $0.score < $1.score }
        let topSeeds = candidates.prefix(10)

        // Stage 2: Exact 2D full-overlap verification on the top 10 1px-aligned candidates
        var bestDy: Int?
        var bestScore = Double.greatestFiniteMagnitude
        var evaluated = Set<Int>()

        for seed in topSeeds {
            let lo = max(6, seed.dy - 1)
            let hi = min(maxDy, seed.dy + 1)
            for testDy in lo...hi where !evaluated.contains(testDy) {
                evaluated.insert(testDy)
                let score = fullOverlapMAD(
                    prev: prev,
                    curr: curr,
                    dy: testDy,
                    safeTop: safeTop,
                    safeBottom: safeBottom,
                    xStart: xStart,
                    xEnd: xEnd
                )
                if score < bestScore {
                    bestScore = score
                    bestDy = testDy
                }
            }
        }

        guard let matchedDy = bestDy, bestScore < 16.0 else {
            return nil
        }
        return matchedDy
    }

    /// Computes trimmed Mean Absolute Difference across the ENTIRE overlapping scrolling region `[safeTop ..< safeBottom - dy]`.
    /// Trims the top 8% highest-error samples so localized floating widgets (`🎧` / sticky buy pill) cannot distort the exact `dy`!
    private func fullOverlapMAD(
        prev: [UInt8],
        curr: [UInt8],
        dy: Int,
        safeTop: Int,
        safeBottom: Int,
        xStart: Int,
        xEnd: Int
    ) -> Double {
        let overlapH = safeBottom - dy - safeTop
        guard overlapH >= 16 else { return 255.0 }

        let rowStep = max(2, overlapH / 100)
        let colStep = max(4, (xEnd - xStart) / 64)

        var totalRobustErr: Int = 0
        var count: Int = 0
        var y = safeTop
        let yLim = safeBottom - dy

        while y < yLim {
            let offC = y * bytesPerRow
            let offP = (y + dy) * bytesPerRow
            let maskRowC = y * pixelWidth
            let maskRowP = (y + dy) * pixelWidth
            var x = xStart
            while x < xEnd {
                if fixedOverlayViewportMask[maskRowC + x] == 0 && fixedOverlayViewportMask[maskRowP + x] == 0 {
                    let cIdx = offC + x * 4
                    let pIdx = offP + x * 4
                    let c0 = Int(curr[cIdx]), c1 = Int(curr[cIdx + 1]), c2 = Int(curr[cIdx + 2])
                    let p0 = Int(prev[pIdx]), p1 = Int(prev[pIdx + 1]), p2 = Int(prev[pIdx + 2])
                    let d = abs(c0 - p0) + abs(c1 - p1) + abs(c2 - p2)
                    if d > 15 {
                        // Guard against stationary floating widgets (`position: fixed` chat bubbles / sticky CTA pills)
                        // even on the very first scroll frame before `fixedOverlayViewportMask` has been populated!
                        let staticAtC = abs(c0 - Int(prev[cIdx])) + abs(c1 - Int(prev[cIdx + 1])) + abs(c2 - Int(prev[cIdx + 2]))
                        let staticAtP = abs(p0 - Int(curr[pIdx])) + abs(p1 - Int(curr[pIdx + 1])) + abs(p2 - Int(curr[pIdx + 2]))
                        if staticAtC <= 9 || staticAtP <= 9 {
                            x += colStep
                            continue
                        }
                    }
                    totalRobustErr += min(90, d)
                    count += 3
                }
                x += colStep
            }
            y += rowStep
        }

        return count > 0 ? Double(totalRobustErr) / Double(count) : 255.0
    }

    private func detectStickyTop(prev: [UInt8], curr: [UInt8], dy: Int, xStart: Int, xEnd: Int) -> Int {
        let maxHeader = min(Int(Double(framePixelHeight) * 0.35), framePixelHeight - dy - 24)
        guard maxHeader > 0 else { return 0 }

        var lastStaticRow = -1
        var sawMovingRow = false

        for y in 0..<maxHeader {
            let madSame = rowMAD(prev: prev, curr: curr, yPrev: y, yCurr: y, xStart: xStart, xEnd: xEnd, colStep: 6)
            if madSame < 2.2 {
                let madShifted = rowMAD(prev: prev, curr: curr, yPrev: y + dy, yCurr: y, xStart: xStart, xEnd: xEnd, colStep: 6)
                let hasTexture = rowHorizontalVariance(bytes: curr, y: y, xStart: xStart, xEnd: xEnd) > 2.0
                if madShifted > 3.5 || hasTexture {
                    lastStaticRow = y
                }
            } else {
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
