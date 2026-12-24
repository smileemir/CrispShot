<div align="center">

# CrispShot

### 100% Lossless Native macOS Screenshot & Studio Screen Recorder

**Pure Swift · Zero Quality Loss · Display P3 Retina · 60/120 FPS Video · Auto-Ducking Pro Audio · Privacy Shield**

[![macOS 14+](https://img.shields.io/badge/macOS-14.0%2B%20(Sonoma%20%2F%20Sequoia%20%2F%20Tahoe)-000000?style=flat-square&logo=apple&logoColor=white)](https://github.com/smileemir/CrispShot)
[![Swift](https://img.shields.io/badge/Swift-5.10%20%2F%206-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-22C55E?style=flat-square)](./LICENSE)
[![Zero Dependencies](https://img.shields.io/badge/Dependencies-Zero-0A84FF?style=flat-square)](#architecture)
[![PRs Welcome](https://img.shields.io/badge/PRs-Welcome-8B5CF6?style=flat-square)](./CONTRIBUTING.md)
[![Buy Me A Coffee](https://img.shields.io/badge/Buy%20Me%20A%20Coffee-FFDD00?style=flat-square&logo=buy-me-a-coffee&logoColor=black)](https://buymeacoffee.com/smileemir)

*A free, open-source, ultra-lightweight (~790 KB) native alternative to **Lightshot** and **CleanShot X** — built for people who refuse blurry screenshots, compressed screen recordings, or bloated Electron apps.*

[Features](#-why-crispshot) · [Install & Build](#-quick-install-build-from-source) · [How to Use](#-complete-feature--usage-guide) · [Keyboard Shortcuts](#%EF%B8%8F-keyboard-shortcuts) · [AI Auto-Install](#-one-prompt-ai-install--setup-claude-chatgpt-gemini-grok) · [Contributing](./CONTRIBUTING.md)

</div>

---

## Why CrispShot?

Most cross-platform screenshot tools (like Lightshot on macOS) silently destroy sharpness by capturing logical 1x points instead of physical Retina pixels, clamping wide-gamut Display P3 colors to sRGB, cropping on fractional pixel coordinates, or re-encoding clipboard images with lossy compression.

**CrispShot guarantees 100% mathematically verified, bit-exact pixel fidelity** — and pairs it with a studio-grade **60/120 FPS screen & gaming video recorder** with real-time System Audio + Microphone mixing, automatic background ducking, live mic hot-swapping, and notification privacy filtering.

| Capability | **CrispShot (Free & OSS)** | Lightshot (macOS) | macOS Built-in (`⌘⇧4`) | CleanShot X (Paid) |
| :--- | :---: | :---: | :---: | :---: |
| **100% Bit-Exact Physical Retina Pixels (2x/3x)** | Yes (Verified) | No (Blurry 1x) | Yes | Yes |
| **Native Display P3 ICC Profile Preserved** | Yes | No | Yes | Yes |
| **Instant Freeze-Frame Lightshot-Style Editing** | Yes | Yes | No (delayed preview) | Yes |
| **Scroll Wheel / 2-Finger Live Brush Resize (Mid-Draw!)** | Yes | No | No | No |
| **macOS Preview-Style Black Diagonal-Hatch Redaction** | Yes | No | Preview only | Blur only |
| **Movable & Re-Editable Text Boxes** | Yes | Limited | Limited | Yes |
| **60 / 120 FPS Native Retina Screen & Gaming Video** | Yes (HEVC & ProRes 4444) | No | 60 FPS basic | Yes |
| **Lossless Full-Page Scrolling Capture (Any Browser/App)** | Yes (Auto + Manual + Sticky Header) | No | No | Yes |
| **System Audio + Auto-Ducking External/BT Mic Mixer** | Yes + Live Hot-Swap | No | No | Basic |
| **Hide macOS Notifications & Selected Apps in Video** | Yes (Live Filter) | No | No | Partial |
| **Live Video Drawing + Temporary Auto-Replace Mode** | Yes (`∞ / 1 / 2 / 3 / 5`) | No | No | No |
| **Native Swift Binary Size** | **~790 KB** | ~45 MB | Built-in | ~60 MB |
| **Price & License** | **100% Free (MIT)** | Free (Closed) | Built-in | Paid |

---

## Complete Feature & Usage Guide

### 1. 100% Lossless Screenshots (`⌘⇧2`)
Press **`⌘⇧2`** (fully customizable in Settings) or click the minimalist screenshot icon in your macOS menu bar:

- **Instant Screen Freeze:** Captures every connected monitor simultaneously at its exact physical backing resolution (`backingScaleFactor`) via Apple's `ScreenCaptureKit` with zero window fade animation.
- **Bit-Exact Pixel Alignment:** Selections snap to integer physical pixel boundaries. When no annotations are drawn, CrispShot encodes the untouched `CGImage.cropping(to:)` framebuffer directly to **lossless PNG** with the display's exact **Display P3 ICC color profile** — literally **0 mismatched bytes**.
- **Retina DPI Control:** Choose between **Full Pixels + Retina 144 DPI** (default — 100% physical pixels that paste at exact 1:1 visual size in Slack, Figma, Discord, Notion, Mail, Preview) or **Raw Pixels + 72 DPI**. Both modes keep 100% of every physical pixel.
- **Lossless Clipboard + Direct Save:**
  - Press **`⌘C`** or **`Enter`** (or click the blue Copy icon) to copy lossless PNG (+ uncompressed TIFF fallback) including all drawings.
  - Press **`⌘S`** to save lossless PNG directly to your chosen folder (default: `~/Desktop`).
  - Press **`⌘⇧S`** to open **Save As…**.
  - Press **`Space`** or **`⌘A`** to instantly select the entire screen.
  - Use **Arrow keys** to nudge selection by `1 pt` (`Shift + Arrow` = `10 pt`).
- **Optional Pixel Magnifier Loupe:** Off by default for a clean look; toggle on anytime in **Settings**.

### 2. Fast, Uncluttered Vector Annotations
Once you drag a selection area, two compact dark-glass HUD bars appear (icon-only action buttons with clean **1.15-second delayed hover labels**):

- **Primary Vertical Toolbar:**
  - **Arrow (`A`)** · **Rectangle (`R`)** · **Pen (`P`)** · **Text (`T`)** · **macOS Preview Redact (`B`)**
  - **More Tools (`⋯`)** popout: **Select/Move (`V`)** · **Line (`L`)** · **Circle/Ellipse (`O`)** · **Highlighter (`H`)** · **Mosaic Blur (`M`)** · **Redo (`⌘⇧Z`)** · **Clear All**
  - **Color Palette** (7 high-contrast colors) · **Stroke Size** · **Undo (`⌘Z`)**
- **Live Mouse Wheel & Two-Finger Trackpad Sizing:** Scroll up/down with your mouse wheel or two fingers on the MacBook trackpad — **even while actively holding down the mouse button drawing an arrow, box, pen stroke, or text** — to resize thickness in real time!
- **macOS Preview-Style Redaction (`B`):** Draws a 100% opaque jet-black box with fine 45° diagonal hatch lines (just like macOS Preview PDF redaction), permanently obliterating underlying pixels in the exported PNG.
- **Movable & Re-Editable Text Boxes (`T`):** After typing text, hover it to drag & reposition anywhere, **double-click** to edit wording/color/size again, scroll to resize font live, or press `Delete` to remove (full Undo/Redo).
- **Two-Stage `Esc` Ergonomics:**
  - When a drawing tool is selected → `Esc` deselects the tool back to neutral hover/move mode (keeps your screenshot open!).
  - When no tool is selected (or pressing `Esc` a second time) → closes without saving.
- **Precision Modifiers:** Hold **`Shift`** while drawing to snap Lines/Arrows to 45° angles or lock Rectangles/Ellipses to perfect squares/circles. Hold **`Space`** while using any drawing tool to temporarily drag the selection box.

### 3. Lossless Full-Page Scrolling Capture (`⌘⇧8` or Scroll Icon)
Capture entire long webpages in **Safari, Chrome, Opera, Arc, Brave, Firefox** — or long chats/docs in **Slack, Notion, PDFs, and code editors** — at **100% native Retina Display P3 quality**:

- **Instant Auto-Start (Zero Extra Clicks):** Press **`⌘⇧8`** (or tap the **Scroll Capture** icon after selecting an area with `⌘⇧2`), drag the area, and release — CrispShot **immediately starts auto-scrolling** top-to-bottom in one fast, fluid pass until the true bottom of the page (or until you press **`Enter` / Done**).
- **Cursor-Free & Never Traps Your Mouse:** `SCStream` excludes the cursor completely so the pointer never appears in captures, and auto-scroll targets the underlying browser directly without locking or trapping your mouse inside the selection box (you can freely move your mouse to click **Done** or **Cancel** anytime).
- **Floating Fixed-Widget Pixel Healing + Sticky Bar Protection:** Automatically detects full-width sticky headers/footers **and** floating `position: fixed` side/corner widgets (Live Chat tabs, mobile floating Buy/CTA pills) — healing occluded pixels with 100% genuine pixels from the next frame so floating buttons never stamp repeatedly down the page.
- **Scrollable Full-Page Annotation Editor:** When finished, opens directly in a sleek scrollable 1:1 Retina editor window (`100% / Fit` zoom) where you can annotate anywhere along the full page (Arrow, Rect, Pen, Movable Text, macOS Preview Redact, Blur, `⌘ + Scroll` brush sizing) and copy (`⌘C`) or save (`⌘S` / `⌘⇧S`) as a 100% lossless PNG!

### 4. Studio-Quality Screen & Gaming Video Recorder (`⌘⇧6` / `⌘⇧7`)
Trigger **`⌘⇧6`** (or click the red **Record** icon right on any screenshot selection!) to record an exact region or full screen:

- **Zero-Compromise Video Quality:**
  - **Ultra Native (`HEVC Max Quality · .mp4`, Default):** Full native Retina pixels, **Display P3** color, up to 145 Mbps hardware VideoToolbox HEVC — razor-sharp UI text and universal playback.
  - **Master Lossless (`Apple ProRes 4444 · .mov`):** True 4:4:4 full chroma with zero color subsampling — visually indistinguishable from your live Retina display.
  - **Compact (`H.264 High · .mp4`):** Optional smaller files when explicitly selected in Settings.
- **30 / 60 / 120 FPS (ProMotion & Gaming Ready):** Uses Apple Silicon's dedicated Media Engine (`ScreenCaptureKit` + VideoToolbox) with `queueDepth = 8`, capturing native Metal & fullscreen macOS games smoothly with minimal FPS impact.
- **Translucent 1.5px Recording Frame:** Clearly marks the exact captured area just outside the pixels — 100% click-through and **completely invisible in the video**.
- **Unobtrusive Bottom-Right Control Pill:** Launches at Dock height in the bottom-right corner with a 3.5-second attention pulse, then auto-folds into a subtle semi-transparent timer pill (drag it anywhere if desired). Hover to reveal:
  - **Pause / Resume (`⏸` / `▶`)** — seamless timestamp stitching with zero frozen pause frames and synchronized audio buffer flushing!
  - **Stop (`■`)** — also triggerable via your configurable Stop shortcut (`⌘⇧7`, or set Start & Stop to the same key for single-key toggle!) or from the Menu Bar.
  - **Live System Audio, Microphone & Cursor Toggles** — mute/unmute audio or **show/hide the mouse cursor live mid-recording** (`SCStream.updateConfiguration`) without stopping!
  - **Live Video Drawing Mode (`✎`)** — click to draw arrows, boxes, pen strokes, highlights, or redactions directly onto the live video (with scroll-wheel thickness!). Press **`Esc`** to immediately return to 100% unobstructed desktop clicking.
  - **Temporary / Ephemeral Drawing Limit (`∞ / 1 / 2 / 3 / 5`)** — set to `1` so each new drawing automatically replaces the previous one during live tutorials!
  - **Recording-Only Undo (`⌥⌘Z`) & Clear All (`⌥⌘X`) Hotkeys** — active *only* during recording so they never conflict with your other apps (configurable to `⌫`, `⌥⎋`, `F1–F15`, or any modifier combo).
- **Auto-Copy Saved Video to Clipboard:** Enabled by default — the moment recording stops, the saved `.mp4`/`.mov` file is placed on your clipboard so you can press **`⌘V`** immediately in Slack, WhatsApp, Discord, or Telegram!

### 5. Pro Audio Engine (System Audio + Mic + Auto-Ducking + Hot-Swap + Voice Isolation)
- **Single Universal Stereo Track:** Mixes **System Audio** (playing YouTube videos, music, games) and **Microphone Voice** into one clean 48 kHz Stereo 256 kbps AAC track so both audio sources play together everywhere (QuickTime, Chrome, Safari, Slack, Discord, WhatsApp, iPhone).
- **Automatic External Mic Priority & Live Mid-Recording Hot-Swap:**
  - Automatically prioritizes connected **USB / pro external mics** and **3.5mm / Bluetooth headsets** over the built-in Mac mic.
  - **Unplug a USB mic mid-recording?** CrispShot instantly hot-swaps to your MacBook mic without stopping the video. **Plug in headphones mid-recording?** It seamlessly switches to the headset mic and notifies you with an invisible-to-video toast!
- **Broadcast Vocal Leveler & Voice-Priority Auto-Ducking:**
  - Lifts raw quiet USB/Mac mic speech cleanly to broadcast loudness (~-14 dBFS) with a noise-gated AGC (never boosts room hiss) and soft limiter.
  - Smoothly ducks playing screen/video audio down to ~18% (-15 dB) while you speak and gently brings it back up when you pause.
- **Native macOS Voice Isolation Sync:** Automatically detects your macOS Control Center Mic Mode (**Voice Isolation**, **Wide Spectrum**, or **Standard**) live — avoiding double-processing when Apple's Neural Engine Voice Isolation is active!

### 6. Video Privacy Shield (Zero Accidental Leaks)
- **CrispShot UI Always Excluded:** WindowServer excludes CrispShot's entire process (`excludingApplications`) except the transparent live drawing canvas, guaranteeing borders, control pills, settings, and live `"Microphone Switched"` toasts **never appear in recorded videos**.
- **Hide All macOS Notification Banners (Default ON):** Excludes `Notification Center` (`com.apple.notificationcenterui`) from the recorded video while you can still see notifications on your screen.
- **Hide Specific Apps from Video:** In **Settings → Video Privacy**, check any apps (WhatsApp, Telegram, Messages, Mail, Slack, Discord, or add any app from `/Applications`) to hide all of their windows, incoming call popups, and custom alerts from video — updated live even if an app launches mid-recording!

### 7. Five Idiomatic Languages
Switch instantaneously in **Settings → General & Language**:
- **English** *(Default)* · **Türkçe** · **Deutsch** · **Français** · **Español**

---

## Keyboard Shortcuts

### Global Shortcuts *(All customizable in Settings)*
| Action | Default Shortcut | Notes |
| :--- | :---: | :--- |
| **Capture Area (Screenshot)** | `⌘⇧2` | Instant freeze-frame across all monitors |
| **Scrolling Full-Page Capture** | `⌘⇧8` | Captures full webpage/app (Auto-Scroll + Manual) into scrollable editor |
| **Start Video Recording** | `⌘⇧6` | Opens video region selector (toggle if matched with Stop) |
| **Stop Video Recording** | `⌘⇧7` | Stops, saves, and auto-copies video to clipboard |
| **Undo Last Video Drawing** | `⌥⌘Z` | Active *only* during video recording (`⌫` / `⌥⎋` / `F1–F15` supported) |
| **Clear All Video Drawings** | `⌥⌘X` | Active *only* during video recording |

### Inside Screenshot & Video Overlay
| Action | Shortcut |
| :--- | :--- |
| **Copy Lossless PNG to Clipboard** | `⌘C` or `Enter` |
| **Quick Save Lossless PNG** | `⌘S` |
| **Save As…** | `⌘⇧S` |
| **Select Entire Screen** | `Space` or `⌘A` |
| **Adjust Brush / Text Size Live** | **Mouse Wheel** / **2-Finger Trackpad Scroll** / `[` `]` |
| **Switch Tools** | `A` Arrow · `R` Rect · `P` Pen · `T` Text · `B` Redact · `L` Line · `O` Circle · `H` Highlighter · `M` Blur · `V` Select |
| **Constrain 45° / Perfect Square & Circle** | Hold `Shift` while dragging |
| **Move Selection Box Temporarily** | Hold `Space` + drag |
| **Nudge Selection** | `↑ ↓ ← →` (`1 pt`) · `Shift + Arrow` (`10 pt`) |
| **Undo / Redo** | `⌘Z` / `⌘⇧Z` |
| **Release Tool → Cancel (Two-Stage)** | `Esc` (1st releases active tool, 2nd closes overlay) |

---

## Quick Install (Build from Source)

### Requirements
- **macOS 14.0+** (Sonoma, Sequoia, Tahoe — optimized for Apple Silicon, compatible with Intel)
- **Apple Command Line Tools** (`xcode-select --install` — no full Xcode IDE required!)

### Build & Run in 15 Seconds
```bash
git clone https://github.com/smileemir/CrispShot.git
cd CrispShot

# (Recommended once) Create a local persistent code-signing certificate
# so macOS remembers your Screen Recording permission across future rebuilds:
./scripts/setup_local_cert.sh

# Run the 9-point automated lossless pixel, scroll-stitch & audio DSP verification suite:
swift run CrispShotVerify

# Compile optimized release build & assemble CrispShot.app:
./scripts/build_app.sh

# Launch CrispShot (or drag CrispShot.app into /Applications):
open CrispShot.app
```

### Required macOS Permissions
1. **Screen & System Audio Recording** *(required for screenshots, video, and system audio)*:  
   `System Settings → Privacy & Security → Screen & System Audio Recording → Enable CrispShot`
2. **Microphone** *(optional — only requested if Microphone recording is enabled)*:  
   Prompted automatically on first video recording with mic enabled.

*(Note: CrispShot uses Carbon `RegisterEventHotKey` for global shortcuts, so it does **NOT** require intrusive macOS Accessibility permissions!)*

---

## Automated Verification Suite

CrispShot includes a built-in verification target (`swift run CrispShotVerify`) that mathematically tests:
1. **Bit-Exact 2x Retina Lossless PNG** — crops synthetic Display P3 1px patterns, encodes PNG, decodes back, and asserts **0/96,000 mismatched channel bytes** + Display P3 ICC + **144 DPI** metadata.
2. **Raw 72 DPI Mode** — verifies full 2x physical pixel dimensions at 72 DPI.
3. **macOS Preview-Style Redaction & Annotations** — proves zero pixel bleed-through inside black diagonal-hatch redaction boxes while keeping all untouched background pixels 100% bit-exact.
4. **Clipboard Roundtrip** — verifies exact lossless PNG bytes + uncompressed TIFF fallback on `NSPasteboard`.
5. **5-Language Localization & Movable Text Undo/Redo**.
6. **Real-Time Audio Mixer** — verifies Broadcast Vocal AGC, macOS Voice Isolation adaptation, sidechain auto-ducking, live mute, cross-epoch sync, and external mic auto-priority.
7. **Ephemeral Max Drawings (`1 / 2 / ∞`) & Pause/Resume Audio Resync**.
8. **Lossless Scrolling Stitcher** — stitches a synthetic 3-screen Display P3 webpage with a fixed sticky header, fixed sticky footer, and moving scrollbar thumb, verifying exact height and **0 mismatched pixel bytes**.
9. **Floating Fixed-Widget Pixel Healing** — stitches a dark-theme product page with a subtle dark right-edge Live Chat tab and a late-appearing mobile floating Buy CTA pill across periodic cards, verifying **0/458,240 repeated widget artifact pixels**.

---

## One-Prompt AI Install & Setup (Claude, ChatGPT, Gemini, Grok)

Don't want to type terminal commands manually? Just copy and paste this prompt into **Claude, ChatGPT, Gemini, Grok**, or any macOS coding agent — it will install CrispShot end-to-end without interrupting you, launch it in your menu bar, and then offer to personalize your shortcuts and settings:

```text
Install CrispShot (https://github.com/smileemir/CrispShot) on my Mac right now.

PHASE 1 — FULL AUTONOMOUS INSTALLATION (DO NOT ASK QUESTIONS BEFORE INSTALLING):
1. Verify macOS 14.0+ and Swift Command Line Tools (`swift --version`). If Command Line Tools are missing, tell me to run `xcode-select --install` and stop.
2. Clone `https://github.com/smileemir/CrispShot.git` into `~/CrispShot` (or pull latest if it already exists).
3. Run `./scripts/setup_local_cert.sh` so a persistent local signing certificate keeps macOS Screen Recording permissions intact across updates.
4. Run `swift run CrispShotVerify` and confirm all 9 lossless, scroll-stitch & audio checks pass.
5. Run `./scripts/build_app.sh`, copy `CrispShot.app` into `/Applications/CrispShot.app`, and launch it with `open /Applications/CrispShot.app`.
6. Remind me in 1 line to enable Screen Recording permission under System Settings → Privacy & Security → Screen & System Audio Recording → CrispShot (and Microphone permission when prompted on first video recording).

PHASE 2 — OFFER PERSONALIZATION (ONLY AFTER INSTALLATION & LAUNCH SUCCEED):
Ask me: "CrispShot is installed and running in your menu bar! Would you like to personalize your shortcuts and settings, or keep the defaults?"
If I want to customize, walk me concisely through these key options and apply my choices directly via `defaults write com.crispshot.app ...` (inspecting exact keys in `~/CrispShot/Sources/CrispShotCore/Settings/AppSettings.swift`) and restart CrispShot so they take effect immediately:
- **Interface Language:** English (default), Türkçe, Deutsch, Français, Español
- **Global Shortcuts:** Screenshot (`⌘⇧2`), Scrolling Full-Page (`⌘⇧8`), Start Video (`⌘⇧6`), Stop Video (`⌘⇧7`, or same key as Start to toggle), Undo Last Video Drawing (`⌥⌘Z` / `⌫` / `⌥⎋`), Clear All Video Drawings (`⌥⌘X`)
- **Save Folders:** Screenshots folder & Videos folder (default: `~/Desktop`, can be separate)
- **Screenshot Quality & Behavior:** Retina 144 DPI (default) vs Raw 72 DPI, Pixel Magnifier Loupe (default Off), Cursor in Screenshots (default Off)
- **Video Quality & FPS:** Ultra Native HEVC `.mp4` (default), Master Lossless ProRes 4444 `.mov`, or Compact H.264 `.mp4`; Frame Rate `30 / 60 / 120 FPS (Gaming)`
- **Video Audio:** System Audio (default On), Microphone (default On, Automatic external-first with live hot-swap), Auto-Ducking background video while speaking (default On)
- **Live Video Drawing & Cursor:** Temporary max drawings limit (`Unlimited`, `1` auto-replace, `2`, `3`, `5`), Show Cursor in Video (default On)
- **Video Privacy:** Hide all macOS notification banners (default On) & specific apps to hide from video (e.g. WhatsApp, Telegram, Slack, Mail, Discord)
- **Convenience:** Auto-copy saved video file to clipboard (`⌘V` to share, default On), Sound feedback (default On), Launch at Login
```

Looking for more prompts to **extend CrispShot, add new tools, translate to another language, or audit the Swift code**? See **[`PROMPTS.md`](./PROMPTS.md)**.

---

## Architecture

CrispShot is built with **100% native Apple frameworks and zero external dependencies**:
- **Capture & Video:** `ScreenCaptureKit` (`SCScreenshotManager`, `SCStream`, `SCContentFilter`), `AVFoundation` (`AVAssetWriter`, `AVCaptureSession`), `VideoToolbox`, `CoreAudio`
- **Graphics & UI:** `AppKit`, `SwiftUI` (Settings), `CoreGraphics`, `CoreImage`, `ImageIO`, `UniformTypeIdentifiers`
- **System Integration:** `Carbon` (`RegisterEventHotKey`), `ServiceManagement` (`SMAppService` Launch at Login)

See [`CONTRIBUTING.md`](./CONTRIBUTING.md) for the full module map.

---

## Developer & License

Created & maintained by **Emirhan Tekin ([@smileemir](https://github.com/smileemir))**.

Released under the **[MIT License](./LICENSE)** — completely free to use, modify, fork, and contribute.  
If CrispShot helps your workflow, please consider giving the repo a **Star** or supporting development:

<a href="https://buymeacoffee.com/smileemir" target="_blank">
  <img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" alt="Buy Me A Coffee" height="42" />
</a>
