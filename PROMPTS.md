# Ready-to-Use AI / LLM Prompts for CrispShot (Claude, ChatGPT, Gemini, Grok)

CrispShot has a clean, zero-dependency Swift codebase designed to be effortless to install, personalize, extend, and audit with **Claude, ChatGPT, Gemini, or Grok**.

---

## 1. One-Click Autonomous Install & Personalize Prompt (Recommended for All Users)

Paste this directly into **Claude, ChatGPT, Gemini, Grok**, or any macOS terminal agent. It installs CrispShot completely without interrupting you, launches it in your menu bar, and then offers a clean guided customization menu:

```text
Install CrispShot (https://github.com/smileemir/CrispShot) on my Mac right now.

PHASE 1 — FULL AUTONOMOUS INSTALLATION (DO NOT ASK QUESTIONS BEFORE INSTALLING):
1. Verify macOS 14.0+ and Swift Command Line Tools (`swift --version`). If Command Line Tools are missing, tell me to run `xcode-select --install` and stop.
2. Clone `https://github.com/smileemir/CrispShot.git` into `~/CrispShot` (or `git pull` if it already exists).
3. Run `./scripts/setup_local_cert.sh` so a persistent local signing certificate keeps macOS Screen Recording permissions intact across updates.
4. Run `swift run CrispShotVerify` and verify all 7 lossless pixel & audio DSP checks pass.
5. Run `./scripts/build_app.sh`, copy `CrispShot.app` to `/Applications/CrispShot.app`, and launch it with `open /Applications/CrispShot.app`.
6. Remind me briefly to enable Screen Recording permission in System Settings → Privacy & Security → Screen & System Audio Recording → CrispShot (and Microphone permission when prompted on first video recording).

PHASE 2 — PERSONALIZATION INTERVIEW (ONLY AFTER INSTALLATION & LAUNCH SUCCEED):
Ask me: "CrispShot is installed and running in your menu bar! Would you like to personalize your shortcuts and settings right now, or keep the defaults?"
If I say yes, present these key customization points clearly and apply my choices directly via `defaults write com.crispshot.app ...` (checking exact keys and JSON format for hotkeys in `~/CrispShot/Sources/CrispShotCore/Settings/AppSettings.swift`), then quit and reopen `/Applications/CrispShot.app`:
1. **Language:** English (default), Türkçe, Deutsch, Français, Español (`crispshot.language`)
2. **Global Shortcuts:**
   - Capture Screenshot (default `⌘⇧2` — `crispshot.captureHotkey`)
   - Scrolling Full-Page Capture (default `⌘⇧8` — `crispshot.scrollCaptureHotkey`)
   - Start Video Recording (default `⌘⇧6` — `crispshot.startRecordingHotkey`)
   - Stop Video Recording (default `⌘⇧7`, or same key as Start to toggle — `crispshot.stopRecordingHotkey`)
   - Undo Last Video Drawing (default `⌥⌘Z`, supports `⌫` / `⌥⎋` / `F1–F15` — `crispshot.undoVideoDrawingHotkey`)
   - Clear All Video Drawings (default `⌥⌘X` — `crispshot.clearVideoDrawingsHotkey`)
