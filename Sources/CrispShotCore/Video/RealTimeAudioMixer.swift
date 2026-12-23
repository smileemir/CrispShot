import AVFoundation
import CoreAudio
import CoreMedia
import Foundation

public enum MacMicrophoneMode: Int, Equatable {
    case standard = 0
    case wideSpectrum = 1
    case voiceIsolation = 2

    public static func current() -> MacMicrophoneMode {
        // Respect active mode first; fall back to user's Control Center preferred mode
        let active = AVCaptureDevice.activeMicrophoneMode
        let preferred = AVCaptureDevice.preferredMicrophoneMode
        let effective = (active != .standard) ? active : preferred
        switch effective {
        case .voiceIsolation: return .voiceIsolation
        case .wideSpectrum: return .wideSpectrum
        default: return .standard
        }
    }
}

public enum AudioTransportKind: Int, Comparable {
    case externalWired = 0     // USB, Thunderbolt, FireWire, PCI, DisplayPort pro mics (e.g. Fifine, Rode, Yeti, Focusrite)
    case bluetoothHeadset = 1  // AirPods, Bluetooth headsets
    case builtIn = 2           // MacBook / iMac built-in microphone
    case other = 3
    case virtual = 4           // Virtual loopback / aggregate devices

    public static func < (lhs: AudioTransportKind, rhs: AudioTransportKind) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public struct AudioInputDeviceInfo: Identifiable, Hashable {
    public let id: String
    public let name: String
    public let transport: AudioTransportKind

    public var isExternal: Bool {
        transport == .externalWired || transport == .bluetoothHeadset
    }

    public init(id: String, name: String, transport: AudioTransportKind) {
        self.id = id
        self.name = name
        self.transport = transport
    }
}

/// Discovers all built-in, external USB/pro, and Bluetooth headset microphones via CoreAudio + AVFoundation.
/// In Automatic mode, always prioritizes connected external/headset mics first, falling back to the Mac's built-in mic.
public enum AudioDeviceCatalog {
    public static func availableMicrophones() -> [AudioInputDeviceInfo] {
        let session = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio,
            position: .unspecified
        )
        let transportMap = coreAudioTransportMap()
        return session.devices
            .filter { $0.isConnected }
            .map { device in
                let kind = classifyTransport(
                    rawTransport: transportMap[device.uniqueID],
                    uniqueID: device.uniqueID,
                    localizedName: device.localizedName,
                    deviceType: device.deviceType
                )
                return AudioInputDeviceInfo(id: device.uniqueID, name: device.localizedName, transport: kind)
            }
            .sorted { a, b in
                if a.transport != b.transport { return a.transport < b.transport }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
    }

    /// Resolves the exact AVCaptureDevice to capture from:
    /// 1) Explicit user choice (if still connected)
    /// 2) In Automatic mode: if a real external/headset mic was JUST plugged in (`recentlyConnectedID`), switch to it immediately!
    /// 3) Otherwise: External Wired (USB / Pro / 3.5mm Headset) > Bluetooth Headset > macOS default > Built-in Mac mic.
    public static func resolveCaptureDevice(
        preferredID: String?,
        recentlyConnectedID: String? = nil
    ) -> AVCaptureDevice? {
        let session = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio,
            position: .unspecified
        )
        let connected = session.devices.filter { $0.isConnected }
        guard !connected.isEmpty else {
            return AVCaptureDevice.default(for: .audio)
        }

        // 1. Respect explicit user choice if still connected
        if let preferredID, !preferredID.isEmpty,
           let explicit = connected.first(where: { $0.uniqueID == preferredID }) {
            return explicit
        }

        let transportMap = coreAudioTransportMap()
        let systemDefaultID = AVCaptureDevice.default(for: .audio)?.uniqueID

        let ranked = connected.map { dev -> (device: AVCaptureDevice, kind: AudioTransportKind, isDefault: Bool) in
            let kind = classifyTransport(
                rawTransport: transportMap[dev.uniqueID],
                uniqueID: dev.uniqueID,
                localizedName: dev.localizedName,
                deviceType: dev.deviceType
            )
            return (dev, kind, dev.uniqueID == systemDefaultID)
        }

