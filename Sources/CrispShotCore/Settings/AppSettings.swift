import AppKit
import Carbon.HIToolbox
import Foundation

/// Controls how DPI metadata is embedded into lossless PNG/TIFF exports.
/// Both modes preserve 100% of native physical backing pixels without any downscaling or compression loss.
public enum DPIMode: String, CaseIterable, Codable {
    case retinaNative = "retinaNative"
    case raw72DPI = "raw72DPI"

    public var displayName: String { L10n.dpiName(self) }
    public var subtitle: String { L10n.dpiSubtitle(self) }
}

/// Video recording quality presets — defaults to zero-compromise native Retina HEVC max quality,
/// with optional Apple ProRes 4444 studio lossless master.
public enum VideoQualityPreset: String, CaseIterable, Codable {
    case ultraHEVC = "ultraHEVC"
    case studioProRes4444 = "studioProRes4444"
    case compactH264 = "compactH264"

    public var displayName: String { L10n.videoQualityName(self) }
    public var subtitle: String { L10n.videoQualitySubtitle(self) }

    public var fileExtension: String {
        switch self {
        case .studioProRes4444: return "mov"
        case .ultraHEVC, .compactH264: return "mp4"
        }
    }
}

public enum VideoFrameRate: Int, CaseIterable, Codable {
    case fps30 = 30
    case fps60 = 60
    case fps120 = 120

    public var displayName: String {
        switch self {
        case .fps30: return "30 FPS"
        case .fps60: return "60 FPS"
        case .fps120: return "120 FPS (Gaming)"
        }
    }
}

/// Controls temporary/ephemeral drawings during video recording.
/// 0 = Unlimited, 1 = Max 1 drawing (auto-replaces previous), 2/3/5 = rolling window of latest N drawings.
public enum VideoMaxDrawingsOption: Int, CaseIterable, Codable {
    case unlimited = 0
    case one = 1
    case two = 2
    case three = 3
    case five = 5

    public var badgeText: String {
        self == .unlimited ? "∞" : "\(rawValue)"
    }

    public var displayName: String {
        L10n.maxDrawingsOptionLabel(rawValue)
    }

    public var next: VideoMaxDrawingsOption {
        let all = Self.allCases
        let idx = all.firstIndex(of: self) ?? 0
        return all[(idx + 1) % all.count]
    }
}

public struct HotkeyConfiguration: Codable, Equatable, Hashable {
    public var keyCode: UInt32
    public var carbonModifiers: UInt32

    public static let defaultCapture = HotkeyConfiguration(
        keyCode: UInt32(kVK_ANSI_2),
        carbonModifiers: UInt32(cmdKey | shiftKey)
    )

    public static let defaultScrollCapture = HotkeyConfiguration(
        keyCode: UInt32(kVK_ANSI_8),
        carbonModifiers: UInt32(cmdKey | shiftKey)
    )

    public static let defaultStartRecording = HotkeyConfiguration(
        keyCode: UInt32(kVK_ANSI_6),
        carbonModifiers: UInt32(cmdKey | shiftKey)
    )

    public static let defaultStopRecording = HotkeyConfiguration(
        keyCode: UInt32(kVK_ANSI_7),
        carbonModifiers: UInt32(cmdKey | shiftKey)
    )

    public static let defaultUndoVideoDrawing = HotkeyConfiguration(
        keyCode: UInt32(kVK_ANSI_Z),
        carbonModifiers: UInt32(cmdKey | optionKey)
    )

    public static let defaultClearVideoDrawings = HotkeyConfiguration(
        keyCode: UInt32(kVK_ANSI_X),
        carbonModifiers: UInt32(cmdKey | optionKey)
    )

    public init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }

    public var displayString: String {
        var parts = ""
        if (carbonModifiers & UInt32(controlKey)) != 0 { parts += "⌃" }
        if (carbonModifiers & UInt32(optionKey)) != 0 { parts += "⌥" }
        if (carbonModifiers & UInt32(shiftKey)) != 0 { parts += "⇧" }
        if (carbonModifiers & UInt32(cmdKey)) != 0 { parts += "⌘" }
        parts += Self.keyName(for: keyCode)
        return parts
    }

    public var menuKeyEquivalent: String {
        Self.menuEquivalent(for: keyCode)
    }

    public var menuModifierMask: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if (carbonModifiers & UInt32(cmdKey)) != 0 { flags.insert(.command) }
        if (carbonModifiers & UInt32(shiftKey)) != 0 { flags.insert(.shift) }
        if (carbonModifiers & UInt32(optionKey)) != 0 { flags.insert(.option) }
        if (carbonModifiers & UInt32(controlKey)) != 0 { flags.insert(.control) }
        return flags
    }

    public static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        return result
    }

    public static func keyName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Grave: return "`"
        case kVK_Space: return "Space"
        case kVK_Escape: return "⎋"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_Tab: return "⇥"
        case kVK_Return: return "↩"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        case kVK_F13: return "F13"
        case kVK_F14: return "F14"
        case kVK_F15: return "F15"
        default: return "Key\(keyCode)"
        }
    }

    private static func menuEquivalent(for keyCode: UInt32) -> String {
        let name = keyName(for: keyCode)
        return name.count == 1 ? name.lowercased() : ""
    }
}

