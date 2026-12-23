import AppKit
import AVFoundation
import CoreAudio
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit
import VideoToolbox

public struct RecordedVideoResult {
    public let fileURL: URL
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let durationSeconds: TimeInterval
    public let quality: VideoQualityPreset
    public let fps: Int
}

public enum VideoRecorderError: LocalizedError {
    case permissionDenied
    case displayNotFound
    case writerInitializationFailed(String)
    case noFramesCaptured
    case writerFailed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return L10n.permissionMessage
        case .displayNotFound:
            return "Target display not found."
        case .writerInitializationFailed(let msg):
            return "Could not initialize video encoder: \(msg)"
        case .noFramesCaptured:
            return "Recording ended before any frames were captured."
        case .writerFailed(let msg):
            return "Video saving failed: \(msg)"
        }
    }
}

/// Captures a screen region at 100% native Retina pixel resolution (1:1 aligned, zero resampling)
/// via ScreenCaptureKit (Video + System Audio) paired with direct AVCaptureSession Microphone capture
/// (supporting built-in, USB/pro external, and Bluetooth headset mics reliably at 48kHz Stereo Float32),
/// mixed live through RealTimeAudioMixer with Voice-Priority Sidechain Auto-Ducking.
public final class ScreenVideoRecorder: NSObject, @unchecked Sendable {
    private var stream: SCStream?
    private var activeStreamConfig: SCStreamConfiguration?
    private var activeDisplayID: CGDirectDisplayID = 0
    private var activeAnnotationWindowID: CGWindowID = 0
    private var hideSystemNotifications: Bool = true
    private var hiddenAppBundleIDs: Set<String> = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var micCaptureSession: AVCaptureSession?
    private var micAudioOutput: AVCaptureAudioDataOutput?
    private let micControlQueue = DispatchQueue(label: "com.crispshot.micHotSwap", qos: .userInitiated)
    private var preferredMicrophoneID: String?
    private var activeMicrophoneID: String?
    private var micNotificationObservers: [NSObjectProtocol] = []
    private var coreAudioDevicesListener: AudioObjectPropertyListenerBlock?
    private var coreAudioDefaultInputListener: AudioObjectPropertyListenerBlock?
    private var hotSwapWorkItem: DispatchWorkItem?
    private var pendingRecentDeviceID: String?

    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var audioInput: AVAssetWriterInput?
    private var audioMixer: RealTimeAudioMixer?

    private let writerQueue = DispatchQueue(label: "com.crispshot.videoWriter", qos: .userInitiated)
    private var sessionStarted = false
    private var firstVideoPTS: CMTime = .invalid
    private var lastAdjustedVideoPTS: CMTime = .invalid
    private var isPausedState = false
    private var pauseStartPTS: CMTime = .invalid
    private var totalPausedDuration: CMTime = .zero
    private var pendingResumeResync = false
    private var isStopping = false
    private var frameCount = 0

    private var outputURL: URL?
    private var videoWidth: Int = 0
    private var videoHeight: Int = 0
    private var activeQuality: VideoQualityPreset = .ultraHEVC
    private var activeFPS: Int = 60

    public private(set) var isCapturingSystemAudio: Bool = false
    public private(set) var isCapturingMicrophone: Bool = false
    public private(set) var activeMicrophoneName: String?

    public var onUnexpectedStop: ((Error?) -> Void)?
    public var onMicLevel: ((Float) -> Void)?
    public var onActiveMicrophoneChanged: ((String) -> Void)?

    public override init() {
        super.init()
    }

    public func setSystemAudioMuted(_ muted: Bool) {
        writerQueue.async { [weak self] in
            self?.audioMixer?.isSystemMuted = muted
        }
    }

    public func setMicrophoneMuted(_ muted: Bool) {
        writerQueue.async { [weak self] in
            self?.audioMixer?.isMicMuted = muted
        }
    }

