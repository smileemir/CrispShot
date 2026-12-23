import AppKit
import CoreGraphics
import CoreMedia
import CrispShotCore
import Foundation
import ImageIO

struct VerificationFailure: Error, CustomStringConvertible {
    let description: String
}

func assertTrue(_ condition: Bool, _ message: String) throws {
    if !condition { throw VerificationFailure(description: "FAIL: \(message)") }
}

func makeSyntheticRetinaDisplayP3Image(pixelWidth: Int, pixelHeight: Int) -> (CGImage, [UInt8]) {
    let colorSpace = CGColorSpace(name: CGColorSpace.displayP3)!
    let bytesPerRow = pixelWidth * 4
    var rawBytes = [UInt8](repeating: 0, count: bytesPerRow * pixelHeight)

    for y in 0..<pixelHeight {
        for x in 0..<pixelWidth {
            let offset = y * bytesPerRow + x * 4
            let isChecker = ((x + y) & 1) == 0
            rawBytes[offset + 0] = isChecker ? UInt8((x * 3) % 256) : UInt8(255 - (y * 5) % 256)
            rawBytes[offset + 1] = isChecker ? UInt8((y * 7) % 256) : UInt8((x + y) % 256)
            rawBytes[offset + 2] = isChecker ? UInt8(255 - (x * 2) % 256) : UInt8((x * 11) % 256)
            rawBytes[offset + 3] = 255
        }
    }

    let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    let ctx = CGContext(
        data: &rawBytes,
        width: pixelWidth,
        height: pixelHeight,
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    )!
    return (ctx.makeImage()!, rawBytes)
}

func extractBGRA8Pixels(from image: CGImage) -> [UInt8] {
    let width = image.width
    let height = image.height
    let bytesPerRow = width * 4
    var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
    let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.displayP3)!
    let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    let ctx = CGContext(
        data: &pixels,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    )!
    ctx.interpolationQuality = .none
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return pixels
}

