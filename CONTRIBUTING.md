# Contributing to CrispShot

Thank you for your interest in contributing to **CrispShot**!  
CrispShot is created and maintained by **Emirhan Tekin ([@smileemir](https://github.com/smileemir))** under the **MIT License** — everyone is welcome to open issues, suggest focused improvements, add new languages, or submit pull requests.

## Design Philosophy

CrispShot intentionally stays **fast, native, and uncluttered**:
- **Zero third-party dependencies** — pure Swift + Apple native frameworks (`AppKit`, `SwiftUI`, `ScreenCaptureKit`, `AVFoundation`, `CoreAudio`, `CoreImage`, `CoreGraphics`, `Carbon`).
- **Zero quality compromise** — 100% bit-exact physical Retina pixels, Display P3 ICC preservation, and studio-grade video/audio pipelines.
- **No bloat** — every new feature should earn its place with minimal UI chrome and zero startup or capture latency penalty.

## Project Architecture

```text
Sources/
├── CrispShot/
│   └── main.swift                         # Entry point
├── CrispShotCore/
│   ├── AppDelegate.swift                  # Menu bar app, minimalist icon, hotkey wiring
│   ├── Capture/
│   │   ├── ScreenCaptureEngine.swift      # Instant freeze ScreenCaptureKit 1:1 display capture
│   │   └── LosslessImagePipeline.swift    # Bit-exact crop, Retina DPI PNG/TIFF, clipboard & save
│   ├── Annotations/
│   │   ├── AnnotationModels.swift         # Tool definitions, colors, snapshot Undo/Redo, max-drawings limit
│   │   └── AnnotationRenderer.swift       # Vector tools, macOS Preview redaction, mosaic blur, text
│   ├── Overlay/
│   │   ├── OverlayCoordinator.swift       # Multi-monitor orchestration & video handoff
│   │   ├── OverlayWindow.swift            # Zero-animation fullscreen borderless window
│   │   ├── OverlayCanvasView.swift        # Selection, scroll-wheel sizing, movable text, two-stage Esc
│   │   ├── FloatingToolbars.swift         # Compact HUD toolbars & 1.15s delayed tooltip bubbles
│   │   └── ToastHUD.swift                 # Non-activating translucent HUD feedback
│   ├── Video/
│   │   ├── ScreenVideoRecorder.swift      # SCStream + AVAssetWriter + live mic hot-swap + privacy filter
│   │   ├── RealTimeAudioMixer.swift       # 48kHz stereo mixer, Broadcast AGC, Voice Isolation & ducking
│   │   └── RecordingOverlayController.swift # 1.5px border, bottom-right HUD pill, live video drawings
│   ├── Hotkey/
│   │   └── GlobalHotkeyManager.swift      # Carbon multi-hotkey manager (no Accessibility permission needed)
│   ├── Localization/
│   │   └── L10n.swift                     # Hand-crafted idiomatic translations (en, tr, de, fr, es)
│   └── Settings/
│       ├── AppSettings.swift              # UserDefaults persistence
│       └── PreferencesWindowController.swift # Native SwiftUI settings & live Shortcut Recorder
└── CrispShotVerify/
    └── main.swift                         # 7-point automated pixel, redaction, audio & localization verifier
```

## Development Workflow

1. Fork the repository and clone your fork:
   ```bash
   git clone https://github.com/<your-username>/CrispShot.git
   cd CrispShot
   ```
2. *(Recommended once)* Create a local persistent signing certificate so macOS Screen Recording permissions stay intact across rebuilds:
   ```bash
   ./scripts/setup_local_cert.sh
   ```
3. Make your changes and run the automated verification suite:
   ```bash
   swift run CrispShotVerify
   ```
4. Build and test the `.app` bundle locally:
   ```bash
   ./scripts/build_app.sh
   open CrispShot.app
   ```
5. Open a Pull Request describing **what changed, why it helps users, and how you tested it**.

## Adding a New Language

Adding a language takes ~5 minutes:
1. Add your language case to `AppLanguage` in `Sources/CrispShotCore/Localization/L10n.swift`.
2. Add idiomatic, natural macOS phrasing (avoid stiff literal translations) to every `pick(...)` helper in `L10n.swift`.
3. Run `swift run CrispShotVerify` to verify zero missing strings.

See [`PROMPTS.md`](./PROMPTS.md) for ready-to-paste AI prompts (Claude, ChatGPT, Gemini, Grok) to help you contribute cleanly!