public final class AppSettings: ObservableObject {
    public static let shared = AppSettings()

    public static let didChangeNotification = Notification.Name("CrispShot.AppSettingsDidChange")
    public static let hotkeyDidChangeNotification = Notification.Name("CrispShot.HotkeyDidChange")
    public static let languageDidChangeNotification = Notification.Name("CrispShot.LanguageDidChange")

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let language = "crispshot.language"
        static let dpiMode = "crispshot.dpiMode"
        static let captureHotkey = "crispshot.captureHotkey"
        static let scrollCaptureHotkey = "crispshot.scrollCaptureHotkey"
        static let startRecordingHotkey = "crispshot.startRecordingHotkey"
        static let stopRecordingHotkey = "crispshot.stopRecordingHotkey"
        static let undoVideoDrawingHotkey = "crispshot.undoVideoDrawingHotkey"
        static let clearVideoDrawingsHotkey = "crispshot.clearVideoDrawingsHotkey"
        static let saveDirectoryPath = "crispshot.saveDirectoryPath"
        static let videoSaveDirectoryPath = "crispshot.videoSaveDirectoryPath"
        static let videoQuality = "crispshot.videoQuality"
        static let videoFrameRate = "crispshot.videoFrameRate"
        static let recordSystemAudio = "crispshot.recordSystemAudio"
        static let recordMicrophone = "crispshot.recordMicrophone"
        static let selectedMicrophoneID = "crispshot.selectedMicrophoneID"
        static let autoDuckSystemAudio = "crispshot.autoDuckSystemAudio"
        static let recordCursor = "crispshot.recordCursor"
        static let copyVideoToClipboard = "crispshot.copyVideoToClipboard"
        static let videoMaxDrawings = "crispshot.videoMaxDrawings"
        static let hideSystemNotificationsInVideo = "crispshot.hideSystemNotificationsInVideo"
        static let hiddenVideoAppBundleIDs = "crispshot.hiddenVideoAppBundleIDs"
        static let playSound = "crispshot.playSound"
        static let showCursor = "crispshot.showCursor"
        static let showMagnifier = "crispshot.showMagnifier.v2"
    }

    @Published public var language: AppLanguage {
        didSet {
            defaults.set(language.rawValue, forKey: Keys.language)
            NotificationCenter.default.post(name: Self.languageDidChangeNotification, object: self)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    @Published public var dpiMode: DPIMode {
        didSet {
            defaults.set(dpiMode.rawValue, forKey: Keys.dpiMode)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    @Published public var captureHotkey: HotkeyConfiguration {
        didSet {
            if let data = try? JSONEncoder().encode(captureHotkey) {
                defaults.set(data, forKey: Keys.captureHotkey)
            }
            NotificationCenter.default.post(name: Self.hotkeyDidChangeNotification, object: self)
        }
    }

    @Published public var scrollCaptureHotkey: HotkeyConfiguration {
        didSet {
            if let data = try? JSONEncoder().encode(scrollCaptureHotkey) {
                defaults.set(data, forKey: Keys.scrollCaptureHotkey)
            }
            NotificationCenter.default.post(name: Self.hotkeyDidChangeNotification, object: self)
        }
    }

    @Published public var startRecordingHotkey: HotkeyConfiguration {
        didSet {
            if let data = try? JSONEncoder().encode(startRecordingHotkey) {
                defaults.set(data, forKey: Keys.startRecordingHotkey)
            }
            NotificationCenter.default.post(name: Self.hotkeyDidChangeNotification, object: self)
        }
    }

    @Published public var stopRecordingHotkey: HotkeyConfiguration {
        didSet {
            if let data = try? JSONEncoder().encode(stopRecordingHotkey) {
                defaults.set(data, forKey: Keys.stopRecordingHotkey)
            }
            NotificationCenter.default.post(name: Self.hotkeyDidChangeNotification, object: self)
        }
    }

    @Published public var undoVideoDrawingHotkey: HotkeyConfiguration {
        didSet {
            if let data = try? JSONEncoder().encode(undoVideoDrawingHotkey) {
                defaults.set(data, forKey: Keys.undoVideoDrawingHotkey)
            }
            NotificationCenter.default.post(name: Self.hotkeyDidChangeNotification, object: self)
        }
    }

    @Published public var clearVideoDrawingsHotkey: HotkeyConfiguration {
        didSet {
            if let data = try? JSONEncoder().encode(clearVideoDrawingsHotkey) {
                defaults.set(data, forKey: Keys.clearVideoDrawingsHotkey)
            }
            NotificationCenter.default.post(name: Self.hotkeyDidChangeNotification, object: self)
        }
    }

    @Published public var saveDirectoryPath: String {
        didSet {
            defaults.set(saveDirectoryPath, forKey: Keys.saveDirectoryPath)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    @Published public var videoSaveDirectoryPath: String {
        didSet {
            defaults.set(videoSaveDirectoryPath, forKey: Keys.videoSaveDirectoryPath)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    @Published public var videoQuality: VideoQualityPreset {
        didSet {
            defaults.set(videoQuality.rawValue, forKey: Keys.videoQuality)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    @Published public var videoFrameRate: VideoFrameRate {
        didSet {
            defaults.set(videoFrameRate.rawValue, forKey: Keys.videoFrameRate)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    @Published public var recordSystemAudio: Bool {
        didSet {
            defaults.set(recordSystemAudio, forKey: Keys.recordSystemAudio)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    /// Enabled by default so built-in or external microphone voice is captured alongside system audio.
    @Published public var recordMicrophone: Bool {
        didSet {
            defaults.set(recordMicrophone, forKey: Keys.recordMicrophone)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    /// Empty string = Automatic (External USB/Headset Mic First -> Built-In Mac Mic); otherwise AVCaptureDevice.uniqueID.
    @Published public var selectedMicrophoneID: String {
        didSet {
            defaults.set(selectedMicrophoneID, forKey: Keys.selectedMicrophoneID)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    /// Automatically lowers background screen/video audio when human voice is detected on the microphone.
    @Published public var autoDuckSystemAudio: Bool {
        didSet {
            defaults.set(autoDuckSystemAudio, forKey: Keys.autoDuckSystemAudio)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    @Published public var recordCursor: Bool {
        didSet {
            defaults.set(recordCursor, forKey: Keys.recordCursor)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    @Published public var copyVideoToClipboard: Bool {
        didSet {
            defaults.set(copyVideoToClipboard, forKey: Keys.copyVideoToClipboard)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    @Published public var videoMaxDrawings: VideoMaxDrawingsOption {
        didSet {
            defaults.set(videoMaxDrawings.rawValue, forKey: Keys.videoMaxDrawings)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    /// Excludes macOS Notification Center banners from recorded screen videos (default ON).
    @Published public var hideSystemNotificationsInVideo: Bool {
        didSet {
            defaults.set(hideSystemNotificationsInVideo, forKey: Keys.hideSystemNotificationsInVideo)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    /// Bundle IDs of specific user-selected apps excluded completely from recorded screen videos.
    @Published public var hiddenVideoAppBundleIDs: [String] {
        didSet {
            defaults.set(hiddenVideoAppBundleIDs, forKey: Keys.hiddenVideoAppBundleIDs)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    @Published public var playSound: Bool {
        didSet {
            defaults.set(playSound, forKey: Keys.playSound)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    @Published public var showCursor: Bool {
        didSet {
            defaults.set(showCursor, forKey: Keys.showCursor)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    /// Default OFF per user preference; toggleable in Settings.
    @Published public var showMagnifier: Bool {
        didSet {
            defaults.set(showMagnifier, forKey: Keys.showMagnifier)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    public var saveDirectoryURL: URL {
        resolveDirectory(saveDirectoryPath)
    }

    public var videoSaveDirectoryURL: URL {
        resolveDirectory(videoSaveDirectoryPath)
    }

    private func resolveDirectory(_ path: String) -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded, isDirectory: true)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            return url
        }
        return Self.defaultDesktopURL()
    }

    private static func defaultDesktopURL() -> URL {
        FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Desktop", isDirectory: true)
    }

    private init() {
        let desktopPath = Self.defaultDesktopURL().path

        if let rawLang = defaults.string(forKey: Keys.language),
           let lang = AppLanguage(rawValue: rawLang) {
            self.language = lang
        } else {
            self.language = .en
        }

        if let raw = defaults.string(forKey: Keys.dpiMode),
           let mode = DPIMode(rawValue: raw) {
            self.dpiMode = mode
        } else {
            self.dpiMode = .retinaNative
        }

        if let data = defaults.data(forKey: Keys.captureHotkey),
           let decoded = try? JSONDecoder().decode(HotkeyConfiguration.self, from: data) {
            self.captureHotkey = decoded
        } else {
            self.captureHotkey = .defaultCapture
        }

        if let data = defaults.data(forKey: Keys.scrollCaptureHotkey),
           let decoded = try? JSONDecoder().decode(HotkeyConfiguration.self, from: data) {
            self.scrollCaptureHotkey = decoded
        } else {
            self.scrollCaptureHotkey = .defaultScrollCapture
        }

        if let data = defaults.data(forKey: Keys.startRecordingHotkey),
           let decoded = try? JSONDecoder().decode(HotkeyConfiguration.self, from: data) {
            self.startRecordingHotkey = decoded
        } else {
            self.startRecordingHotkey = .defaultStartRecording
        }

        if let data = defaults.data(forKey: Keys.stopRecordingHotkey),
           let decoded = try? JSONDecoder().decode(HotkeyConfiguration.self, from: data) {
            self.stopRecordingHotkey = decoded
        } else {
            self.stopRecordingHotkey = .defaultStopRecording
        }

        if let data = defaults.data(forKey: Keys.undoVideoDrawingHotkey),
           let decoded = try? JSONDecoder().decode(HotkeyConfiguration.self, from: data) {
            self.undoVideoDrawingHotkey = decoded
        } else {
            self.undoVideoDrawingHotkey = .defaultUndoVideoDrawing
        }

        if let data = defaults.data(forKey: Keys.clearVideoDrawingsHotkey),
           let decoded = try? JSONDecoder().decode(HotkeyConfiguration.self, from: data) {
            self.clearVideoDrawingsHotkey = decoded
        } else {
            self.clearVideoDrawingsHotkey = .defaultClearVideoDrawings
        }

        if let savedPath = defaults.string(forKey: Keys.saveDirectoryPath), !savedPath.isEmpty {
            self.saveDirectoryPath = savedPath
        } else {
            self.saveDirectoryPath = desktopPath
        }

        if let videoPath = defaults.string(forKey: Keys.videoSaveDirectoryPath), !videoPath.isEmpty {
            self.videoSaveDirectoryPath = videoPath
        } else {
            self.videoSaveDirectoryPath = desktopPath
        }

        if let rawQ = defaults.string(forKey: Keys.videoQuality),
           let q = VideoQualityPreset(rawValue: rawQ) {
            self.videoQuality = q
        } else {
            self.videoQuality = .ultraHEVC
        }

        if let rawFPS = defaults.object(forKey: Keys.videoFrameRate) as? Int,
           let fps = VideoFrameRate(rawValue: rawFPS) {
            self.videoFrameRate = fps
        } else {
            self.videoFrameRate = .fps60
        }

        self.recordSystemAudio = defaults.object(forKey: Keys.recordSystemAudio) as? Bool ?? true
        self.recordMicrophone = defaults.object(forKey: Keys.recordMicrophone) as? Bool ?? true
        self.selectedMicrophoneID = defaults.string(forKey: Keys.selectedMicrophoneID) ?? ""
        self.autoDuckSystemAudio = defaults.object(forKey: Keys.autoDuckSystemAudio) as? Bool ?? true
        self.recordCursor = defaults.object(forKey: Keys.recordCursor) as? Bool ?? true
        self.copyVideoToClipboard = defaults.object(forKey: Keys.copyVideoToClipboard) as? Bool ?? true
        if let rawMax = defaults.object(forKey: Keys.videoMaxDrawings) as? Int,
           let opt = VideoMaxDrawingsOption(rawValue: rawMax) {
            self.videoMaxDrawings = opt
        } else {
            self.videoMaxDrawings = .unlimited
        }
        self.hideSystemNotificationsInVideo = defaults.object(forKey: Keys.hideSystemNotificationsInVideo) as? Bool ?? true
        self.hiddenVideoAppBundleIDs = defaults.stringArray(forKey: Keys.hiddenVideoAppBundleIDs) ?? []
        self.playSound = defaults.object(forKey: Keys.playSound) as? Bool ?? true
        self.showCursor = defaults.object(forKey: Keys.showCursor) as? Bool ?? false
        self.showMagnifier = defaults.object(forKey: Keys.showMagnifier) as? Bool ?? false
    }
}