        // 2. If a user just plugged in an external/headset microphone mid-recording, honor it immediately!
        if let recentID = recentlyConnectedID,
           let recentMatch = ranked.first(where: { $0.device.uniqueID == recentID && ($0.kind == .externalWired || $0.kind == .bluetoothHeadset) }) {
            return recentMatch.device
        }

        // 3. If macOS default input is already an external wired or Bluetooth headset mic, respect it
        if let activeExternalDefault = ranked.first(where: { $0.isDefault && ($0.kind == .externalWired || $0.kind == .bluetoothHeadset) }) {
            return activeExternalDefault.device
        }

        // 4. Otherwise automatically prioritize: External USB/3.5mm Headset > Bluetooth Headset > macOS default > Built-in Mac mic
        let sorted = ranked.sorted { a, b in
            if a.kind != b.kind { return a.kind < b.kind }
            if a.isDefault != b.isDefault { return a.isDefault }
            return a.device.localizedName.localizedCaseInsensitiveCompare(b.device.localizedName) == .orderedAscending
        }
        return sorted.first?.device ?? AVCaptureDevice.default(for: .audio)
    }

    public static func activeMicrophoneDisplayName(for selectedID: String) -> String? {
        resolveCaptureDevice(preferredID: selectedID.isEmpty ? nil : selectedID)?.localizedName
    }

    private static func classifyTransport(
        rawTransport: UInt32?,
        uniqueID: String,
        localizedName: String,
        deviceType: AVCaptureDevice.DeviceType
    ) -> AudioTransportKind {
        // 3.5mm wired headset microphones on MacBooks report BuiltIn transport with "External" in name/UID
        if localizedName.localizedCaseInsensitiveContains("External") ||
           uniqueID.localizedCaseInsensitiveContains("ExternalMic") {
            return .externalWired
        }
        if let t = rawTransport {
            switch t {
            case kAudioDeviceTransportTypeUSB,
                 kAudioDeviceTransportTypeThunderbolt,
                 kAudioDeviceTransportTypeFireWire,
                 kAudioDeviceTransportTypePCI,
                 kAudioDeviceTransportTypeHDMI,
                 kAudioDeviceTransportTypeDisplayPort:
                return .externalWired
            case kAudioDeviceTransportTypeBluetooth,
                 kAudioDeviceTransportTypeBluetoothLE,
                 kAudioDeviceTransportTypeAirPlay:
                return .bluetoothHeadset
            case kAudioDeviceTransportTypeBuiltIn:
                return .builtIn
            case kAudioDeviceTransportTypeVirtual,
                 kAudioDeviceTransportTypeAggregate:
                return .virtual
            default:
                break
            }
        }
        if uniqueID == "BuiltInMicrophoneDevice" { return .builtIn }
        if deviceType == .external { return .externalWired }
        if uniqueID.localizedCaseInsensitiveContains("USB") { return .externalWired }
        return .other
    }

    private static func coreAudioTransportMap() -> [String: UInt32] {
        var result: [String: UInt32] = [:]
        var propAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &propAddr,
            0,
            nil,
            &dataSize
        ) == noErr, dataSize > 0 else {
            return result
        }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var devices = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propAddr,
            0,
            nil,
            &dataSize,
            &devices
        ) == noErr else {
            return result
        }

        for dev in devices {
            var uidAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceUID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var cfUID: Unmanaged<CFString>?
            var uidSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(dev, &uidAddr, 0, nil, &uidSize, &cfUID) == noErr,
                  let uid = cfUID?.takeRetainedValue() as String? else {
                continue
            }

            var transAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyTransportType,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var transport: UInt32 = 0
            var tSize = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(dev, &transAddr, 0, nil, &tSize, &transport) == noErr {
                result[uid] = transport
            }
        }
        return result
    }
}

/// Real-time 48kHz Stereo Float32 audio mixer combining macOS System Audio and Built-in/External Microphone
/// into one universal AAC-ready PCM stream with:
/// - Direct zero-failure CoreAudio buffer extraction (Non-Interleaved Float32, Interleaved Float32, Int16/Int32, Mono/Multi-ch)
/// - Automatic mono-centering for single-channel external USB/XLR microphones
/// - Smooth Voice-Priority Sidechain Auto-Ducking (recesses screen/video audio cleanly into the background while speaking!)
/// - Soft-clip limiting & click-free live mute controls
public final class RealTimeAudioMixer {
    public let sampleRate: Double = 48_000.0
    public let channelCount: UInt32 = 2
    private let chunkFrames: Int = 960 // 20ms chunks at 48kHz
    private let maxBufferedFrames: Int = 12_000 // 250ms ceiling