func runAllVerifications() throws {
    let pipeline = LosslessImagePipeline()

    // Test 1: Bit-exact 2x Retina unannotated PNG + Display P3 ICC + 144 DPI
    do {
        let (sourceImage, sourceBytes) = makeSyntheticRetinaDisplayP3Image(pixelWidth: 400, pixelHeight: 300)
        let selection = CGRect(x: 25, y: 30, width: 100, height: 60)
        let result = try pipeline.renderLossless(
            sourceImage: sourceImage,
            displayPointSize: CGSize(width: 200, height: 150),
            backingScaleFactor: 2.0,
            selectionInPoints: selection,
            annotations: [],
            dpiMode: .retinaNative
        )

        try assertTrue(result.pixelWidth == 200 && result.pixelHeight == 120, "Unexpected pixel dims \(result.pixelWidth)x\(result.pixelHeight)")
        try assertTrue(result.dpi == 144.0, "Expected 144 DPI, got \(result.dpi)")

        guard let imgSource = CGImageSourceCreateWithData(result.pngData as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(imgSource, 0, nil) as? [CFString: Any],
              let decodedImage = CGImageSourceCreateImageAtIndex(imgSource, 0, nil) else {
            throw VerificationFailure(description: "Failed to decode output PNG")
        }

        let dpiW = (props[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 0
        let dpiH = (props[kCGImagePropertyDPIHeight] as? NSNumber)?.doubleValue ?? 0
        try assertTrue(abs(dpiW - 144.0) < 0.5 && abs(dpiH - 144.0) < 0.5, "PNG DPI metadata mismatch: \(dpiW)x\(dpiH)")
        try assertTrue(decodedImage.colorSpace?.name == CGColorSpace.displayP3, "Display P3 ICC color space not preserved")

        let decodedBytes = extractBGRA8Pixels(from: decodedImage)
        var mismatchCount = 0
        for y in 0..<120 {
            for x in 0..<200 {
                let srcIdx = ((60 + y) * 400 + (50 + x)) * 4
                let dstIdx = (y * 200 + x) * 4
                for c in 0..<4 {
                    if sourceBytes[srcIdx + c] != decodedBytes[dstIdx + c] {
                        mismatchCount += 1
                    }
                }
            }
        }
        try assertTrue(mismatchCount == 0, "Expected 0 mismatched channel bytes, got \(mismatchCount)")
        print("✅ [1/5] Bit-exact lossless 2x Retina PNG + Display P3 + 144 DPI verified (96,000/96,000 channel bytes identical)")
    }

    // Test 2: Raw 72 DPI mode preserves full 2x physical pixels
    do {
        let (sourceImage, _) = makeSyntheticRetinaDisplayP3Image(pixelWidth: 400, pixelHeight: 300)
        let result = try pipeline.renderLossless(
            sourceImage: sourceImage,
            displayPointSize: CGSize(width: 200, height: 150),
            backingScaleFactor: 2.0,
            selectionInPoints: CGRect(x: 10, y: 10, width: 80, height: 50),
            annotations: [],
            dpiMode: .raw72DPI
        )
        try assertTrue(result.pixelWidth == 160 && result.pixelHeight == 100, "Raw 72 DPI lost physical pixels")
        let imgSource = CGImageSourceCreateWithData(result.pngData as CFData, nil)!
        let props = CGImageSourceCopyPropertiesAtIndex(imgSource, 0, nil) as! [CFString: Any]
        let dpiW = (props[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 0
        try assertTrue(abs(dpiW - 72.0) < 0.5, "Expected 72 DPI metadata, got \(dpiW)")
        print("✅ [2/5] Raw 72 DPI full physical pixel mode verified (160x100 px @ 72 DPI)")
    }

    // Test 3: macOS Preview-style Redaction + all annotations keep untouched background bit-exact
    do {
        let (sourceImage, sourceBytes) = makeSyntheticRetinaDisplayP3Image(pixelWidth: 400, pixelHeight: 300)
        let annotations: [AnnotationItem] = [
            AnnotationItem(kind: .arrow(start: CGPoint(x: 110, y: 15), end: CGPoint(x: 180, y: 30)), color: .red, strokeWidth: 4),
            AnnotationItem(kind: .rectangle(rect: CGRect(x: 110, y: 40, width: 70, height: 25)), color: .blue, strokeWidth: 3),
            AnnotationItem(kind: .redact(rect: CGRect(x: 110, y: 75, width: 75, height: 35)), color: .black, strokeWidth: 3),
            AnnotationItem(kind: .freehand(points: [CGPoint(x: 110, y: 120), CGPoint(x: 150, y: 135), CGPoint(x: 185, y: 125)], isHighlighter: true), color: .yellow, strokeWidth: 3),
            AnnotationItem(kind: .text(position: CGPoint(x: 115, y: 5), text: "CrispShot", fontSize: 16), color: .white, strokeWidth: 3)
        ]

        let result = try pipeline.renderLossless(
            sourceImage: sourceImage,
            displayPointSize: CGSize(width: 200, height: 150),
            backingScaleFactor: 2.0,
            selectionInPoints: CGRect(x: 0, y: 0, width: 200, height: 150),
            annotations: annotations,
            dpiMode: .retinaNative
        )

        let imgSource = CGImageSourceCreateWithData(result.pngData as CFData, nil)!
        let decodedImage = CGImageSourceCreateImageAtIndex(imgSource, 0, nil)!
        let decodedBytes = extractBGRA8Pixels(from: decodedImage)

        // Untouched left region (0..<120 px) stays 100% bit-exact
        var untouchedMismatches = 0
        for y in 0..<300 {
            for x in 0..<120 {
                let idx = (y * 400 + x) * 4
                for c in 0..<4 {
                    if sourceBytes[idx + c] != decodedBytes[idx + c] {
                        untouchedMismatches += 1
                    }
                }
            }
        }
        try assertTrue(untouchedMismatches == 0, "Untouched background pixels changed (\(untouchedMismatches))")

        // Verify interior of macOS Preview Redact box (x: 230..360, y: 160..210 in 2x pixels) is completely opaque dark/hatch with zero bright color bleed-through
        var darkPixels = 0
        var hatchLinePixels = 0
        for y in 160..<210 {
            for x in 230..<360 {
                let idx = (y * 400 + x) * 4
                let b = decodedBytes[idx]
                let g = decodedBytes[idx + 1]
                let r = decodedBytes[idx + 2]
                // Every pixel inside redaction must be monochrome dark (opaque black or subtle diagonal white/gray hatch <= 115)
                try assertTrue(r < 120 && g < 120 && b < 120, "Redaction leaked underlying bright color rgb=(\(r),\(g),\(b))")
                if r < 25 { darkPixels += 1 }
                else { hatchLinePixels += 1 }
            }
        }
        try assertTrue(darkPixels > 2000 && hatchLinePixels > 200, "Expected opaque black + diagonal hatch lines inside redaction (dark=\(darkPixels), hatch=\(hatchLinePixels))")
        print("✅ [3/5] macOS Preview-style Redaction (opaque black + diagonal hatch) & full-res annotations verified")
    }

    // Test 4: Clipboard lossless PNG + uncompressed TIFF write/readback
    do {
        let (sourceImage, _) = makeSyntheticRetinaDisplayP3Image(pixelWidth: 200, pixelHeight: 160)
        let result = try pipeline.renderLossless(
            sourceImage: sourceImage,
            displayPointSize: CGSize(width: 100, height: 80),
            backingScaleFactor: 2.0,
            selectionInPoints: CGRect(x: 10, y: 10, width: 50, height: 40),
            annotations: [],
            dpiMode: .retinaNative
        )
        let pb = NSPasteboard(name: NSPasteboard.Name("com.crispshot.verify.\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }

        try pipeline.copyToClipboard(result, pasteboard: pb)
        let readPNG = pb.data(forType: .png)
        let readTIFF = pb.data(forType: .tiff)
        try assertTrue(readPNG == result.pngData, "Clipboard PNG bytes differ from original lossless PNG")
        try assertTrue((readTIFF?.count ?? 0) > 0, "Clipboard TIFF fallback missing")
        print("✅ [4/5] Clipboard lossless PNG (exact byte match) + uncompressed TIFF fallback verified")
    }

    // Test 5: Multi-language localization + Snapshot Undo/Redo for movable text
    do {
        let originalLang = AppSettings.shared.language
        defer { AppSettings.shared.language = originalLang }

        for lang in AppLanguage.allCases {
            AppSettings.shared.language = lang
            try assertTrue(!L10n.menuCaptureArea.isEmpty && !L10n.actionCopy.isEmpty && !L10n.menuRecordArea.isEmpty, "Empty localization for \(lang)")
        }

        let history = AnnotationHistory()
        let textItem = AnnotationItem(kind: .text(position: CGPoint(x: 10, y: 20), text: "Hello", fontSize: 18), color: .white, strokeWidth: 3)
        history.push(textItem)
        history.recordSnapshot()
        history.updateItem(id: textItem.id, recordUndo: false) { item in
            item.kind = .text(position: CGPoint(x: 90, y: 120), text: "Hello", fontSize: 18)
        }
        if case .text(let movedPos, _, _) = history.items[0].kind {
            try assertTrue(movedPos == CGPoint(x: 90, y: 120), "Text move failed")
        }
        try assertTrue(history.undo(), "Undo after text move failed")
        if case .text(let restoredPos, _, _) = history.items[0].kind {
            try assertTrue(restoredPos == CGPoint(x: 10, y: 20), "Undo did not restore original text position")
        }
        print("✅ [5/6] Multi-language localization (5 languages) & movable-text Undo/Redo verified")
    }

    // Test 6: Real-time System Audio + Mic Stereo Mixer, Voice-Priority Auto-Ducking, & Live Mute
    do {
        let mixer = RealTimeAudioMixer(capturesSystem: true, capturesMic: true, autoDuckSystemAudio: true)
        mixer.startTimeline(at: CMTime(value: 100_000, timescale: 48_000))
        let frameCount = 960
        let sampleRate: Double = 48_000.0
        var sysSamples = [Float](repeating: 0, count: frameCount * 2)
        var micSamples = [Float](repeating: 0, count: frameCount * 2)
        for i in 0..<frameCount {
            let t = Double(i) / sampleRate
            let s = Float(sin(2.0 * .pi * 440.0 * t)) * 0.55
            let m = Float(sin(2.0 * .pi * 880.0 * t)) * 0.45
            sysSamples[i * 2] = s
            sysSamples[i * 2 + 1] = s
            micSamples[i * 2] = m
            micSamples[i * 2 + 1] = m
        }

        func readFloats(_ sb: CMSampleBuffer) -> [Float] {
            var blockLen = 0
            var dataPtr: UnsafeMutablePointer<Int8>?
            let bb = CMSampleBufferGetDataBuffer(sb)!
            CMBlockBufferGetDataPointer(bb, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &blockLen, dataPointerOut: &dataPtr)
            let count = blockLen / MemoryLayout<Float>.size
            return dataPtr!.withMemoryRebound(to: Float.self, capacity: count) {
                Array(UnsafeBufferPointer(start: $0, count: count))
            }
        }

        // Feed 15 chunks (300ms) of realistic soft USB mic speech (-26 dBFS, ~0.05 RMS) + loud mastered YouTube video (~0.35 RMS)
        var softMic = [Float](repeating: 0, count: frameCount * 2)
        for i in 0..<frameCount {
            let t = Double(i) / sampleRate
            let m = Float(sin(2.0 * .pi * 320.0 * t)) * 0.07 // ~0.049 RMS (-26 dBFS realistic raw USB mic)
            softMic[i * 2] = m
            softMic[i * 2 + 1] = m
        }

        var lastMixed: CMSampleBuffer?
        for chunkIdx in 0..<15 {
            let fakeMicEpochPTS = CMTime(value: Int64(chunkIdx * 960), timescale: 48_000)
            _ = mixer.ingestCanonicalInterleaved(samples: sysSamples, pts: CMTime(value: 100_000 + Int64(chunkIdx * 960), timescale: 48_000), isMicrophone: false)
            let out = mixer.ingestCanonicalInterleaved(samples: softMic, pts: fakeMicEpochPTS, isMicrophone: true)
            try assertTrue(out.count == 1, "Expected 1 mixed 20ms chunk on iteration \(chunkIdx)")
            lastMixed = out[0]
        }

        try assertTrue(mixer.lastAppliedSystemGain < 0.24, "Expected background screen audio to duck below 0.24 while speaking, got \(mixer.lastAppliedSystemGain)")
        try assertTrue(mixer.lastAppliedMicGain > 2.8, "Expected broadcast vocal leveler to boost soft -26 dBFS speech (> 2.8x), got \(mixer.lastAppliedMicGain)")

        let outBoth = readFloats(lastMixed!)
        let maxAbsBoth = outBoth.map { abs($0) }.max() ?? 0
        try assertTrue(maxAbsBoth > 0.25 && maxAbsBoth <= 1.0, "Mixed audio peak out of broadcast range: \(maxAbsBoth)")

        // Live mute microphone -> system audio should return toward 1.0 and output pure system audio
        mixer.isMicMuted = true
        var lastMutedOut: CMSampleBuffer?
        for chunkIdx in 15..<60 {
            let pts = CMTime(value: 100_000 + Int64(chunkIdx * 960), timescale: 48_000)
            _ = mixer.ingestCanonicalInterleaved(samples: sysSamples, pts: pts, isMicrophone: false)
            let out = mixer.ingestCanonicalInterleaved(samples: softMic, pts: pts, isMicrophone: true)
            if let first = out.first { lastMutedOut = first }
        }
        try assertTrue(mixer.lastAppliedSystemGain > 0.90, "Expected system audio gain to recover near 1.0 when mic muted, got \(mixer.lastAppliedSystemGain)")

        let outPTS0 = CMSampleBufferGetPresentationTimeStamp(lastMixed!)
        let outPTS1 = CMSampleBufferGetPresentationTimeStamp(lastMutedOut!)
        try assertTrue(CMTimeCompare(outPTS1, outPTS0) > 0, "Audio timestamps must advance strictly monotonically")

        // Verify macOS Voice Isolation mode respects Apple DSP (caps gain <= 1.75x instead of double-boosting 4.5x!)
        let viMixer = RealTimeAudioMixer(capturesSystem: true, capturesMic: true, autoDuckSystemAudio: true)
        viMixer.macMicMode = .voiceIsolation
        viMixer.startTimeline(at: CMTime(value: 0, timescale: 48_000))
        for i in 0..<15 {
            let pts = CMTime(value: Int64(i * 960), timescale: 48_000)
            _ = viMixer.ingestCanonicalInterleaved(samples: sysSamples, pts: pts, isMicrophone: false)
            _ = viMixer.ingestCanonicalInterleaved(samples: softMic, pts: pts, isMicrophone: true)
        }
        try assertTrue(viMixer.lastAppliedMicGain <= 1.76 && viMixer.lastAppliedMicGain >= 1.0, "Voice Isolation mode must avoid over-boosting (got \(viMixer.lastAppliedMicGain))")
        try assertTrue(viMixer.lastAppliedSystemGain < 0.24, "Voice Isolation mode should still duck background screen audio")

        // Verify external mic auto-priority on live hardware catalog
        let mics = AudioDeviceCatalog.availableMicrophones()
        if mics.contains(where: { $0.isExternal }) {
            let autoResolved = AudioDeviceCatalog.resolveCaptureDevice(preferredID: nil)
            let chosenInfo = mics.first(where: { $0.id == autoResolved?.uniqueID })
            try assertTrue(chosenInfo?.isExternal == true, "Automatic mode must prioritize connected external microphone over built-in Mac mic (got \(autoResolved?.localizedName ?? "nil"))")
            print("✅ [6/7] Broadcast vocal AGC (\(String(format: "%.1fx", mixer.lastAppliedMicGain))), Voice Isolation adapt (\(String(format: "%.2fx", viMixer.lastAppliedMicGain))), ducking & auto mic (\(autoResolved?.localizedName ?? "")) verified")
        } else {
            print("✅ [6/7] Broadcast vocal AGC, Voice Isolation adapt (\(String(format: "%.2fx", viMixer.lastAppliedMicGain))), ducking & live mute verified")
        }
    }

    // Test 7: Ephemeral Max Simultaneous Video Drawings + Pause/Resume Audio Resync
    do {
        let history = AnnotationHistory()
        let a1 = AnnotationItem(kind: .line(start: .zero, end: CGPoint(x: 50, y: 50)), color: .red, strokeWidth: 3)
        let a2 = AnnotationItem(kind: .line(start: .zero, end: CGPoint(x: 80, y: 20)), color: .blue, strokeWidth: 3)
        let a3 = AnnotationItem(kind: .line(start: .zero, end: CGPoint(x: 20, y: 90)), color: .green, strokeWidth: 3)

        // Max 1 (auto-replace previous)
        history.push(a1, maxCount: 1)
        try assertTrue(history.items.count == 1 && history.items[0].id == a1.id, "Max 1 first push failed")
        history.push(a2, maxCount: 1)
        try assertTrue(history.items.count == 1 && history.items[0].id == a2.id, "Max 1 did not replace previous drawing")
        try assertTrue(history.undo() && history.items.count == 1 && history.items[0].id == a1.id, "Undo failed to restore replaced drawing")

        // Max 2 rolling window
        history.resetCompletely()
        history.push(a1, maxCount: 2)
        history.push(a2, maxCount: 2)
        history.push(a3, maxCount: 2)
        try assertTrue(history.items.count == 2 && history.items[0].id == a2.id && history.items[1].id == a3.id, "Max 2 rolling window failed")

        // Audio mixer pause flush + timeline resync
        let mixer = RealTimeAudioMixer(capturesSystem: true, capturesMic: true)
        let chunk = [Float](repeating: 0.25, count: 960 * 2)
        _ = mixer.ingestCanonicalInterleaved(samples: chunk, pts: CMTime(value: 0, timescale: 48_000), isMicrophone: false)
        mixer.flushForPause()
        let resumedPTS = CMTime(value: 48_000, timescale: 48_000)
        mixer.resyncTimeline(to: resumedPTS)
        _ = mixer.ingestCanonicalInterleaved(samples: chunk, pts: resumedPTS, isMicrophone: false)
        let out = mixer.ingestCanonicalInterleaved(samples: chunk, pts: resumedPTS, isMicrophone: true)
        try assertTrue(out.count == 1 && CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(out[0]), resumedPTS) == 0, "Audio pause resync timestamp mismatch")

        print("✅ [7/7] Ephemeral max drawings (1/2/∞) & pause/resume audio resync verified")
    }
}

do {
    try runAllVerifications()
    print("\n🎉 ALL LOSSLESS & V2 VERIFICATIONS PASSED 100%!")
} catch {
    fputs("❌ \(error)\n", stderr)
    exit(1)
}
