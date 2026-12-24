import AppKit
import AVFoundation
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

/// Interactive macOS shortcut recorder button that captures global hotkey combinations.
struct HotkeyRecorderButton: NSViewRepresentable {
    @Binding var hotkey: HotkeyConfiguration
    var pressKeysPrompt: String
    var allowBareUtilityKeys: Bool = false
    var onRecordingStateChanged: (Bool) -> Void

    func makeNSView(context: Context) -> ShortcutCaptureNSButton {
        let btn = ShortcutCaptureNSButton()
        btn.hotkey = hotkey
        btn.pressKeysPrompt = pressKeysPrompt
        btn.allowBareUtilityKeys = allowBareUtilityKeys
        btn.onHotkeyRecorded = { newHotkey in
            DispatchQueue.main.async {
                self.hotkey = newHotkey
            }
        }
        btn.onRecordingChanged = onRecordingStateChanged
        return btn
    }

    func updateNSView(_ nsView: ShortcutCaptureNSButton, context: Context) {
        nsView.pressKeysPrompt = pressKeysPrompt
        nsView.allowBareUtilityKeys = allowBareUtilityKeys
        if !nsView.isRecording {
            nsView.hotkey = hotkey
        }
    }
}

final class ShortcutCaptureNSButton: NSButton {
    var hotkey: HotkeyConfiguration = .defaultCapture {
        didSet { updateTitle() }
    }
    var pressKeysPrompt: String = "Press keys… (Esc)" {
        didSet { if isRecording { updateTitle() } }
    }
    var allowBareUtilityKeys: Bool = false
    var onHotkeyRecorded: ((HotkeyConfiguration) -> Void)?
    var onRecordingChanged: ((Bool) -> Void)?

    private(set) var isRecording = false
    private var localMonitor: Any?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        bezelStyle = .rounded
        font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .semibold)
        target = self
        action = #selector(toggleRecording)
        updateTitle()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        stopRecording()
    }

    @objc private func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        isRecording = true
        onRecordingChanged?(true)
        updateTitle()

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }

            let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let carbonMods = HotkeyConfiguration.carbonModifiers(from: flags)

            // Unmodified Escape cancels recording cleanly; Modifier + Escape (e.g. ⌥⎋, ⌘⎋, ⌃⎋) IS recorded!
            if event.keyCode == UInt16(kVK_Escape) && carbonMods == 0 {
                self.stopRecording()
                return nil
            }

            let modifierOnlyKeyCodes: Set<UInt16> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]
            if modifierOnlyKeyCodes.contains(event.keyCode) {
                return nil
            }

            let functionKeys: Set<Int> = [
                kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6,
                kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
                kVK_F13, kVK_F14, kVK_F15
            ]
            let utilityBareKeys: Set<Int> = [kVK_Delete, kVK_ForwardDelete]

            let allowedBare = functionKeys.contains(Int(event.keyCode))
                || (self.allowBareUtilityKeys && utilityBareKeys.contains(Int(event.keyCode)))

            guard carbonMods != 0 || allowedBare else {
                NSSound.beep()
                return nil
            }

            let newConfig = HotkeyConfiguration(keyCode: UInt32(event.keyCode), carbonModifiers: carbonMods)
            self.hotkey = newConfig
            self.stopRecording()
            self.onHotkeyRecorded?(newConfig)
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if let monitor = localMonitor {
            NSEvent.removeMonitor(monitor)
            localMonitor = nil
        }
        onRecordingChanged?(false)
        updateTitle()
    }

    private func updateTitle() {
        title = isRecording ? pressKeysPrompt : hotkey.displayString
    }
}

struct HideableAppEntry: Identifiable, Hashable {
    let id: String // bundleIdentifier
    let name: String
    let icon: NSImage?

    static func == (lhs: HideableAppEntry, rhs: HideableAppEntry) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    static func discoverCandidateApps(savedBundleIDs: [String]) -> [HideableAppEntry] {
        var byBundle: [String: HideableAppEntry] = [:]
        let myBundleID = Bundle.main.bundleIdentifier ?? "com.crispshot.app"

        // 1. All currently running regular GUI apps (excluding CrispShot itself)
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let bid = app.bundleIdentifier, bid != myBundleID else { continue }
            let name = app.localizedName ?? bid
            byBundle[bid] = HideableAppEntry(id: bid, name: name, icon: app.icon)
        }

