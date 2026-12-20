#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="MacSystemMonitor"
APP_BUNDLE="${SCRIPT_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

if swiftc -O -target arm64-apple-macos13.0 -o "${MACOS_DIR}/${APP_NAME}_arm64" "${SCRIPT_DIR}/MenuBarApp.swift" -framework Cocoa -framework ServiceManagement 2>/dev/null && \
   swiftc -O -target x86_64-apple-macos13.0 -o "${MACOS_DIR}/${APP_NAME}_x86_64" "${SCRIPT_DIR}/MenuBarApp.swift" -framework Cocoa -framework ServiceManagement 2>/dev/null; then
    lipo -create "${MACOS_DIR}/${APP_NAME}_arm64" "${MACOS_DIR}/${APP_NAME}_x86_64" -output "${MACOS_DIR}/${APP_NAME}"
    rm -f "${MACOS_DIR}/${APP_NAME}_arm64" "${MACOS_DIR}/${APP_NAME}_x86_64"
else
    rm -f "${MACOS_DIR}/${APP_NAME}_arm64" "${MACOS_DIR}/${APP_NAME}_x86_64"
    swiftc -O -o "${MACOS_DIR}/${APP_NAME}" "${SCRIPT_DIR}/MenuBarApp.swift" -framework Cocoa -framework ServiceManagement
fi

cp "${SCRIPT_DIR}/config.sh" "${SCRIPT_DIR}/monitor.sh" "${SCRIPT_DIR}/.env.example" "${RESOURCES_DIR}/"
chmod +x "${RESOURCES_DIR}/config.sh" "${RESOURCES_DIR}/monitor.sh"

# Generate AppIcon.icns using CoreGraphics + iconutil
ICONSET_DIR="$(mktemp -d)/AppIcon.iconset"
mkdir -p "${ICONSET_DIR}"

swift - "${ICONSET_DIR}" <<'SWIFT'
import Cocoa

let iconsetPath = CommandLine.arguments[1]
let sizes = [16, 32, 64, 128, 256, 512]

func renderIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let rect = NSRect(x: 0, y: 0, width: s, height: s)
    let path = NSBezierPath(roundedRect: rect.insetBy(dx: s * 0.06, dy: s * 0.06), xRadius: s * 0.22, yRadius: s * 0.22)
    let grad = NSGradient(starting: NSColor(calibratedRed: 0.08, green: 0.55, blue: 0.45, alpha: 1.0),
                          ending: NSColor(calibratedRed: 0.05, green: 0.30, blue: 0.45, alpha: 1.0))!
    grad.draw(in: path, angle: -45)

    // Draw pulse / monitor line
    let pulse = NSBezierPath()
    pulse.lineWidth = max(1.5, s * 0.07)
    pulse.lineCapStyle = .round
    pulse.lineJoinStyle = .round
    pulse.move(to: NSPoint(x: s * 0.18, y: s * 0.50))
    pulse.line(to: NSPoint(x: s * 0.34, y: s * 0.50))
    pulse.line(to: NSPoint(x: s * 0.44, y: s * 0.72))
    pulse.line(to: NSPoint(x: s * 0.56, y: s * 0.28))
    pulse.line(to: NSPoint(x: s * 0.66, y: s * 0.50))
    pulse.line(to: NSPoint(x: s * 0.82, y: s * 0.50))
    NSColor.white.setStroke()
    pulse.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for sz in sizes {
    if let data = renderIcon(size: sz) {
        try? data.write(to: URL(fileURLWithPath: "\(iconsetPath)/icon_\(sz)x\(sz).png"))
    }
    if sz <= 256, let data2x = renderIcon(size: sz * 2) {
        try? data2x.write(to: URL(fileURLWithPath: "\(iconsetPath)/icon_\(sz)x\(sz)@2x.png"))
    }
}
SWIFT

iconutil -c icns "${ICONSET_DIR}" -o "${RESOURCES_DIR}/AppIcon.icns"
rm -rf "$(dirname "${ICONSET_DIR}")"

cat > "${CONTENTS_DIR}/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.mac.system.monitor.menubar</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleVersion</key>
    <string>1.0.1</string>
    <key>LSUIElement</key>
    <true/>
    <key>ProjectDir</key>
    <string>${SCRIPT_DIR}</string>
</dict>
</plist>
EOF

codesign --force --deep --sign - "${APP_BUNDLE}" >/dev/null 2>&1 || true
echo "[OK] Built ${APP_BUNDLE}"
