#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Scroll Mode"
BUNDLE_DIR="$ROOT_DIR/build/${APP_NAME}.app"
CONTENTS_DIR="$BUNDLE_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ICONSET_DIR="$ROOT_DIR/build/AppIcon.iconset"

echo "▶ Building $APP_NAME (Release)..."
cd "$ROOT_DIR"
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/ScrollMode"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "✗ Binary not found at $BIN_PATH"
  exit 1
fi

echo "▶ Generating AppIcon.icns..."
rm -rf "$ICONSET_DIR" "$BUNDLE_DIR"
mkdir -p "$ICONSET_DIR" "$MACOS_DIR" "$RESOURCES_DIR"

swift - "$ICONSET_DIR" <<'SWIFT'
import AppKit
import Foundation

let outDir = CommandLine.arguments[1]

func renderIcon(size: Int) -> NSImage {
    let s = CGFloat(size)
    let img = NSImage(size: NSSize(width: s, height: s))
    img.lockFocus()

    let bounds = NSRect(x: 0, y: 0, width: s, height: s)
    let inset = s * 0.08
    let bgRect = bounds.insetBy(dx: inset, dy: inset)
    let radius = s * 0.22
    let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: radius, yRadius: radius)

    // Smooth macOS gradient background
    let grad = NSGradient(
        starting: NSColor(calibratedRed: 0.11, green: 0.45, blue: 0.96, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.05, green: 0.24, blue: 0.68, alpha: 1.0)
    )!
    grad.draw(in: bgPath, angle: -90)

    // Subtle inner highlight
    NSColor.white.withAlphaComponent(0.18).setStroke()
    bgPath.lineWidth = max(1.0, s * 0.015)
    bgPath.stroke()

    // Central mouse/trackpad card silhouette
    let cardW = s * 0.36
    let cardH = s * 0.56
    let cardRect = NSRect(x: (s - cardW) / 2, y: (s - cardH) / 2, width: cardW, height: cardH)
    let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: cardW * 0.45, yRadius: cardW * 0.45)
    NSColor.white.withAlphaComponent(0.16).setFill()
    cardPath.fill()
    NSColor.white.withAlphaComponent(0.85).setStroke()
    cardPath.lineWidth = max(1.5, s * 0.032)
    cardPath.stroke()

    // Bidirectional scroll arrows inside
    let arrow = NSBezierPath()
    arrow.lineWidth = max(1.5, s * 0.038)
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    NSColor.white.setStroke()

    let cx = s * 0.5
    let topY = s * 0.66
    let botY = s * 0.34
    let wing = s * 0.075

    arrow.move(to: NSPoint(x: cx, y: botY))
    arrow.line(to: NSPoint(x: cx, y: topY))

    arrow.move(to: NSPoint(x: cx - wing, y: topY - wing))
    arrow.line(to: NSPoint(x: cx, y: topY))
    arrow.line(to: NSPoint(x: cx + wing, y: topY - wing))

    arrow.move(to: NSPoint(x: cx - wing, y: botY + wing))
    arrow.line(to: NSPoint(x: cx, y: botY))
    arrow.line(to: NSPoint(x: cx + wing, y: botY + wing))

    arrow.stroke()
    img.unlockFocus()
    return img
}

let sizes: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png")
]

for (px, filename) in sizes {
    let image = renderIcon(size: px)
    if let tiff = image.tiffRepresentation,
       let rep = NSBitmapImageRep(data: tiff),
       let png = rep.representation(using: .png, properties: [:]) {
        let url = URL(fileURLWithPath: outDir).appendingPathComponent(filename)
        try png.write(to: url)
    }
}
SWIFT

iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"
rm -rf "$ICONSET_DIR"

echo "▶ Assembling bundle..."
cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"
strip -x "$MACOS_DIR/$APP_NAME" 2>/dev/null || true
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"

echo "▶ Code signing (ad-hoc)..."
codesign --force --deep --sign - "$BUNDLE_DIR"

echo "✓ Built: $BUNDLE_DIR"
du -sh "$BUNDLE_DIR" "$MACOS_DIR/$APP_NAME"
