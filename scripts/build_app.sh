#!/bin/zsh
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="CrispShot"
BUNDLE_ID="com.crispshot.app"
APP_BUNDLE="${PROJECT_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

echo "🔨 Building ${APP_NAME} (release)..."
cd "${PROJECT_DIR}"
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/${APP_NAME}"
if [[ ! -f "${BIN_PATH}" ]]; then
    echo "❌ Build binary not found at ${BIN_PATH}"
    exit 1
fi

echo "📦 Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"

# Generate a clean native macOS app icon (.icns)
ICONSET_DIR="$(mktemp -d)/AppIcon.iconset"
mkdir -p "${ICONSET_DIR}"

swift - "${ICONSET_DIR}" << 'SWIFT_ICON_GEN'
import AppKit
import CoreGraphics
import Foundation

let outputDir = CommandLine.arguments[1]
let sizes: [(name: String, px: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

func renderIcon(size: Int) -> CGImage {
    let cs = CGColorSpace(name: CGColorSpace.displayP3)!
    let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    let s = CGFloat(size)
    let inset = s * 0.08
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let corner = cardRect.width * 0.225

    // Deep obsidian-to-indigo macOS squircle gradient
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: corner, cornerHeight: corner, transform: nil)
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    let gradColors = [
        CGColor(colorSpace: cs, components: [0.06, 0.09, 0.16, 1.0])!,
        CGColor(colorSpace: cs, components: [0.04, 0.28, 0.62, 1.0])!,
        CGColor(colorSpace: cs, components: [0.06, 0.56, 0.96, 1.0])!
    ] as CFArray
    let gradient = CGGradient(colorsSpace: cs, colors: gradColors, locations: [0.0, 0.58, 1.0])!
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: cardRect.minX, y: cardRect.minY),
        end: CGPoint(x: cardRect.maxX, y: cardRect.maxY),
        options: []
    )

    // Subtle glass highlight arc
    let glowRect = CGRect(x: cardRect.minX - s * 0.1, y: cardRect.midY, width: cardRect.width * 1.2, height: cardRect.height * 0.7)
    ctx.setFillColor(CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 0.09])!)
    ctx.fillEllipse(in: glowRect)
    ctx.restoreGState()

    // Crisp outer specular hairline
    ctx.setStrokeColor(CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 0.22])!)
    ctx.setLineWidth(max(1.0, s * 0.015))
    ctx.addPath(cardPath)
    ctx.strokePath()

    // Precision viewfinder corner brackets
    let margin = s * 0.27
    let bracketLen = s * 0.14
    let strokeW = max(1.5, s * 0.055)
    ctx.setStrokeColor(CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 0.96])!)
    ctx.setLineWidth(strokeW)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    let corners: [(CGPoint, CGPoint, CGPoint)] = [
        (CGPoint(x: margin, y: margin + bracketLen), CGPoint(x: margin, y: margin), CGPoint(x: margin + bracketLen, y: margin)),
        (CGPoint(x: s - margin - bracketLen, y: margin), CGPoint(x: s - margin, y: margin), CGPoint(x: s - margin, y: margin + bracketLen)),
        (CGPoint(x: margin, y: s - margin - bracketLen), CGPoint(x: margin, y: s - margin), CGPoint(x: margin + bracketLen, y: s - margin)),
        (CGPoint(x: s - margin - bracketLen, y: s - margin), CGPoint(x: s - margin, y: s - margin), CGPoint(x: s - margin, y: s - margin - bracketLen))
    ]
    for (p1, p2, p3) in corners {
        ctx.beginPath()
        ctx.move(to: p1)
        ctx.addLine(to: p2)
        ctx.addLine(to: p3)
        ctx.strokePath()
    }

    // Center crystal aperture dot
    let dotR = s * 0.095
    let dotRect = CGRect(x: s * 0.5 - dotR, y: s * 0.5 - dotR, width: dotR * 2, height: dotR * 2)
    ctx.setFillColor(CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 0.96])!)
    ctx.fillEllipse(in: dotRect)

    return ctx.makeImage()!
}

for entry in sizes {
    let img = renderIcon(size: entry.px)
    let url = URL(fileURLWithPath: outputDir).appendingPathComponent(entry.name)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, img, nil)
    CGImageDestinationFinalize(dest)
}
SWIFT_ICON_GEN

iconutil -c icns "${ICONSET_DIR}" -o "${RESOURCES_DIR}/AppIcon.icns"
rm -rf "$(dirname "${ICONSET_DIR}")"

cat > "${CONTENTS_DIR}/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>2.2.0</string>
    <key>CFBundleVersion</key>
    <string>4</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSScreenCaptureUsageDescription</key>
    <string>CrispShot requires Screen Recording permission to capture 100% lossless native Retina screenshots and studio-quality screen videos.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>CrispShot uses your built-in or external microphone to record voice narration alongside system audio in screen videos.</string>
</dict>
</plist>
PLIST

LOCAL_CERT_NAME="CrispShot Local Sign"
if security find-identity -p codesigning "$HOME/Library/Keychains/login.keychain-db" 2>/dev/null | grep -q "\"${LOCAL_CERT_NAME}\""; then
    echo "🔏 Signing ${APP_BUNDLE} with persistent certificate (${LOCAL_CERT_NAME})..."
    codesign --force --deep --sign "${LOCAL_CERT_NAME}" --identifier "${BUNDLE_ID}" "${APP_BUNDLE}"
else
    echo "🔏 Signing ${APP_BUNDLE} (ad-hoc fallback — create '${LOCAL_CERT_NAME}' for persistent macOS permissions)..."
    codesign --force --deep --sign - --identifier "${BUNDLE_ID}" "${APP_BUNDLE}"
fi

echo "✅ Built successfully: ${APP_BUNDLE}"