        // 2. Common messaging/notification apps installed on this Mac (even if closed right now)
        let commonBundleIDs = [
            "net.whatsapp.WhatsApp",
            "ru.keepcoder.Telegram",
            "com.apple.MobileSMS",
            "com.apple.mail",
            "com.tinyspeck.slackmacgap",
            "com.hnc.Discord",
            "com.microsoft.teams2",
            "us.zoom.xos",
            "com.apple.iCal",
            "com.apple.reminders"
        ]
        for bid in Set(commonBundleIDs + savedBundleIDs) where byBundle[bid] == nil && bid != myBundleID {
            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
                let name = FileManager.default.displayName(atPath: appURL.path)
                    .replacingOccurrences(of: ".app", with: "")
                let icon = NSWorkspace.shared.icon(forFile: appURL.path)
                byBundle[bid] = HideableAppEntry(id: bid, name: name, icon: icon)
            } else if savedBundleIDs.contains(bid) {
                byBundle[bid] = HideableAppEntry(id: bid, name: bid, icon: nil)
            }
        }

        return byBundle.values.sorted { a, b in
            let aSel = savedBundleIDs.contains(a.id)
            let bSel = savedBundleIDs.contains(b.id)
            if aSel != bSel { return aSel }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }
}

struct PreferencesView: View {
    @ObservedObject var settings = AppSettings.shared
    @State private var launchAtLogin: Bool = (SMAppService.mainApp.status == .enabled)
    @State private var hasPermission: Bool = ScreenCaptureEngine.hasScreenCapturePermission()
    @State private var microphones: [AudioInputDeviceInfo] = AudioDeviceCatalog.availableMicrophones()
    @State private var macMicMode: MacMicrophoneMode = MacMicrophoneMode.current()
    @State private var candidateApps: [HideableAppEntry] = HideableAppEntry.discoverCandidateApps(savedBundleIDs: AppSettings.shared.hiddenVideoAppBundleIDs)