3. **Save Folders:** Screenshots folder (`crispshot.saveDirectoryPath`) & Videos folder (`crispshot.videoSaveDirectoryPath`) — default `~/Desktop`
4. **Screenshot Options:** Retina 144 DPI vs Raw 72 DPI (`crispshot.dpiMode`), Pixel Magnifier Loupe (`crispshot.showMagnifier.v2`, default Off), Cursor in Screenshots (`crispshot.showCursor`, default Off)
5. **Video Quality & FPS:** Ultra Native HEVC `.mp4` / Master Lossless ProRes 4444 `.mov` / Compact H.264 `.mp4` (`crispshot.videoQuality`) + `30 / 60 / 120 FPS` (`crispshot.videoFrameRate`)
6. **Video Audio:** System Audio (`crispshot.recordSystemAudio`, default On), Microphone (`crispshot.recordMicrophone`, default On, auto external-first + live hot-swap), Auto-Ducking screen audio while speaking (`crispshot.autoDuckSystemAudio`, default On)
7. **Live Video Drawing & Cursor:** Temporary max drawings limit (`0`=Unlimited, `1`=auto-replace, `2`, `3`, `5` — `crispshot.videoMaxDrawings`) & Show Cursor in Video (`crispshot.recordCursor`, default On)
8. **Video Privacy:** Hide all macOS notification banners (`crispshot.hideSystemNotificationsInVideo`, default On) & specific app bundle IDs to hide completely from video (`crispshot.hiddenVideoAppBundleIDs`, e.g. WhatsApp, Telegram, Slack, Mail, Discord)
9. **Convenience:** Auto-copy saved video file to clipboard (`crispshot.copyVideoToClipboard`, default On), Sound feedback (`crispshot.playSound`, default On), and Launch at Login
```

---

## 2. Full Codebase Onboarding Prompt (For Developers & Contributors)

```text
You are a senior macOS Swift/AppKit/ScreenCaptureKit engineer helping me work on CrispShot (https://github.com/smileemir/CrispShot), an open-source 100% lossless macOS screenshot & 60/120 FPS screen recorder written in pure Swift with zero third-party dependencies.

Core invariants you MUST preserve in every change:
1. Screenshots must remain 100% bit-exact physical Retina pixels in Display P3 lossless PNG (no downscaling, no JPEG re-encoding, no blurry resampling).
2. CrispShot's own UI (border, control pill, settings, ToastHUD) must ALWAYS stay excluded from screen recordings via SCContentFilter(excludingApplications:exceptingWindows:).
3. Keep the UI minimal, native macOS, and uncluttered — no Electron or third-party dependencies.
4. Always run `swift run CrispShotVerify` and `./scripts/build_app.sh` to verify changes.

First, read `Package.swift` and summarize the architecture across `Capture/`, `Annotations/`, `Overlay/`, `Video/`, `Hotkey/`, `Localization/`, and `Settings/`. Then wait for my feature request.
```

---

## 3. Add a New Annotation Tool (e.g., Numbered Step Badges `1, 2, 3`)

```text
In CrispShot (`Sources/CrispShotCore/Annotations/` and `Sources/CrispShotCore/Overlay/`), add a new annotation tool called "Step Counter" (numbered circles 1, 2, 3... that auto-increment on each click):

Requirements:
- Add `.stepBadge` to `AnnotationTool` (shortcut `N`) and `.stepBadge(center: CGPoint, number: Int, radius: CGFloat)` to `AnnotationItem.Kind`.
- Place it in `AnnotationTool.secondaryTools` (inside the More Tools popout) so the main vertical toolbar stays compact.
- Render crisp Retina vector circles filled with `activeColor` and centered white bold numbers in `AnnotationRenderer.swift`, scaled cleanly with `strokeWidth` (adjustable via mouse wheel / two-finger trackpad scroll).
- Auto-increment the counter per capture session and support full snapshot Undo/Redo (`⌘Z` / `⌘⇧Z`).
- Add natural idiomatic labels for all 5 languages (`en`, `tr`, `de`, `fr`, `es`) in `L10n.swift`.
- Add a verification assertion in `Sources/CrispShotVerify/main.swift` proving untouched pixels outside the badge remain 100% bit-exact, then run `swift run CrispShotVerify`.
```

---

## 4. Add a New Interface Language (e.g., Japanese, Korean, Portuguese, Arabic)

```text
Add <YOUR LANGUAGE> support to CrispShot in `Sources/CrispShotCore/Localization/L10n.swift`.

Requirements:
- Add a new case to `AppLanguage` with its native display name.
- Translate every string in `L10n` using natural, idiomatic native macOS terminology (like Apple's own macOS UI — NOT stiff literal word-for-word translation).
- Keep tooltips short and clean so the 1.15s delayed hover bubbles and menu bar items stay compact.
- Run `swift run CrispShotVerify` to verify Test 5 passes for all languages.
```

---

## 5. Add a New Video Feature (e.g., Animated GIF Export or Keystroke Overlay)

```text
Extend CrispShot's screen recorder (`Sources/CrispShotCore/Video/`) to support <DESCRIBE FEATURE, e.g., optional lossless-palette GIF export / on-screen keystroke badge>.

Constraints:
- Never degrade the default Ultra Native HEVC / ProRes 4444 video quality or 60/120 FPS performance.
- Never break live Pause/Resume timestamp continuity, System Audio + Mic auto-ducking, live USB/Bluetooth mic hot-swap, or macOS Voice Isolation adaptation.
- Keep any new UI toggle unobtrusive and default-OFF if specialized, with localized strings across all languages in `L10n.swift`.
- Run `swift run CrispShotVerify` and `./scripts/build_app.sh` to verify zero warnings and 7/7 passing checks.
```

---

## 6. Deep Quality, Performance & Privacy Audit Prompt

```text
Perform a rigorous macOS engineering audit of CrispShot (`Sources/CrispShotCore/`):
1. Check `ScreenCaptureEngine.swift` and `LosslessImagePipeline.swift` for any potential color-space clamping, fractional-pixel resampling, or Retina DPI edge cases across multi-monitor mixed-DPI setups (1x + 2x).
2. Check `ScreenVideoRecorder.swift` and `RealTimeAudioMixer.swift` for thread safety, memory leaks, A/V sync drift across Pause/Resume cycles, and USB/Bluetooth/3.5mm microphone hot-swap edge cases.
3. Check `SCContentFilter` privacy handling to ensure CrispShot UI, macOS Notification Center banners, and user-selected hidden apps can never leak into recorded video frames.

List concrete findings ordered by severity with exact file paths and minimal, clean fixes.
```

---

## 7. Quick User Troubleshooting Prompt (for End Users in ChatGPT / Claude / Gemini / Grok)

```text
I'm using CrispShot on macOS (https://github.com/smileemir/CrispShot), an open-source Swift screenshot & screen recorder app.
My macOS version is: <e.g., macOS 15.3 / Apple Silicon M3>
What I'm trying to do: <describe what happened>
What I want: <describe expected result>

Help me configure the right CrispShot setting, shortcut, or macOS permission step-by-step.
```