    private var systemFIFO: [Float] = []
    private var micFIFO: [Float] = []

    private var basePTS: CMTime = .invalid
    private var emittedFrames: Int64 = 0

    // Voice-priority sidechain ducking envelope state
    private var currentSystemDuckGain: Float = 1.0
    private var duckHoldRemainingChunks: Int = 0
    private let duckThresholdRMS: Float = 0.0065     // Sensitive speech detection after 80Hz HPF
    private let duckTargetSpeaking: Float = 0.18     // ~-15 dB clean background recess while speaking
    private let duckTargetIdleWithMic: Float = 0.72  // Comfortable headroom when mic is live & quiet
    private let duckHoldChunks: Int = 28             // ~560ms hold between words so music never pumps

    // Broadcast vocal leveler (80Hz HPF + noise-gated Auto-Gain + soft-knee vocal compressor)
    // Brings raw -26 dBFS USB/Mac mic speech cleanly up to broadcast -14 dBFS without boosting room hiss!
    private var hpPrevInL: Float = 0
    private var hpPrevOutL: Float = 0
    private var hpPrevInR: Float = 0
    private var hpPrevOutR: Float = 0
    private let hpAlpha: Float = 0.9896              // ~80 Hz 1st-order high-pass at 48kHz
    private var currentMicGain: Float = 2.6          // Natural vocal starting gain (+8.3 dB)
    private let agcTargetRMS: Float = 0.20           // Broadcast vocal loudness target (~-14 dBFS)
    private let agcMinGain: Float = 1.25             // Never over-attenuates loud clear speech
    private let agcMaxGain: Float = 4.50             // Up to +13 dB clean boost for soft speech
    private let agcNoiseGateRMS: Float = 0.008       // Freeze AGC below -42 dBFS so room hiss is never boosted

    public let capturesSystem: Bool
    public let capturesMic: Bool
    public var isSystemMuted: Bool = false
    public var isMicMuted: Bool = false
    public var autoDuckSystemAudio: Bool = true
    public var macMicMode: MacMicrophoneMode = .current()

    /// Latest measured ducking gain applied to System Audio (useful for telemetry & verification tests).
    public private(set) var lastAppliedSystemGain: Float = 1.0
    /// Latest adaptive broadcast vocal gain applied to Microphone.
    public private(set) var lastAppliedMicGain: Float = 2.6
    /// Callback reporting live smoothed microphone RMS (0.0...1.0) for visual voice indicator feedback.
    public var onMicLevel: ((Float) -> Void)?

    private var outputFormatDescription: CMAudioFormatDescription?