    public func setPaused(_ paused: Bool) {
        writerQueue.async { [weak self] in
            guard let self, self.isPausedState != paused else { return }
            self.isPausedState = paused
            if paused {
                self.pauseStartPTS = .invalid
                self.audioMixer?.flushForPause()
            } else {
                self.pendingResumeResync = true
            }
        }
    }

    public func setCursorVisible(_ visible: Bool) {
        guard let scStream = stream, let cfg = activeStreamConfig else { return }
        cfg.showsCursor = visible
        Task {
            try? await scStream.updateConfiguration(cfg)
        }
    }

    /// Syncs macOS Control Center Mic Mode (Standard / Voice Isolation / Wide Spectrum) live into the audio mixer.
    public func syncMacMicrophoneMode(_ mode: MacMicrophoneMode) {
        writerQueue.async { [weak self] in
            self?.audioMixer?.macMicMode = mode
        }
    }

    public func startRecording(
        displayID: CGDirectDisplayID,
        selectionInDisplayPoints: CGRect,
        backingScaleFactor: CGFloat,
        annotationWindowID: CGWindowID,
        hideSystemNotifications: Bool,
        hiddenAppBundleIDs: Set<String>,
        quality: VideoQualityPreset,
        fps: VideoFrameRate,
        capturesSystemAudio: Bool,
        capturesMicrophone: Bool,
        microphoneDeviceID: String?,
        autoDuckSystemAudio: Bool,
        showsCursor: Bool,
        outputDirectory: URL
    ) async throws -> (systemActive: Bool, micActive: Bool, micName: String?, micPermissionDenied: Bool) {
        self.activeDisplayID = displayID
        self.activeAnnotationWindowID = annotationWindowID
        self.hideSystemNotifications = hideSystemNotifications
        self.hiddenAppBundleIDs = hiddenAppBundleIDs
        // 1. Resolve Microphone permission & best connected device (External USB/Headset > Built-In Mac Mic)
        var effectiveMicDevice: AVCaptureDevice?
        var micDenied = false

        if capturesMicrophone {
            let granted: Bool
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized:
                granted = true
            case .notDetermined:
                granted = await AVCaptureDevice.requestAccess(for: .audio)
                micDenied = !granted
            case .denied, .restricted:
                granted = false
                micDenied = true
            @unknown default:
                granted = false
            }

            if granted {
                effectiveMicDevice = AudioDeviceCatalog.resolveCaptureDevice(preferredID: microphoneDeviceID)
            }
        }

        // 2. Fetch ScreenCaptureKit shareable display
        let shareable: SCShareableContent
        do {
            shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            if !ScreenCaptureEngine.hasScreenCapturePermission() {
                throw VideoRecorderError.permissionDenied
            }
            throw VideoRecorderError.writerInitializationFailed(error.localizedDescription)
        }

        guard let scDisplay = shareable.displays.first(where: { $0.displayID == displayID }) else {
            throw VideoRecorderError.displayNotFound
        }

        // 3. Pixel-exact 1:1 even Retina dimensions
        let scale = max(1.0, backingScaleFactor)
        let normSel = selectionInDisplayPoints.standardized
        let rawPxW = Int((normSel.width * scale).rounded())
        let rawPxH = Int((normSel.height * scale).rounded())
        let alignedPxW = max(2, (rawPxW / 2) * 2)
        let alignedPxH = max(2, (rawPxH / 2) * 2)

        let alignedOriginX = (normSel.minX * scale).rounded() / scale
        let alignedOriginY = (normSel.minY * scale).rounded() / scale
        let alignedSourceRect = CGRect(
            x: alignedOriginX,
            y: alignedOriginY,
            width: CGFloat(alignedPxW) / scale,
            height: CGFloat(alignedPxH) / scale
        )

        self.videoWidth = alignedPxW
        self.videoHeight = alignedPxH
        self.activeQuality = quality
        self.activeFPS = fps.rawValue

