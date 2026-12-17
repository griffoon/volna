#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

CONFIG="${1:-debug}"
echo "> Building VolnaMac ($CONFIG)..."
swift build ${SWIFT_BUILD_FLAGS:-} --configuration "$CONFIG" --product VolnaMac

BIN_DIR="$(swift build ${SWIFT_BUILD_FLAGS:-} --configuration "$CONFIG" --show-bin-path)"
APP_DIR="build/Volna.app"
ICNS_CACHE="build/AppIcon.icns"
mkdir -p build

# Generate native macOS .icns icon from Resources/AppIconMac.png (or AppIcon.png)
ICON_SRC="Resources/AppIconMac.png"
[ -f "$ICON_SRC" ] || ICON_SRC="Resources/AppIcon.png"
if [ -f "$ICON_SRC" ] && { [ ! -f "$ICNS_CACHE" ] || [ "$ICON_SRC" -nt "$ICNS_CACHE" ]; }; then
    python3 -c '
import struct, pathlib, sys
png = pathlib.Path(sys.argv[1]).read_bytes()
chunk = b"ic10" + struct.pack(">I", 8 + len(png)) + png
pathlib.Path("build/AppIcon.icns").write_bytes(b"icns" + struct.pack(">I", 8 + len(chunk)) + chunk)
' "$ICON_SRC" 2>/dev/null || true
fi

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN_DIR/VolnaMac" "$APP_DIR/Contents/MacOS/Volna"
cp ../CHANGELOG.md "$APP_DIR/Contents/Resources/CHANGELOG.md"
# Copy SwiftPM resource bundle(s) next to the binary / Resources
find "$BIN_DIR" -maxdepth 1 -name "*.bundle" -exec cp -R {} "$APP_DIR/Contents/Resources/" \;
cp "Resources/AppIcon.png" "$APP_DIR/Contents/Resources/AppIcon.png" 2>/dev/null || true
if [ -f "$ICNS_CACHE" ]; then
    cp "$ICNS_CACHE" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi
if [ -d "Sources/Volna/Resources/VocalModel" ]; then
    cp -R "Sources/Volna/Resources/VocalModel" "$APP_DIR/Contents/Resources/VocalModel"
fi

cat > "$APP_DIR/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>ru</string>
    <key>CFBundleExecutable</key>
    <string>Volna</string>
    <key>CFBundleIdentifier</key>
    <string>com.griffoon.volna.mac</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Волна</string>
    <key>CFBundleDisplayName</key>
    <string>Волна</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.14.5</string>
    <key>CFBundleVersion</key>
    <string>19</string>
    <key>LSMinimumSystemVersion</key>
    <string>26.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>com.griffoon.volna</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>volna</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
EOF

# Ad-hoc sign the bundle so macOS Gatekeeper & Keychain treat rebuilds consistently
codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true

echo "> Built: $(pwd)/$APP_DIR"
echo "> Run with: open $(pwd)/$APP_DIR"
