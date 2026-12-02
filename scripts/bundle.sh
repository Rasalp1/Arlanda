#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/Arlanda.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "Building release binaries..."
cd "$ROOT_DIR"
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"

# Ensure App Icon is generated
if [ ! -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
    echo "Generating AppIcon..."
    swift "$ROOT_DIR/scripts/generate_icon.swift"
fi

echo "Creating Arlanda.app bundle..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_DIR/Arlanda" "$MACOS_DIR/Arlanda"
cp "$BIN_DIR/arlanda-cli" "$DIST_DIR/arlanda"
chmod +x "$MACOS_DIR/Arlanda" "$DIST_DIR/arlanda"

if [ -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi
if [ -f "$ROOT_DIR/Resources/AppIcon.png" ]; then
    cp "$ROOT_DIR/Resources/AppIcon.png" "$RESOURCES_DIR/AppIcon.png"
fi

cat > "$CONTENTS_DIR/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>Arlanda</string>
    <key>CFBundleExecutable</key>
    <string>Arlanda</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.arlanda.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Arlanda</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

# Set Finder custom icon flag (matches Manageur / Skiller / Workflow transparent silhouette)
if [ -f "$RESOURCES_DIR/AppIcon.icns" ]; then
    swift -e "
import Cocoa
let appPath = \"$APP_DIR\"
let icnsPath = appPath + \"/Contents/Resources/AppIcon.icns\"
if let img = NSImage(contentsOfFile: icnsPath) {
    _ = NSWorkspace.shared.setIcon(img, forFile: appPath, options: [])
}
"
fi

echo "Done!"
echo "  App bundle: $APP_DIR"
echo "  CLI binary: $DIST_DIR/arlanda"
echo ""
echo "Tip: install CLI on your PATH with:"
echo "  ln -sf \"$DIST_DIR/arlanda\" /usr/local/bin/arlanda"