        // 4. Configure AVCaptureSession for reliable built-in + external USB/Bluetooth/3.5mm mic capture
        self.preferredMicrophoneID = (microphoneDeviceID?.isEmpty == false) ? microphoneDeviceID : nil
        var configuredMicSession: AVCaptureSession?
        var configuredMicOutput: AVCaptureAudioDataOutput?
        var effectiveMicEnabled = false

        if let micDevice = effectiveMicDevice,
           let built = buildMicSession(for: micDevice) {
            configuredMicSession = built.session
            configuredMicOutput = built.output
            effectiveMicEnabled = true
            self.activeMicrophoneID = micDevice.uniqueID
            self.activeMicrophoneName = micDevice.localizedName
        } else {
            self.activeMicrophoneID = nil
            self.activeMicrophoneName = nil
        }

        let captureSystemStream = true
        let initialSystemMuted = !capturesSystemAudio

        self.isCapturingSystemAudio = captureSystemStream
        self.isCapturingMicrophone = effectiveMicEnabled

        let url = Self.makeUniqueVideoURL(in: outputDirectory, fileExtension: quality.fileExtension)
        self.outputURL = url

        // 5. Configure AVAssetWriter
        let fileType: AVFileType = (quality == .studioProRes4444) ? .mov : .mp4
        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: url, fileType: fileType)
        } catch {
            throw VideoRecorderError.writerInitializationFailed(error.localizedDescription)
        }

        let videoSettings = Self.makeVideoSettings(
            width: alignedPxW,
            height: alignedPxH,
            quality: quality,
            fps: fps.rawValue
        )
        let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        vInput.expectsMediaDataInRealTime = true

        let sourcePixelAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: alignedPxW,
            kCVPixelBufferHeightKey as String: alignedPxH,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: vInput,
            sourcePixelBufferAttributes: sourcePixelAttrs
        )

        guard writer.canAdd(vInput) else {
            throw VideoRecorderError.writerInitializationFailed("Cannot attach video input to writer.")
        }
        writer.add(vInput)

        // Single universal high-bitrate 48kHz Stereo AAC track fed by RealTimeAudioMixer
        var aInput: AVAssetWriterInput?
        var mixer: RealTimeAudioMixer?
        if captureSystemStream || effectiveMicEnabled {
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 256_000
            ]
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            input.expectsMediaDataInRealTime = true
            if writer.canAdd(input) {
                writer.add(input)
                aInput = input
                let m = RealTimeAudioMixer(
                    capturesSystem: captureSystemStream,
                    capturesMic: effectiveMicEnabled,
                    autoDuckSystemAudio: autoDuckSystemAudio
                )
                m.isSystemMuted = initialSystemMuted
                m.isMicMuted = false
                m.onMicLevel = { [weak self] level in
                    self?.onMicLevel?(level)
                }
                mixer = m
            }
        }

        guard writer.startWriting() else {
            throw VideoRecorderError.writerInitializationFailed(writer.error?.localizedDescription ?? "Unknown writer start failure")
        }

        writerQueue.sync {
            self.assetWriter = writer
            self.videoInput = vInput
            self.pixelBufferAdaptor = adaptor
            self.audioInput = aInput
            self.audioMixer = mixer
            self.sessionStarted = false
            self.firstVideoPTS = .invalid
            self.lastAdjustedVideoPTS = .invalid
            self.isPausedState = false
            self.pauseStartPTS = .invalid
            self.totalPausedDuration = .zero
            self.pendingResumeResync = false
            self.isStopping = false
            self.frameCount = 0
        }

        // 6. Configure SCStream content filter:
        //    - ALWAYS exclude CrispShot's entire app (guarantees border, pill, settings & ALL future ToastHUD popups NEVER appear in video!)
        //    - Explicitly EXCEPT ONLY LiveVideoAnnotationWindow so live drawings ARE captured in the video!
        //    - Exclude macOS Notification Center (if hideSystemNotifications == true) and any user-selected hidden apps!
        let filter = Self.buildContentFilter(
            display: scDisplay,
            shareable: shareable,
            annotationWindowID: annotationWindowID,
            hideSystemNotifications: hideSystemNotifications,
            hiddenAppBundleIDs: hiddenAppBundleIDs
        )

        let config = SCStreamConfiguration()
        config.sourceRect = alignedSourceRect
        config.width = alignedPxW
        config.height = alignedPxH
        config.scalesToFit = false
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps.rawValue))
        config.queueDepth = 8
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = showsCursor
        config.capturesAudio = captureSystemStream
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2

        let displayCS = CGDisplayCopyColorSpace(displayID)
        if let name = displayCS.name {
            config.colorSpaceName = name
        } else {
            config.colorSpaceName = CGColorSpace.displayP3
        }

        let scStream = SCStream(filter: filter, configuration: config, delegate: self)
        try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: writerQueue)
        if captureSystemStream {
            try scStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: writerQueue)
        }

        // Start microphone capture session first so mic frames are flowing seamlessly on video frame 1
        if let micSession = configuredMicSession {
            micControlQueue.sync {
                self.micCaptureSession = micSession
                self.micAudioOutput = configuredMicOutput
                micSession.startRunning()
            }
            installLiveMicrophoneHotSwapListeners()
        }

        do {
            try await scStream.startCapture()
        } catch {
            removeLiveMicrophoneHotSwapListeners()
            micControlQueue.sync {
                self.micAudioOutput?.setSampleBufferDelegate(nil, queue: nil)
                self.micCaptureSession?.stopRunning()
                self.micCaptureSession = nil
                self.micAudioOutput = nil
            }
            throw error
        }

        self.activeStreamConfig = config
        self.stream = scStream
        installPrivacyFilterListeners()

        return (
            systemActive: capturesSystemAudio,
            micActive: effectiveMicEnabled,
            micName: self.activeMicrophoneName,
            micPermissionDenied: micDenied
        )
    }

    public func stopRecording() async throws -> RecordedVideoResult {
        writerQueue.sync {
            self.isStopping = true
        }

        removeLiveMicrophoneHotSwapListeners()
        removePrivacyFilterListeners()
        micControlQueue.sync {
            self.hotSwapWorkItem?.cancel()
            self.hotSwapWorkItem = nil
            self.micAudioOutput?.setSampleBufferDelegate(nil, queue: nil)
            self.micCaptureSession?.stopRunning()
            self.micCaptureSession = nil
            self.micAudioOutput = nil
        }

        if let scStream = stream {
            try? await scStream.stopCapture()
            self.stream = nil
            self.activeStreamConfig = nil
        }

        return try await withCheckedThrowingContinuation { continuation in
            writerQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: VideoRecorderError.writerFailed("Recorder deallocated"))
                    return
                }

                guard let writer = self.assetWriter, let url = self.outputURL else {
                    continuation.resume(throwing: VideoRecorderError.writerFailed("No active writer"))
                    return
                }

                if !self.sessionStarted || self.frameCount == 0 {
                    writer.cancelWriting()
                    try? FileManager.default.removeItem(at: url)
                    self.cleanupWriterReferences()
                    continuation.resume(throwing: VideoRecorderError.noFramesCaptured)
                    return
                }

                self.videoInput?.markAsFinished()
                self.audioInput?.markAsFinished()

                let duration: TimeInterval
                if self.firstVideoPTS.isValid && self.lastAdjustedVideoPTS.isValid {
                    duration = max(0.1, CMTimeGetSeconds(CMTimeSubtract(self.lastAdjustedVideoPTS, self.firstVideoPTS)))
                } else {
                    duration = 0.1
                }

                let w = self.videoWidth
                let h = self.videoHeight
                let q = self.activeQuality
                let fps = self.activeFPS

                writer.finishWriting { [weak self] in
                    let status = writer.status
                    let errorDesc = writer.error?.localizedDescription
                    self?.writerQueue.async {
                        self?.cleanupWriterReferences()
                    }
                    if status == .completed {
                        continuation.resume(returning: RecordedVideoResult(
                            fileURL: url,
                            pixelWidth: w,
                            pixelHeight: h,
                            durationSeconds: duration,
                            quality: q,
                            fps: fps
                        ))
                    } else {
                        continuation.resume(throwing: VideoRecorderError.writerFailed(errorDesc ?? "Status: \(status.rawValue)"))
                    }
                }
            }
        }
    }

    private func cleanupWriterReferences() {
        assetWriter = nil
        videoInput = nil
        pixelBufferAdaptor = nil
        audioInput = nil
        audioMixer?.reset()
        audioMixer = nil
        sessionStarted = false
        firstVideoPTS = .invalid
        lastAdjustedVideoPTS = .invalid
        isPausedState = false
        pauseStartPTS = .invalid
        totalPausedDuration = .zero
        pendingResumeResync = false
        frameCount = 0
        isCapturingSystemAudio = false
        isCapturingMicrophone = false
        activeMicrophoneID = nil
        activeMicrophoneName = nil
        preferredMicrophoneID = nil
    }

    // MARK: - Content Filter (CrispShot Self-Exclusion + Notifications & Hidden Apps Privacy Shield)

    private static let systemNotificationBundleIDs: Set<String> = [
        "com.apple.notificationcenterui",
        "com.apple.UserNotificationCenter"
    ]

    private static func buildContentFilter(
        display: SCDisplay,
        shareable: SCShareableContent,
        annotationWindowID: CGWindowID,
        hideSystemNotifications: Bool,
        hiddenAppBundleIDs: Set<String>
    ) -> SCContentFilter {
        let myPID = ProcessInfo.processInfo.processIdentifier
        var targetBundleIDs = hiddenAppBundleIDs
        if hideSystemNotifications {
            targetBundleIDs.formUnion(systemNotificationBundleIDs)
        }

        let excludedApps = shareable.applications.filter { app in
            if app.processID == myPID { return true }
            if targetBundleIDs.contains(app.bundleIdentifier) { return true }
            return false
        }

        // Only CrispShot's transparent live drawing layer is excepted so user's drawings appear in video,
        // while every other CrispShot window (border, control pill, ALL future ToastHUD popups) is excluded forever!
        let exceptedWindows = shareable.windows.filter { $0.windowID == annotationWindowID }

        return SCContentFilter(
            display: display,
            excludingApplications: excludedApps,
            exceptingWindows: exceptedWindows
        )
    }

    private func installPrivacyFilterListeners() {
        removePrivacyFilterListeners()

        let launchObs = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshPrivacyContentFilterLive()
        }

        let settingsObs = NotificationCenter.default.addObserver(
            forName: AppSettings.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.hideSystemNotifications = AppSettings.shared.hideSystemNotificationsInVideo
            self.hiddenAppBundleIDs = Set(AppSettings.shared.hiddenVideoAppBundleIDs)
            self.refreshPrivacyContentFilterLive()
        }

        workspaceObservers = [launchObs, settingsObs]
    }

    private func removePrivacyFilterListeners() {
        for obs in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            NotificationCenter.default.removeObserver(obs)
        }
        workspaceObservers.removeAll()
    }

    private func refreshPrivacyContentFilterLive() {
        guard let scStream = stream else { return }
        let displayID = activeDisplayID
        let annoID = activeAnnotationWindowID
        let hideNotifs = hideSystemNotifications
        let hiddenBundles = hiddenAppBundleIDs

        Task {
            guard let shareable = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
                  let scDisplay = shareable.displays.first(where: { $0.displayID == displayID }) else {
                return
            }
            let newFilter = Self.buildContentFilter(
                display: scDisplay,
                shareable: shareable,
                annotationWindowID: annoID,
                hideSystemNotifications: hideNotifs,
                hiddenAppBundleIDs: hiddenBundles
            )
            try? await scStream.updateContentFilter(newFilter)
        }
    }

    // MARK: - Live Mid-Recording Microphone Hot-Swap (USB / 3.5mm Headset / Bluetooth / Built-In Fallback)

    private func buildMicSession(for device: AVCaptureDevice) -> (session: AVCaptureSession, output: AVCaptureAudioDataOutput)? {
        let session = AVCaptureSession()
        session.beginConfiguration()
        guard let micInput = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(micInput) else {
            session.commitConfiguration()
            return nil
        }
        session.addInput(micInput)

        let audioOut = AVCaptureAudioDataOutput()
        // Capture 48kHz Float32 PCM at the mic's native channel count (avoids AVFoundation's -3 dB mono->stereo pan drop!).
        audioOut.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000.0,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        audioOut.setSampleBufferDelegate(self, queue: writerQueue)

        guard session.canAddOutput(audioOut) else {
            session.commitConfiguration()
            return nil
        }
        session.addOutput(audioOut)
        session.commitConfiguration()
        return (session, audioOut)
    }

    private func installLiveMicrophoneHotSwapListeners() {
        removeLiveMicrophoneHotSwapListeners()
        let nc = NotificationCenter.default

        let connectedObs = nc.addObserver(
            forName: AVCaptureDevice.wasConnectedNotification,
            object: nil,
            queue: nil
        ) { [weak self] note in
            guard let self,
                  let dev = note.object as? AVCaptureDevice,
                  dev.hasMediaType(.audio) else { return }
            self.scheduleMicHotSwap(recentlyConnectedID: dev.uniqueID, delay: 0.25)
        }

        let disconnectedObs = nc.addObserver(
            forName: AVCaptureDevice.wasDisconnectedNotification,
            object: nil,
            queue: nil
        ) { [weak self] note in
            guard let self,
                  let dev = note.object as? AVCaptureDevice,
                  dev.hasMediaType(.audio) else { return }
            self.scheduleMicHotSwap(recentlyConnectedID: nil, delay: 0.15)
        }

        let runtimeErrObs = nc.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification,
            object: nil,
            queue: nil
        ) { [weak self] note in
            guard let self else { return }
            if let erroredSession = note.object as? AVCaptureSession,
               erroredSession === self.micCaptureSession {
                self.scheduleMicHotSwap(recentlyConnectedID: nil, delay: 0.20, forceRestart: true)
            }
        }

        micNotificationObservers = [connectedObs, disconnectedObs, runtimeErrObs]

        // CoreAudio system listeners catch 3.5mm headset jack, Bluetooth AirPods, and USB hardware changes immediately
        var devicesAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let devBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.scheduleMicHotSwap(recentlyConnectedID: nil, delay: 0.28)
        }
        if AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &devicesAddr,
            micControlQueue,
            devBlock
        ) == noErr {
            coreAudioDevicesListener = devBlock
        }

        var defaultInputAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let defBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.scheduleMicHotSwap(recentlyConnectedID: nil, delay: 0.25)
        }
        if AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &defaultInputAddr,
            micControlQueue,
            defBlock
        ) == noErr {
            coreAudioDefaultInputListener = defBlock
        }
    }

    private func removeLiveMicrophoneHotSwapListeners() {
        for obs in micNotificationObservers {
            NotificationCenter.default.removeObserver(obs)
        }
        micNotificationObservers.removeAll()

        if let devBlock = coreAudioDevicesListener {
            var devicesAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &devicesAddr,
                micControlQueue,
                devBlock
            )
            coreAudioDevicesListener = nil
        }

        if let defBlock = coreAudioDefaultInputListener {
            var defaultInputAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultInputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &defaultInputAddr,
                micControlQueue,
                defBlock
            )
            coreAudioDefaultInputListener = nil
        }
    }

    private func scheduleMicHotSwap(
        recentlyConnectedID: String?,
        delay: TimeInterval,
        forceRestart: Bool = false
    ) {
        micControlQueue.async { [weak self] in
            guard let self else { return }
            if let recent = recentlyConnectedID {
                self.pendingRecentDeviceID = recent
            }
            self.hotSwapWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                let recent = self.pendingRecentDeviceID
                self.pendingRecentDeviceID = nil
                self.performMicHotSwapOnControlQueue(recentlyConnectedID: recent, forceRestart: forceRestart)
            }
            self.hotSwapWorkItem = work
            self.micControlQueue.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    private func performMicHotSwapOnControlQueue(recentlyConnectedID: String?, forceRestart: Bool) {
        let stopping = writerQueue.sync { self.isStopping }
        guard !stopping, isCapturingMicrophone else { return }

        guard let targetDevice = AudioDeviceCatalog.resolveCaptureDevice(
            preferredID: preferredMicrophoneID,
            recentlyConnectedID: recentlyConnectedID
        ) else {
            return
        }

        let currentRunning = micCaptureSession?.isRunning ?? false
        let currentStillConnected = (micCaptureSession?.inputs.first as? AVCaptureDeviceInput)?.device.isConnected ?? false
        let deviceChanged = (targetDevice.uniqueID != activeMicrophoneID)

        guard deviceChanged || !currentRunning || !currentStillConnected || forceRestart else {
            return
        }

        // Spin up a brand-new AVCaptureSession for the new mic so USB unplug errors can never stall capture!
        guard let built = buildMicSession(for: targetDevice) else {
            // Bluetooth headsets occasionally need an extra 0.5s after connecting for SCO/HFP mic activation -> retry once!
            if recentlyConnectedID != nil {
                scheduleMicHotSwap(recentlyConnectedID: nil, delay: 0.65, forceRestart: true)
            }
            return
        }

        let oldOutput = micAudioOutput
        let oldSession = micCaptureSession
        oldOutput?.setSampleBufferDelegate(nil, queue: nil)
        oldSession?.stopRunning()

        self.micCaptureSession = built.session
        self.micAudioOutput = built.output
        self.activeMicrophoneID = targetDevice.uniqueID
        self.activeMicrophoneName = targetDevice.localizedName

        writerQueue.async { [weak self] in
            self?.audioMixer?.resetMicForHotSwap()
        }

        built.session.startRunning()

        if deviceChanged {
            let newName = targetDevice.localizedName
            DispatchQueue.main.async { [weak self] in
                self?.onActiveMicrophoneChanged?(newName)
            }
        }
    }

    private static func makeVideoSettings(
        width: Int,
        height: Int,
        quality: VideoQualityPreset,
        fps: Int
    ) -> [String: Any] {
        let p3ColorProps: [String: Any] = [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_P3_D65,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
        ]

        let pixelsPerSecond = Double(width) * Double(height) * Double(fps)

        switch quality {
        case .ultraHEVC:
            let targetBitrate = max(24_000_000, min(145_000_000, Int(pixelsPerSecond * 0.24)))
            return [
                AVVideoCodecKey: AVVideoCodecType.hevc,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoColorPropertiesKey: p3ColorProps,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: targetBitrate,
                    AVVideoQualityKey: 0.96,
                    AVVideoExpectedSourceFrameRateKey: fps,
                    AVVideoMaxKeyFrameIntervalKey: fps * 2,
                    AVVideoAllowFrameReorderingKey: false
                ] as [String: Any]
            ]

        case .studioProRes4444:
            return [
                AVVideoCodecKey: AVVideoCodecType.proRes4444,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoColorPropertiesKey: p3ColorProps
            ]

        case .compactH264:
            let targetBitrate = max(12_000_000, min(55_000_000, Int(pixelsPerSecond * 0.12)))
            return [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoColorPropertiesKey: p3ColorProps,
                AVVideoCompressionPropertiesKey: [
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                    AVVideoAverageBitRateKey: targetBitrate,
                    AVVideoExpectedSourceFrameRateKey: fps,
                    AVVideoMaxKeyFrameIntervalKey: fps * 2,
                    AVVideoAllowFrameReorderingKey: false
                ] as [String: Any]
            ]
        }
    }

    private static func makeUniqueVideoURL(in directory: URL, fileExtension: String) -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let baseName = "CrispShot Video \(formatter.string(from: Date()))"

        var target = directory.appendingPathComponent("\(baseName).\(fileExtension)")
        var suffix = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = directory.appendingPathComponent("\(baseName) (\(suffix)).\(fileExtension)")
            suffix += 1
        }
        return target
    }
}