    var onRecordingHotkey: (Bool) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Header Quality Badge
                HStack(spacing: 12) {
                    Image(systemName: "viewfinder")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.blue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.settingsBannerTitle)
                            .font(.headline)
                        Text(L10n.settingsBannerSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 10))

                // Global Shortcuts
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        shortcutRow(
                            title: L10n.settingsCaptureShortcut,
                            binding: $settings.captureHotkey,
                            resetValue: .defaultCapture
                        )
                        shortcutRow(
                            title: L10n.settingsScrollCaptureShortcut,
                            binding: $settings.scrollCaptureHotkey,
                            resetValue: .defaultScrollCapture
                        )
                        Divider()
                        shortcutRow(
                            title: L10n.settingsStartVideoShortcut,
                            binding: $settings.startRecordingHotkey,
                            resetValue: .defaultStartRecording
                        )
                        shortcutRow(
                            title: L10n.settingsStopVideoShortcut,
                            binding: $settings.stopRecordingHotkey,
                            resetValue: .defaultStopRecording
                        )
                        Text(L10n.settingsSameKeyHint)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Divider()
                        shortcutRow(
                            title: L10n.settingsUndoVideoDrawingShortcut,
                            binding: $settings.undoVideoDrawingHotkey,
                            resetValue: .defaultUndoVideoDrawing,
                            allowBareUtilityKeys: true
                        )
                        shortcutRow(
                            title: L10n.settingsClearVideoDrawingsShortcut,
                            binding: $settings.clearVideoDrawingsHotkey,
                            resetValue: .defaultClearVideoDrawings,
                            allowBareUtilityKeys: true
                        )
                        Text(L10n.settingsEscRecorderHint)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(6)
                } label: {
                    Label(L10n.settingsShortcutsSection, systemImage: "command")
                }

                // Screenshots Settings
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("", selection: $settings.dpiMode) {
                            ForEach(DPIMode.allCases, id: \.self) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .pickerStyle(.radioGroup)
                        .labelsHidden()

                        Text(settings.dpiMode.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        Divider()

                        folderRow(
                            title: L10n.settingsSaveFolderScreenshots,
                            path: settings.saveDirectoryURL.path
                        ) {
                            chooseFolder(initial: settings.saveDirectoryURL) { url in
                                settings.saveDirectoryPath = url.path
                            }
                        }
                    }
                    .padding(6)
                } label: {
                    Label(L10n.settingsScreenshotsSection, systemImage: "photo")
                }

                // Screen Recording (Video) Settings
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker(L10n.settingsVideoQuality, selection: $settings.videoQuality) {
                            ForEach(VideoQualityPreset.allCases, id: \.self) { preset in
                                Text(preset.displayName).tag(preset)
                            }
                        }
                        .pickerStyle(.menu)

                        Text(settings.videoQuality.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        Picker(L10n.settingsFrameRate, selection: $settings.videoFrameRate) {
                            ForEach(VideoFrameRate.allCases, id: \.self) { fps in
                                Text(fps.displayName).tag(fps)
                            }
                        }
                        .pickerStyle(.segmented)

                        Toggle(L10n.settingsRecordSystemAudio, isOn: $settings.recordSystemAudio)
                        Toggle(L10n.settingsRecordMicrophone, isOn: $settings.recordMicrophone)

                        if settings.recordMicrophone {
                            HStack {
                                Picker(L10n.settingsMicrophoneInput, selection: $settings.selectedMicrophoneID) {
                                    let autoName = AudioDeviceCatalog.activeMicrophoneDisplayName(for: "")
                                    let autoTitle = autoName.map { "\(L10n.settingsMicrophoneAuto) — \($0)" } ?? L10n.settingsMicrophoneAuto
                                    Text(autoTitle).tag("")
                                    ForEach(microphones) { mic in
                                        Text(mic.isExternal ? "\(mic.name) ★" : mic.name).tag(mic.id)
                                    }
                                }
                                .pickerStyle(.menu)

                                Button(L10n.settingsRefresh) {
                                    microphones = AudioDeviceCatalog.availableMicrophones()
                                }
                                .controlSize(.small)
                            }

                            if settings.recordSystemAudio {
                                Toggle(L10n.settingsAutoDuckSystemAudio, isOn: $settings.autoDuckSystemAudio)
                            }

                            HStack {
                                Text(L10n.settingsMacMicModeLabel)
                                    .font(.subheadline)
                                Spacer()
                                Text(L10n.macMicModeName(macMicMode))
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(macMicMode == .voiceIsolation ? Color.green.opacity(0.18) : Color.secondary.opacity(0.14))
                                    .clipShape(Capsule())
                                Button(L10n.settingsMacMicModeChange) {
                                    AVCaptureDevice.showSystemUserInterface(.microphoneModes)
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                                        macMicMode = MacMicrophoneMode.current()
                                    }
                                }
                                .controlSize(.small)
                            }
                            Text(L10n.settingsMacMicModeHint)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Picker(L10n.settingsMaxVideoDrawings, selection: $settings.videoMaxDrawings) {
                            ForEach(VideoMaxDrawingsOption.allCases, id: \.self) { opt in
                                Text(opt.displayName).tag(opt)
                            }
                        }
                        .pickerStyle(.menu)

                        Toggle(L10n.settingsRecordCursor, isOn: $settings.recordCursor)
                        Toggle(L10n.settingsCopyVideoAfterStop, isOn: $settings.copyVideoToClipboard)

                        Divider()

                        folderRow(
                            title: L10n.settingsSaveFolderVideos,
                            path: settings.videoSaveDirectoryURL.path
                        ) {
                            chooseFolder(initial: settings.videoSaveDirectoryURL) { url in
                                settings.videoSaveDirectoryPath = url.path
                            }
                        }
                    }
                    .padding(6)
                } label: {
                    Label(L10n.settingsVideoSection, systemImage: "record.circle")
                }

                // Video Privacy: Hide Notifications & Specific Apps
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(L10n.settingsHideAllNotifications, isOn: $settings.hideSystemNotificationsInVideo)

                        Divider()

                        HStack {
                            Text(L10n.settingsHiddenAppsTitle)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button(L10n.settingsAddHiddenApp) {
                                addHiddenApplication()
                            }
                            .controlSize(.small)
                            Button(L10n.settingsRefresh) {
                                candidateApps = HideableAppEntry.discoverCandidateApps(savedBundleIDs: settings.hiddenVideoAppBundleIDs)
                            }
                            .controlSize(.small)
                        }

                        ScrollView {
                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(candidateApps) { app in
                                    let isHidden = settings.hiddenVideoAppBundleIDs.contains(app.id)
                                    Toggle(isOn: Binding(
                                        get: { isHidden },
                                        set: { shouldHide in
                                            var list = settings.hiddenVideoAppBundleIDs
                                            if shouldHide {
                                                if !list.contains(app.id) { list.append(app.id) }
                                            } else {
                                                list.removeAll { $0 == app.id }
                                            }
                                            settings.hiddenVideoAppBundleIDs = list
                                        }
                                    )) {
                                        HStack(spacing: 7) {
                                            if let icon = app.icon {
                                                Image(nsImage: icon)
                                                    .resizable()
                                                    .frame(width: 16, height: 16)
                                            }
                                            Text(app.name)
                                                .font(.subheadline)
                                        }
                                    }
                                    .toggleStyle(.checkbox)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 2)
                        }
                        .frame(height: 118)
                        .padding(6)
                        .background(Color.black.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 7))

                        Text(L10n.settingsVideoPrivacyNote)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(6)
                } label: {
                    Label(L10n.settingsVideoPrivacySection, systemImage: "bell.slash")
                }

                // General & Language
                GroupBox {
                    VStack(alignment: .leading, spacing: 9) {
                        Picker(L10n.settingsLanguageLabel, selection: $settings.language) {
                            ForEach(AppLanguage.allCases) { lang in
                                Text(lang.nativeDisplayName).tag(lang)
                            }
                        }
                        .pickerStyle(.menu)

                        Divider()

                        Toggle(L10n.settingsPlaySound, isOn: $settings.playSound)
                        Toggle(L10n.settingsShowMagnifier, isOn: $settings.showMagnifier)
                        Toggle(L10n.settingsShowCursorScreenshot, isOn: $settings.showCursor)
                        Toggle(L10n.settingsLaunchAtLogin, isOn: Binding(
                            get: { launchAtLogin },
                            set: { setLaunchAtLogin($0) }
                        ))
                    }
                    .padding(6)
                } label: {
                    Label(L10n.settingsGeneralSection, systemImage: "gearshape")
                }

                // Privacy Permission
                GroupBox {
                    HStack {
                        Image(systemName: hasPermission ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(hasPermission ? .green : .orange)
                        Text(hasPermission ? L10n.settingsPermissionGranted : L10n.settingsPermissionMissing)
                            .font(.subheadline)
                        Spacer()
                        Button(L10n.settingsRefresh) {
                            hasPermission = ScreenCaptureEngine.hasScreenCapturePermission()
                        }
                        .controlSize(.small)
                        Button(L10n.openSystemSettings) {
                            ScreenCaptureEngine.requestScreenCapturePermission()
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .controlSize(.small)
                    }
                    .padding(6)
                } label: {
                    Label(L10n.settingsPermissionSection, systemImage: "lock.shield")
                }
            }
            .padding(18)
        }
        .frame(width: 540, height: 640)
        // Re-render smoothly on language switch & live-refresh mics on plug/unplug
        .id(settings.language)
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)) { _ in
            microphones = AudioDeviceCatalog.availableMicrophones()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)) { _ in
            microphones = AudioDeviceCatalog.availableMicrophones()
        }
        .onAppear {
            macMicMode = MacMicrophoneMode.current()
            candidateApps = HideableAppEntry.discoverCandidateApps(savedBundleIDs: settings.hiddenVideoAppBundleIDs)
        }
    }

    private func addHiddenApplication() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = L10n.settingsAddHiddenApp

        if panel.runModal() == .OK {
            var list = settings.hiddenVideoAppBundleIDs
            let myID = Bundle.main.bundleIdentifier ?? "com.crispshot.app"
            for url in panel.urls {
                if let bundle = Bundle(url: url),
                   let bid = bundle.bundleIdentifier,
                   bid != myID,
                   !list.contains(bid) {
                    list.append(bid)
                }
            }
            settings.hiddenVideoAppBundleIDs = list
            candidateApps = HideableAppEntry.discoverCandidateApps(savedBundleIDs: list)
        }
    }

    private func shortcutRow(
        title: String,
        binding: Binding<HotkeyConfiguration>,
        resetValue: HotkeyConfiguration,
        allowBareUtilityKeys: Bool = false
    ) -> some View {
        HStack {
            Text(title)
                .font(.subheadline)
            Spacer()
            HotkeyRecorderButton(
                hotkey: binding,
                pressKeysPrompt: L10n.settingsPressKeys,
                allowBareUtilityKeys: allowBareUtilityKeys,
                onRecordingStateChanged: onRecordingHotkey
            )
            .frame(width: 145, height: 26)

            Button(L10n.settingsReset) {
                binding.wrappedValue = resetValue
            }
            .controlSize(.small)
        }
    }

    private func folderRow(title: String, path: String, onChoose: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            HStack {
                Image(systemName: "folder.fill")
                    .foregroundStyle(.secondary)
                Text(path)
                    .font(.system(.caption, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button(L10n.settingsChooseFolder, action: onChoose)
                    .controlSize(.small)
            }
        }
    }

    private func chooseFolder(initial: URL, onSelected: (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = initial
        panel.prompt = L10n.settingsSelectFolderPrompt

        if panel.runModal() == .OK, let url = panel.url {
            onSelected(url)
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        } catch {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
    }
}

@MainActor
public final class PreferencesWindowController {
    private var window: NSWindow?
    private let onRecordingHotkey: (Bool) -> Void

    public init(onRecordingHotkey: @escaping (Bool) -> Void) {
        self.onRecordingHotkey = onRecordingHotkey
        NotificationCenter.default.addObserver(
            forName: AppSettings.languageDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.window?.title = L10n.settingsWindowTitle
            }
        }
    }

    public func show() {
        if let existing = window {
            existing.title = L10n.settingsWindowTitle
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let view = PreferencesView(onRecordingHotkey: onRecordingHotkey)
        let hosting = NSHostingController(rootView: view)

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 640),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = L10n.settingsWindowTitle
        win.contentViewController = hosting
        win.center()
        win.isReleasedWhenClosed = false
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = win
    }
}
