import AppKit
import Foundation

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let hotkeyManager = GlobalHotkeyManager()
    private let coordinator = OverlayCoordinator()
    private let recordingController = ScreenRecordingSessionController()
    private let scrollCaptureController = ScrollCaptureSessionController()
    private let scrollEditorController = ScrollEditorWindowController()
    private var preferencesController: PreferencesWindowController?
    private var lastSavedFileURL: URL?
    private var lastKnownRecordingState = false

    // Minimalist Apple Screenshot-style template icon (NO camera!)
    private lazy var idleMenuBarIcon: NSImage = Self.makeMinimalScreenshotMenuBarIcon()

    public override init() {
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        setupMainMenuForTextEditing()
        setupStatusBarItem()
        setupCoordinators()
        registerGlobalHotkeys()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleHotkeyChanged),
            name: AppSettings.hotkeyDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSettingsOrLanguageChanged),
            name: AppSettings.didChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSettingsOrLanguageChanged),
            name: AppSettings.languageDidChangeNotification,
            object: nil
        )

        if !ScreenCaptureEngine.hasScreenCapturePermission() {
            ScreenCaptureEngine.requestScreenCapturePermission()
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        hotkeyManager.unregisterAll()
    }

    private func setupCoordinators() {
        coordinator.onSavedFile = { [weak self] url in
            self?.lastSavedFileURL = url
            self?.rebuildMenu()
        }
        coordinator.onStartScrollCapture = { [weak self] display, selection in
            self?.scrollCaptureController.start(display: display, selectionInDisplayPoints: selection)
        }
        coordinator.onStartVideoRecording = { [weak self] display, selection in
            self?.recordingController.startRecording(display: display, selectionInDisplayPoints: selection)
        }

        scrollCaptureController.onCompleted = { [weak self] stitchedImage, scale, _, screen in
            self?.scrollEditorController.present(image: stitchedImage, backingScaleFactor: scale, onScreen: screen)
        }
        scrollEditorController.onSavedFile = { [weak self] url in
            self?.lastSavedFileURL = url
            self?.rebuildMenu()
        }

        recordingController.onVideoSaved = { [weak self] url in
            self?.lastSavedFileURL = url
            self?.rebuildMenu()
        }

        recordingController.onRecordingStateChanged = { [weak self] isRecording, isPaused, elapsedSeconds in
            guard let self else { return }
            let stateFlipped = (self.lastKnownRecordingState != isRecording)
            self.lastKnownRecordingState = isRecording
            self.updateStatusBarAppearance(isRecording: isRecording, isPaused: isPaused, elapsedSeconds: elapsedSeconds)
            if stateFlipped {
                self.registerGlobalHotkeys()
            } else {
                self.rebuildMenu()
            }
        }
    }

    private func setupMainMenuForTextEditing() {
        let mainMenu = NSMenu()
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)
        NSApp.mainMenu = mainMenu
    }

    private func setupStatusBarItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateStatusBarAppearance(isRecording: false, isPaused: false, elapsedSeconds: 0)
        rebuildMenu()
    }

    private func updateStatusBarAppearance(isRecording: Bool, isPaused: Bool, elapsedSeconds: Int) {
        guard let button = statusItem.button else { return }

        if isRecording {
            let m = elapsedSeconds / 60
            let s = elapsedSeconds % 60
            let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            let symbol = isPaused ? "pause.circle.fill" : "record.circle.fill"
            let statusIcon = NSImage(systemSymbolName: symbol, accessibilityDescription: L10n.menuStopRecording)?
                .withSymbolConfiguration(cfg)
            statusIcon?.isTemplate = false
            button.image = statusIcon
            button.contentTintColor = isPaused
                ? NSColor.systemOrange
                : NSColor(srgbRed: 1.0, green: 0.25, blue: 0.22, alpha: 1.0)
            button.imagePosition = .imageLeading
            button.title = String(format: " %02d:%02d", m, s)
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
            button.toolTip = isPaused ? L10n.menuResumeRecording : L10n.menuStopRecording
        } else {
            button.image = idleMenuBarIcon
            button.contentTintColor = nil
            button.imagePosition = .imageOnly
            button.title = ""
            button.toolTip = L10n.menuTooltip(AppSettings.shared.captureHotkey.displayString)
        }
    }

    private func rebuildMenu() {
        let settings = AppSettings.shared
        let menu = NSMenu()
        menu.autoenablesItems = false

        if recordingController.isRecording {
            let pauseItem = NSMenuItem(
                title: recordingController.isPaused ? L10n.menuResumeRecording : L10n.menuPauseRecording,
                action: #selector(triggerTogglePauseRecording),
                keyEquivalent: ""
            )
            pauseItem.target = self
            let pauseCfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            pauseItem.image = NSImage(
                systemSymbolName: recordingController.isPaused ? "play.circle.fill" : "pause.circle.fill",
                accessibilityDescription: nil
            )?.withSymbolConfiguration(pauseCfg)
            menu.addItem(pauseItem)

            let stopItem = NSMenuItem(
                title: L10n.menuStopRecording,
                action: #selector(triggerStopRecording),
                keyEquivalent: settings.stopRecordingHotkey.menuKeyEquivalent
            )
            stopItem.keyEquivalentModifierMask = settings.stopRecordingHotkey.menuModifierMask
            stopItem.target = self
            let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            stopItem.image = NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg)
            menu.addItem(stopItem)
            menu.addItem(.separator())
        }

        let captureItem = NSMenuItem(
            title: L10n.menuCaptureArea,
            action: #selector(triggerInteractiveCapture),
            keyEquivalent: settings.captureHotkey.menuKeyEquivalent
        )
        captureItem.keyEquivalentModifierMask = settings.captureHotkey.menuModifierMask
        captureItem.target = self
        captureItem.image = NSImage(systemSymbolName: "selection.pin.in.out", accessibilityDescription: nil)
        menu.addItem(captureItem)

        let fullScreenItem = NSMenuItem(
            title: L10n.menuCopyFullScreen,
            action: #selector(triggerFullScreenCopy),
            keyEquivalent: ""
        )
        fullScreenItem.target = self
        fullScreenItem.image = NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)
        menu.addItem(fullScreenItem)

        let scrollItem = NSMenuItem(
            title: L10n.menuScrollCapture,
            action: #selector(triggerScrollCaptureSelection),
            keyEquivalent: settings.scrollCaptureHotkey.menuKeyEquivalent
        )
        scrollItem.keyEquivalentModifierMask = settings.scrollCaptureHotkey.menuModifierMask
        scrollItem.target = self
        scrollItem.isEnabled = !scrollCaptureController.isCapturing && !recordingController.isRecording
        scrollItem.image = NSImage(systemSymbolName: "arrow.up.and.down.text.horizontal", accessibilityDescription: nil)
        menu.addItem(scrollItem)

        let recordItem = NSMenuItem(
            title: L10n.menuRecordArea,
            action: #selector(triggerStartRecordingSelection),
            keyEquivalent: settings.startRecordingHotkey.menuKeyEquivalent
        )
        recordItem.keyEquivalentModifierMask = settings.startRecordingHotkey.menuModifierMask
        recordItem.target = self
        recordItem.isEnabled = !recordingController.isRecording
        recordItem.image = NSImage(systemSymbolName: "record.circle", accessibilityDescription: nil)
        menu.addItem(recordItem)

        menu.addItem(.separator())

        let revealTitle = lastSavedFileURL.map { L10n.menuRevealLastNamed($0.lastPathComponent) } ?? L10n.menuRevealLast
        let revealItem = NSMenuItem(
            title: revealTitle,
            action: #selector(revealLastSavedFile),
            keyEquivalent: ""
        )
        revealItem.target = self
        revealItem.isEnabled = (lastSavedFileURL != nil)
        menu.addItem(revealItem)

        let openScreenshotsItem = NSMenuItem(
            title: L10n.menuOpenScreenshotsFolder,
            action: #selector(openScreenshotsDirectory),
            keyEquivalent: ""
        )
        openScreenshotsItem.target = self
        menu.addItem(openScreenshotsItem)

        if settings.videoSaveDirectoryURL != settings.saveDirectoryURL {
            let openVideosItem = NSMenuItem(
                title: L10n.menuOpenVideosFolder,
                action: #selector(openVideosDirectory),
                keyEquivalent: ""
            )
            openVideosItem.target = self
            menu.addItem(openVideosItem)
        }

        menu.addItem(.separator())

        // DPI Mode quick submenu
        let dpiParent = NSMenuItem(title: L10n.menuDPIMode, action: nil, keyEquivalent: "")
        let dpiSubmenu = NSMenu()

        let retinaItem = NSMenuItem(
            title: DPIMode.retinaNative.displayName,
            action: #selector(selectRetinaDPI),
            keyEquivalent: ""
        )
        retinaItem.target = self
        retinaItem.state = (settings.dpiMode == .retinaNative) ? .on : .off
        dpiSubmenu.addItem(retinaItem)

        let rawItem = NSMenuItem(
            title: DPIMode.raw72DPI.displayName,
            action: #selector(selectRawDPI),
            keyEquivalent: ""
        )
        rawItem.target = self
        rawItem.state = (settings.dpiMode == .raw72DPI) ? .on : .off
        dpiSubmenu.addItem(rawItem)

        dpiParent.submenu = dpiSubmenu
        menu.addItem(dpiParent)

        let prefsItem = NSMenuItem(
            title: L10n.menuPreferences,
            action: #selector(openPreferences),
            keyEquivalent: ","
        )
        prefsItem.target = self
        menu.addItem(prefsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: L10n.menuQuit,
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    private func registerGlobalHotkeys() {
        let settings = AppSettings.shared
        let sameToggleKey = (settings.startRecordingHotkey == settings.stopRecordingHotkey)

        var bindings: [(id: UInt32, hotkey: HotkeyConfiguration, handler: () -> Void)] = [
            (GlobalHotkeyAction.captureScreenshot.rawValue, settings.captureHotkey, { [weak self] in
                Task { @MainActor in
                    self?.coordinator.startInteractiveCapture(mode: .screenshot)
                }
            }),
            (GlobalHotkeyAction.scrollCapture.rawValue, settings.scrollCaptureHotkey, { [weak self] in
                Task { @MainActor in
                    guard let self, !self.scrollCaptureController.isCapturing, !self.recordingController.isRecording else { return }
                    self.coordinator.startInteractiveCapture(mode: .scrollSelection)
                }
            })
        ]

        if sameToggleKey {
            bindings.append((GlobalHotkeyAction.startRecording.rawValue, settings.startRecordingHotkey, { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    if self.recordingController.isRecording {
                        self.recordingController.stopRecording()
                    } else {
                        self.coordinator.startInteractiveCapture(mode: .videoSelection)
                    }
                }
            }))
        } else {
            bindings.append((GlobalHotkeyAction.startRecording.rawValue, settings.startRecordingHotkey, { [weak self] in
                Task { @MainActor in
                    guard let self, !self.recordingController.isRecording else { return }
                    self.coordinator.startInteractiveCapture(mode: .videoSelection)
                }
            }))
            bindings.append((GlobalHotkeyAction.stopRecording.rawValue, settings.stopRecordingHotkey, { [weak self] in
                Task { @MainActor in
                    self?.recordingController.stopRecording()
                }
            }))
        }

        // Register Undo / Clear Video Drawing hotkeys ONLY while recording so they never conflict with other apps
        if recordingController.isRecording {
            bindings.append((GlobalHotkeyAction.undoVideoDrawing.rawValue, settings.undoVideoDrawingHotkey, { [weak self] in
                Task { @MainActor in
                    self?.recordingController.undoLastVideoDrawing()
                }
            }))
            bindings.append((GlobalHotkeyAction.clearVideoDrawings.rawValue, settings.clearVideoDrawingsHotkey, { [weak self] in
                Task { @MainActor in
                    self?.recordingController.clearAllVideoDrawings()
                }
            }))
        }

        hotkeyManager.registerAll(bindings)
        if !recordingController.isRecording {
            updateStatusBarAppearance(isRecording: false, isPaused: false, elapsedSeconds: 0)
        }
        rebuildMenu()
    }

    /// Clean, minimalist Apple Screenshot-style menu bar template icon:
    /// crisp selection frame with subtle dashed edges and a precision `+` crosshair at bottom-right (no camera).
    private static func makeMinimalScreenshotMenuBarIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setStrokeColor(NSColor.black.cgColor)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            // Crisp outer dashed selection marquee (top-left to right/bottom, opening neatly for crosshair at bottom-right)
            ctx.setLineWidth(1.5)

            // Solid corner brackets (top-left, top-right, bottom-left)
            ctx.beginPath()
            // Top-left corner
            ctx.move(to: CGPoint(x: 2.5, y: 12.2))
            ctx.addLine(to: CGPoint(x: 2.5, y: 15.0))
            ctx.addLine(to: CGPoint(x: 5.5, y: 15.0))
            // Top dash
            ctx.move(to: CGPoint(x: 8.2, y: 15.0))
            ctx.addLine(to: CGPoint(x: 10.6, y: 15.0))
            // Top-right corner
            ctx.move(to: CGPoint(x: 13.0, y: 15.0))
            ctx.addLine(to: CGPoint(x: 15.2, y: 15.0))
            ctx.addLine(to: CGPoint(x: 15.2, y: 12.2))
            // Left dash
            ctx.move(to: CGPoint(x: 2.5, y: 7.4))
            ctx.addLine(to: CGPoint(x: 2.5, y: 9.6))
            // Bottom-left corner
            ctx.move(to: CGPoint(x: 2.5, y: 4.8))
            ctx.addLine(to: CGPoint(x: 2.5, y: 3.0))
            ctx.addLine(to: CGPoint(x: 5.5, y: 3.0))
            // Bottom dash
            ctx.move(to: CGPoint(x: 8.0, y: 3.0))
            ctx.addLine(to: CGPoint(x: 9.8, y: 3.0))
            ctx.strokePath()

            // Crisp precision `+` crosshair at bottom-right (classic macOS Screenshot feel)
            ctx.setLineWidth(1.5)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: 13.6, y: 2.2))
            ctx.addLine(to: CGPoint(x: 13.6, y: 8.0))
            ctx.move(to: CGPoint(x: 10.7, y: 5.1))
            ctx.addLine(to: CGPoint(x: 16.5, y: 5.1))
            ctx.strokePath()

            return true
        }
        image.isTemplate = true
        return image
    }

    @objc private func handleHotkeyChanged() {
        registerGlobalHotkeys()
    }

    @objc private func handleSettingsOrLanguageChanged() {
        if !recordingController.isRecording {
            updateStatusBarAppearance(isRecording: false, isPaused: false, elapsedSeconds: 0)
        }
        rebuildMenu()
    }

    @objc private func triggerInteractiveCapture() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            self?.coordinator.startInteractiveCapture(mode: .screenshot)
        }
    }

    @objc private func triggerFullScreenCopy() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            self?.coordinator.captureFullScreenToClipboard()
        }
    }

    @objc private func triggerScrollCaptureSelection() {
        guard !scrollCaptureController.isCapturing, !recordingController.isRecording else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            self?.coordinator.startInteractiveCapture(mode: .scrollSelection)
        }
    }

    @objc private func triggerStartRecordingSelection() {
        guard !recordingController.isRecording else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            self?.coordinator.startInteractiveCapture(mode: .videoSelection)
        }
    }

    @objc private func triggerTogglePauseRecording() {
        recordingController.togglePauseResume()
    }

    @objc private func triggerStopRecording() {
        recordingController.stopRecording()
    }

    @objc private func revealLastSavedFile() {
        guard let url = lastSavedFileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func openScreenshotsDirectory() {
        NSWorkspace.shared.open(AppSettings.shared.saveDirectoryURL)
    }

    @objc private func openVideosDirectory() {
        NSWorkspace.shared.open(AppSettings.shared.videoSaveDirectoryURL)
    }

    @objc private func selectRetinaDPI() {
        AppSettings.shared.dpiMode = .retinaNative
    }

    @objc private func selectRawDPI() {
        AppSettings.shared.dpiMode = .raw72DPI
    }

    @objc private func openPreferences() {
        if preferencesController == nil {
            preferencesController = PreferencesWindowController { [weak self] isRecordingHotkey in
                guard let self else { return }
                if isRecordingHotkey {
                    self.hotkeyManager.unregisterAll()
                } else {
                    self.registerGlobalHotkeys()
                }
            }
        }
        preferencesController?.show()
    }

    @objc private func quitApp() {
        if recordingController.isRecording {
            recordingController.stopRecording()
        }
        NSApp.terminate(nil)
    }
}

public enum CrispShotAppMain {
    @MainActor
    public static func run() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