// MARK: - SCStreamOutput & SCStreamDelegate (Screen Video + System Audio)

extension ScreenVideoRecorder: SCStreamOutput, SCStreamDelegate {
    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        // Executed serially on writerQueue
        guard !isStopping,
              let writer = assetWriter,
              writer.status == .writing,
              CMSampleBufferDataIsReady(sampleBuffer) else {
            return
        }

        let rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard rawPTS.isValid else { return }

        if isPausedState {
            if type == .screen && !pauseStartPTS.isValid {
                pauseStartPTS = rawPTS
            }
            return
        }

        switch type {
        case .screen:
            guard let attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let statusRaw = attachmentsArray.first?[.status] as? Int,
                  let status = SCFrameStatus(rawValue: statusRaw),
                  status == .complete,
                  let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                return
            }

            if pendingResumeResync {
                if pauseStartPTS.isValid {
                    let frameStep = CMTime(value: 1, timescale: CMTimeScale(max(1, activeFPS)))
                    let rawGap = CMTimeSubtract(rawPTS, pauseStartPTS)
                    let netGap = CMTimeSubtract(rawGap, frameStep)
                    if CMTimeCompare(netGap, .zero) > 0 {
                        totalPausedDuration = CMTimeAdd(totalPausedDuration, netGap)
                    }
                }
                pauseStartPTS = .invalid
                pendingResumeResync = false
                let resumedPTS = CMTimeSubtract(rawPTS, totalPausedDuration)
                audioMixer?.resyncTimeline(to: resumedPTS)
            }