    public init(capturesSystem: Bool, capturesMic: Bool, autoDuckSystemAudio: Bool = true) {
        self.capturesSystem = capturesSystem
        self.capturesMic = capturesMic
        self.autoDuckSystemAudio = autoDuckSystemAudio

        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48_000.0,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8,
            mFramesPerPacket: 1,
            mBytesPerFrame: 8,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 32,
            mReserved: 0
        )
        CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &outputFormatDescription
        )
    }

    /// Anchors the audio timeline explicitly to the exact video session start PTS.
    public func startTimeline(at videoStartPTS: CMTime) {
        systemFIFO.removeAll(keepingCapacity: true)
        micFIFO.removeAll(keepingCapacity: true)
        basePTS = videoStartPTS
        emittedFrames = 0
        currentSystemDuckGain = (capturesMic && autoDuckSystemAudio) ? duckTargetIdleWithMic : 1.0
        duckHoldRemainingChunks = 0
        currentMicGain = 2.6
        hpPrevInL = 0; hpPrevOutL = 0; hpPrevInR = 0; hpPrevOutR = 0
    }

    public func reset() {
        systemFIFO.removeAll(keepingCapacity: true)
        micFIFO.removeAll(keepingCapacity: true)
        basePTS = .invalid
        emittedFrames = 0
        currentSystemDuckGain = 1.0
        duckHoldRemainingChunks = 0
        currentMicGain = 2.6
        hpPrevInL = 0; hpPrevOutL = 0; hpPrevInR = 0; hpPrevOutR = 0
    }

    public func flushForPause() {
        systemFIFO.removeAll(keepingCapacity: true)
        micFIFO.removeAll(keepingCapacity: true)
    }

    public func resyncTimeline(to adjustedPTS: CMTime) {
        systemFIFO.removeAll(keepingCapacity: true)
        micFIFO.removeAll(keepingCapacity: true)
        basePTS = adjustedPTS
        emittedFrames = 0
    }

    /// Smoothly resets microphone FIFO & filter state on live hardware hot-swap without disturbing video/system audio timeline!
    public func resetMicForHotSwap() {
        micFIFO.removeAll(keepingCapacity: true)
        hpPrevInL = 0; hpPrevOutL = 0; hpPrevInR = 0; hpPrevOutR = 0
        currentMicGain = 2.6
    }

    /// Ingests an incoming System Audio (SCStream) or Microphone (AVCaptureAudioDataOutput) CMSampleBuffer.
    /// Does NOT depend on cross-clock raw PTS comparison — output timestamps advance strictly from `basePTS`.
    public func ingest(sampleBuffer: CMSampleBuffer, isMicrophone: Bool) -> [CMSampleBuffer] {
        guard let normalized = Self.extractStereo48kFloat32(from: sampleBuffer, isMicrophone: isMicrophone),
              !normalized.isEmpty else {
            return []
        }
        let fallbackPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        return ingestCanonicalInterleaved(samples: normalized, pts: fallbackPTS, isMicrophone: isMicrophone)
    }

    /// Ingests canonical 48kHz stereo interleaved Float32 samples and emits synchronized mixed CMSampleBuffers.
    public func ingestCanonicalInterleaved(samples: [Float], pts: CMTime, isMicrophone: Bool) -> [CMSampleBuffer] {
        guard !samples.isEmpty else { return [] }
        if !basePTS.isValid {
            basePTS = pts.isValid ? pts : CMTime(value: 0, timescale: 48_000)
        }

        let muted = isMicrophone ? isMicMuted : isSystemMuted
        let prepared: [Float] = muted ? [Float](repeating: 0.0, count: samples.count) : samples

        // Single-source fast paths
        if capturesSystem && !capturesMic {
            guard !isMicrophone else { return [] }
            lastAppliedSystemGain = 1.0
            return emitSingleStream(samples: prepared)
        }
        if capturesMic && !capturesSystem {
            guard isMicrophone else { return [] }
            var processed = prepared
            let micRMS = processBroadcastVocalChunk(&processed, sampleCount: processed.count)
            onMicLevel?(min(1.0, micRMS * 8.0))
            return emitSingleStream(samples: processed)
        }

        // Dual-source synchronized mixing (System Audio + Microphone)
        if isMicrophone {
            micFIFO.append(contentsOf: prepared)
            trimFIFOIfNeeded(&micFIFO)
        } else {
            systemFIFO.append(contentsOf: prepared)
            trimFIFOIfNeeded(&systemFIFO)
        }

        let chunkSampleCount = chunkFrames * Int(channelCount)
        let forceFlushSampleCount = chunkSampleCount * 3 // ~60ms max wait if one stream is momentarily delayed
        var outputs: [CMSampleBuffer] = []

        while (systemFIFO.count >= chunkSampleCount && micFIFO.count >= chunkSampleCount)
            || systemFIFO.count >= forceFlushSampleCount
            || micFIFO.count >= forceFlushSampleCount {

            let sysAvail = min(chunkSampleCount, systemFIFO.count)
            let micAvail = min(chunkSampleCount, micFIFO.count)

            // 1. Apply 80Hz High-Pass Filter + Noise-Gated Broadcast Vocal Leveler on this 20ms mic chunk
            var micProcessed = [Float](repeating: 0.0, count: micAvail)
            var micRawRMS: Float = 0
            if micAvail > 0 && !isMicMuted {
                for i in 0..<micAvail { micProcessed[i] = micFIFO[i] }
                micRawRMS = processBroadcastVocalChunk(&micProcessed, sampleCount: micAvail)
            }
            onMicLevel?(min(1.0, micRawRMS * 8.0))

            // 2. Compute smooth Voice-Priority Sidechain Ducking gain for background screen/video audio
            let targetSysGain: Float
            if !autoDuckSystemAudio || isMicMuted {
                targetSysGain = 1.0
                duckHoldRemainingChunks = 0
            } else if micRawRMS >= duckThresholdRMS {
                targetSysGain = duckTargetSpeaking
                duckHoldRemainingChunks = duckHoldChunks
            } else if duckHoldRemainingChunks > 0 {
                targetSysGain = duckTargetSpeaking
                duckHoldRemainingChunks -= 1
            } else {
                targetSysGain = duckTargetIdleWithMic
            }

            // Fast attack (~40ms) when ducking down on speech, gentle release (~450ms) when returning up
            let coeff: Float = (targetSysGain < currentSystemDuckGain) ? 0.45 : 0.07
            let startGain = currentSystemDuckGain
            let endGain = startGain + (targetSysGain - startGain) * coeff
            currentSystemDuckGain = endGain
            lastAppliedSystemGain = endGain

            // 3. Mix System Audio (cleanly recessed in background) + Broadcast-Leveled Microphone Voice
            var mixed = [Float](repeating: 0.0, count: chunkSampleCount)
            let gainStep = (endGain - startGain) / Float(max(1, chunkFrames))

            for f in 0..<chunkFrames {
                let sysGain = startGain + gainStep * Float(f)
                let idxL = f * 2
                let idxR = idxL + 1

                let sL = (idxL < sysAvail) ? systemFIFO[idxL] * sysGain : 0.0
                let sR = (idxR < sysAvail) ? systemFIFO[idxR] * sysGain : 0.0
                let mL = (idxL < micAvail) ? micProcessed[idxL] : 0.0
                let mR = (idxR < micAvail) ? micProcessed[idxR] : 0.0

                mixed[idxL] = Self.softLimit(sL + mL)
                mixed[idxR] = Self.softLimit(sR + mR)
            }

            if sysAvail > 0 { systemFIFO.removeFirst(sysAvail) }
            if micAvail > 0 { micFIFO.removeFirst(micAvail) }

            let chunkPTS = CMTimeAdd(basePTS, CMTime(value: emittedFrames, timescale: CMTimeScale(sampleRate)))
            emittedFrames += Int64(chunkFrames)

            if let sb = makeSampleBuffer(fromInterleaved: mixed, pts: chunkPTS) {
                outputs.append(sb)
            }
        }

        return outputs
    }

    private func emitSingleStream(samples: [Float]) -> [CMSampleBuffer] {
        let frameCount = samples.count / Int(channelCount)
        guard frameCount > 0 else { return [] }
        let chunkPTS = CMTimeAdd(basePTS, CMTime(value: emittedFrames, timescale: CMTimeScale(sampleRate)))
        emittedFrames += Int64(frameCount)
        if let sb = makeSampleBuffer(fromInterleaved: samples, pts: chunkPTS) {
            return [sb]
        }
        return []
    }

    private func trimFIFOIfNeeded(_ fifo: inout [Float]) {
        let maxSamples = maxBufferedFrames * Int(channelCount)
        if fifo.count > maxSamples {
            fifo.removeFirst(fifo.count - maxSamples)
        }
    }

    /// Applies adaptive vocal processing calibrated to macOS's active Control Center Mic Mode:
    /// - `.standard`: full 80Hz HPF + noise-gated Broadcast AGC (1.25x–4.5x) + gentle 2.5:1 vocal compressor.
    /// - `.voiceIsolation`: respects Apple's Neural Engine Voice Isolation DSP (skips double-HPF/heavy AGC, uses light 1.0x–1.75x polish).
    /// - `.wideSpectrum`: transparent pass-through (1.0x–1.3x, zero HPF) so ambient/music sound stays untouched.
    private func processBroadcastVocalChunk(_ samples: inout [Float], sampleCount: Int) -> Float {
        let frames = sampleCount / 2
        guard frames > 0 else { return 0 }

        var sumSq: Float = 0

        if macMicMode == .standard {
            // 1. 80 Hz High-Pass Filter removes desk thumps & fan hum before RMS measurement
            for f in 0..<frames {
                let iL = f * 2
                let iR = iL + 1
                let xL = samples[iL]
                let xR = samples[iR]

                let yL = hpAlpha * (hpPrevOutL + xL - hpPrevInL)
                let yR = hpAlpha * (hpPrevOutR + xR - hpPrevInR)
                hpPrevInL = xL; hpPrevOutL = yL
                hpPrevInR = xR; hpPrevOutR = yR

                samples[iL] = yL
                samples[iR] = yR
                sumSq += yL * yL + yR * yR
            }
        } else {
            // Voice Isolation (Apple Neural DSP already filters rumble & noise) or Wide Spectrum (preserve full spectrum)
            for i in 0..<sampleCount {
                let s = samples[i]
                sumSq += s * s
            }
        }

        let rawRMS = sqrtf(sumSq / Float(frames * 2))

        let minGain: Float
        let maxGain: Float
        let targetRMS: Float
        switch macMicMode {
        case .standard:
            minGain = agcMinGain
            maxGain = agcMaxGain
            targetRMS = agcTargetRMS
        case .voiceIsolation:
            // Apple Voice Isolation already normalizes & isolates voice — apply only light transparent leveling
            minGain = 1.0
            maxGain = 1.75
            targetRMS = 0.20
        case .wideSpectrum:
            // Preserve authentic wide-spectrum dynamics without pumping
            minGain = 1.0
            maxGain = 1.30
            targetRMS = 0.16
        }

        // Clamp starting gain cleanly if macOS Mic Mode changed live mid-recording
        let startGain = max(minGain, min(maxGain, currentMicGain))
        var nextGain = startGain
        if rawRMS >= agcNoiseGateRMS {
            let desiredGain = max(minGain, min(maxGain, targetRMS / max(0.001, rawRMS)))
            let agcCoeff: Float = (desiredGain < startGain) ? 0.25 : 0.08
            nextGain = startGain + (desiredGain - startGain) * agcCoeff
        }
        currentMicGain = nextGain
        lastAppliedMicGain = nextGain

        let gainStep = (nextGain - startGain) / Float(frames)
        for f in 0..<frames {
            let g = startGain + gainStep * Float(f)
            let iL = f * 2
            let iR = iL + 1
            if macMicMode == .wideSpectrum {
                samples[iL] = Self.softLimit(samples[iL] * g)
                samples[iR] = Self.softLimit(samples[iR] * g)
            } else {
                samples[iL] = Self.softCompressVocal(samples[iL] * g)
                samples[iR] = Self.softCompressVocal(samples[iR] * g)
            }
        }

        return rawRMS
    }

    @inline(__always)
    private static func softCompressVocal(_ x: Float) -> Float {
        let absX = abs(x)
        let threshold: Float = 0.58
        if absX <= threshold { return x }
        // Gentle 2.5:1 vocal compressor knee + soft peak limit
        let excess = absX - threshold
        let compressed = threshold + excess / 2.5
        let signedVal = x >= 0 ? compressed : -compressed
        return softLimit(signedVal)
    }

    @inline(__always)
    private static func softLimit(_ x: Float) -> Float {
        if x > 0.85 {
            return 0.85 + 0.15 * tanhf((x - 0.85) / 0.15)
        } else if x < -0.85 {
            return -0.85 + 0.15 * tanhf((x + 0.85) / 0.15)
        }
        return x
    }

    private static func computeRMS(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sumSq: Float = 0
        for s in samples { sumSq += s * s }
        return sqrtf(sumSq / Float(samples.count))
    }

    /// Directly extracts 48kHz Stereo Interleaved Float32 PCM from ANY CoreMedia audio CMSampleBuffer
    /// (Non-Interleaved Float32 from SCStream, Interleaved Float32 from AVCaptureAudioDataOutput, Int16/Int32, Mono/Multi-ch).
    public static func extractStereo48kFloat32(from sampleBuffer: CMSampleBuffer, isMicrophone: Bool) -> [Float]? {
        guard let fmtDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(fmtDesc) else {
            return nil
        }

        let asbd = asbdPtr.pointee
        let numFrames = CMSampleBufferGetNumSamples(sampleBuffer)
        guard numFrames > 0, asbd.mChannelsPerFrame > 0, asbd.mSampleRate > 0 else { return nil }

        // Query exact AudioBufferList byte size needed
        var bufferListSizeNeeded: Int = 0
        CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: &bufferListSizeNeeded,
            bufferListOut: nil,
            bufferListSize: 0,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: 0,
            blockBufferOut: nil
        )
        guard bufferListSizeNeeded > 0 else { return nil }

        let rawABL = UnsafeMutableRawPointer.allocate(
            byteCount: bufferListSizeNeeded,
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawABL.deallocate() }
        let ablPtr = rawABL.bindMemory(to: AudioBufferList.self, capacity: 1)

        var blockBuffer: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: ablPtr,
            bufferListSize: bufferListSizeNeeded,
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr else { return nil }

        let buffers = UnsafeMutableAudioBufferListPointer(ablPtr)
        guard !buffers.isEmpty else { return nil }

        let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let isSignedInt = (asbd.mFormatFlags & kAudioFormatFlagIsSignedInteger) != 0
        let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        let channels = Int(asbd.mChannelsPerFrame)
        let bits = Int(asbd.mBitsPerChannel)

        var stereo = [Float](repeating: 0.0, count: numFrames * 2)

        if isFloat && bits == 32 {
            if isNonInterleaved {
                // Standard SCStream System Audio format: Buffer 0 = Left Float32, Buffer 1 = Right Float32
                guard let ch0Data = buffers[0].mData else { return nil }
                let ch0 = ch0Data.assumingMemoryBound(to: Float.self)
                let avail0 = min(numFrames, Int(buffers[0].mDataByteSize) / MemoryLayout<Float>.size)

                if buffers.count >= 2, let ch1Data = buffers[1].mData {
                    let ch1 = ch1Data.assumingMemoryBound(to: Float.self)
                    let avail = min(avail0, Int(buffers[1].mDataByteSize) / MemoryLayout<Float>.size)
                    for i in 0..<avail {
                        stereo[i * 2] = ch0[i]
                        stereo[i * 2 + 1] = ch1[i]
                    }
                } else {
                    for i in 0..<avail0 {
                        let s = ch0[i]
                        stereo[i * 2] = s
                        stereo[i * 2 + 1] = s
                    }
                }
            } else {
                // Standard AVCaptureAudioDataOutput Interleaved Float32 format
                guard let mData = buffers[0].mData else { return nil }
                let ptr = mData.assumingMemoryBound(to: Float.self)
                let availFrames = min(numFrames, Int(buffers[0].mDataByteSize) / (MemoryLayout<Float>.size * channels))

                if channels == 2 {
                    for i in 0..<(availFrames * 2) {
                        stereo[i] = ptr[i]
                    }
                } else if channels == 1 {
                    for i in 0..<availFrames {
                        let s = ptr[i]
                        stereo[i * 2] = s
                        stereo[i * 2 + 1] = s
                    }
                } else {
                    // Multi-channel USB/XLR interface -> mix all input channels cleanly to stereo
                    let invCh = 1.0 / Float(channels)
                    for i in 0..<availFrames {
                        var sum: Float = 0
                        for c in 0..<channels { sum += ptr[i * channels + c] }
                        let s = sum * invCh
                        stereo[i * 2] = s
                        stereo[i * 2 + 1] = s
                    }
                }
            }
        } else if isSignedInt && bits == 16 {
            let scale: Float = 1.0 / 32768.0
            if isNonInterleaved {
                guard let ch0Data = buffers[0].mData else { return nil }
                let ch0 = ch0Data.assumingMemoryBound(to: Int16.self)
                let avail0 = min(numFrames, Int(buffers[0].mDataByteSize) / MemoryLayout<Int16>.size)
                if buffers.count >= 2, let ch1Data = buffers[1].mData {
                    let ch1 = ch1Data.assumingMemoryBound(to: Int16.self)
                    let avail = min(avail0, Int(buffers[1].mDataByteSize) / MemoryLayout<Int16>.size)
                    for i in 0..<avail {
                        stereo[i * 2] = Float(ch0[i]) * scale
                        stereo[i * 2 + 1] = Float(ch1[i]) * scale
                    }
                } else {
                    for i in 0..<avail0 {
                        let s = Float(ch0[i]) * scale
                        stereo[i * 2] = s
                        stereo[i * 2 + 1] = s
                    }
                }
            } else {
                guard let mData = buffers[0].mData else { return nil }
                let ptr = mData.assumingMemoryBound(to: Int16.self)
                let availFrames = min(numFrames, Int(buffers[0].mDataByteSize) / (MemoryLayout<Int16>.size * channels))
                for i in 0..<availFrames {
                    let l = Float(ptr[i * channels]) * scale
                    let r = (channels >= 2) ? Float(ptr[i * channels + 1]) * scale : l
                    stereo[i * 2] = l
                    stereo[i * 2 + 1] = r
                }
            }
        } else if isSignedInt && bits == 32 {
            let scale: Float = 1.0 / 2147483648.0
            guard let mData = buffers[0].mData else { return nil }
            let ptr = mData.assumingMemoryBound(to: Int32.self)
            let availFrames = min(numFrames, Int(buffers[0].mDataByteSize) / (MemoryLayout<Int32>.size * max(1, channels)))
            for i in 0..<availFrames {
                let l = Float(ptr[i * channels]) * scale
                let r = (channels >= 2) ? Float(ptr[i * channels + 1]) * scale : l
                stereo[i * 2] = l
                stereo[i * 2 + 1] = r
            }
        } else {
            return nil
        }

        // For microphones: if an external USB/XLR stereo mic only puts voice on Left (or Right) channel,
        // automatically center it cleanly into both ears so voice is never lopsided!
        if isMicrophone && numFrames > 0 {
            var energyL: Float = 0
            var energyR: Float = 0
            for i in 0..<numFrames {
                let l = stereo[i * 2]
                let r = stereo[i * 2 + 1]
                energyL += l * l
                energyR += r * r
            }
            if energyL > 1e-7 && energyR < energyL * 0.02 {
                for i in 0..<numFrames {
                    stereo[i * 2 + 1] = stereo[i * 2]
                }
            } else if energyR > 1e-7 && energyL < energyR * 0.02 {
                for i in 0..<numFrames {
                    stereo[i * 2] = stereo[i * 2 + 1]
                }
            }
        }

        // Resample smoothly if source sample rate differs from 48,000 Hz
        if abs(asbd.mSampleRate - 48_000.0) > 1.0 {
            return resampleStereoLinear(stereo, fromRate: asbd.mSampleRate, toRate: 48_000.0)
        }
        return stereo
    }

    private static func resampleStereoLinear(_ input: [Float], fromRate: Double, toRate: Double) -> [Float] {
        let inFrames = input.count / 2
        guard inFrames > 1 else { return input }
        let ratio = toRate / fromRate
        let outFrames = max(1, Int((Double(inFrames) * ratio).rounded()))
        var output = [Float](repeating: 0.0, count: outFrames * 2)
        let step = Double(inFrames - 1) / Double(max(1, outFrames - 1))

        for i in 0..<outFrames {
            let srcPos = Double(i) * step
            let idx0 = min(inFrames - 1, Int(srcPos))
            let idx1 = min(inFrames - 1, idx0 + 1)
            let frac = Float(srcPos - Double(idx0))

            let l0 = input[idx0 * 2]
            let l1 = input[idx1 * 2]
            let r0 = input[idx0 * 2 + 1]
            let r1 = input[idx1 * 2 + 1]
            output[i * 2] = l0 + (l1 - l0) * frac
            output[i * 2 + 1] = r0 + (r1 - r0) * frac
        }
        return output
    }

    private func makeSampleBuffer(fromInterleaved samples: [Float], pts: CMTime) -> CMSampleBuffer? {
        guard let fmtDesc = outputFormatDescription else { return nil }
        let frameCount = samples.count / Int(channelCount)
        guard frameCount > 0 else { return nil }

        let byteCount = samples.count * MemoryLayout<Float>.size
        var blockBuffer: CMBlockBuffer?
        let allocStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard allocStatus == kCMBlockBufferNoErr, let blockBuffer else { return nil }

        let copyStatus = samples.withUnsafeBytes { rawBuf in
            CMBlockBufferReplaceDataBytes(
                with: rawBuf.baseAddress!,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: byteCount
            )
        }
        guard copyStatus == kCMBlockBufferNoErr else { return nil }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(sampleRate)),
            presentationTimeStamp: pts,
            decodeTimeStamp: .invalid
        )

        var sampleBuffer: CMSampleBuffer?
        let sbStatus = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: fmtDesc,
            sampleCount: frameCount,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sampleBuffer
        )
        guard sbStatus == noErr else { return nil }
        return sampleBuffer
    }
}