            let pts = CMTimeSubtract(rawPTS, totalPausedDuration)

            if !sessionStarted {
                writer.startSession(atSourceTime: pts)
                sessionStarted = true
                firstVideoPTS = pts
                // Lock the audio mixer timeline strictly to exact video frame 1 PTS!
                audioMixer?.startTimeline(at: pts)
            }

            if lastAdjustedVideoPTS.isValid && CMTimeCompare(pts, lastAdjustedVideoPTS) <= 0 {
                return
            }

            if let vInput = videoInput, vInput.isReadyForMoreMediaData, let adaptor = pixelBufferAdaptor {
                if adaptor.append(pixelBuffer, withPresentationTime: pts) {
                    lastAdjustedVideoPTS = pts
                    frameCount += 1
                }
            }

        case .audio:
            guard sessionStarted,
                  !pendingResumeResync,
                  let mixer = audioMixer,
                  let aInput = audioInput else {
                return
            }
            let mixedBuffers = mixer.ingest(sampleBuffer: sampleBuffer, isMicrophone: false)
            for outSB in mixedBuffers where aInput.isReadyForMoreMediaData {
                aInput.append(outSB)
            }

        default:
            break
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            self?.onUnexpectedStop?(error)
        }
    }
}

// MARK: - AVCaptureAudioDataOutputSampleBufferDelegate (Built-in, External USB, & Bluetooth Microphones)

extension ScreenVideoRecorder: AVCaptureAudioDataOutputSampleBufferDelegate {
    public func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        // Executed serially on writerQueue — zero cross-clock PTS rejection!
        guard !isStopping,
              !isPausedState,
              !pendingResumeResync,
              sessionStarted,
              let writer = assetWriter,
              writer.status == .writing,
              let mixer = audioMixer,
              let aInput = audioInput,
              CMSampleBufferDataIsReady(sampleBuffer) else {
            return
        }

        let mixedBuffers = mixer.ingest(sampleBuffer: sampleBuffer, isMicrophone: true)
        for outSB in mixedBuffers where aInput.isReadyForMoreMediaData {
            aInput.append(outSB)
        }
    }
}
