#!/usr/bin/env bash
# Build an unsigned Volna-iOS.ipa (ready for SideStore / AltStore / TrollStore) on macOS with Xcode.
set -euo pipefail

cd "$(dirname "$0")"

CONFIG="${1:-release}"
IOS_SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
TRIPLE="arm64-apple-ios26.0"

echo "> Building VolnaIOS ($CONFIG) for $TRIPLE..."
swift build ${SWIFT_BUILD_FLAGS:-} \
    --sdk "$IOS_SDK" \
    --triple "$TRIPLE" \
    --configuration "$CONFIG" \
    --product VolnaIOS \
    -Xswiftc -DVOLNA_IOS_EXEC \
    -Xcc -isysroot -Xcc "$IOS_SDK" \
    -Xlinker -syslibroot -Xlinker "$IOS_SDK"

BIN_DIR="$(swift build ${SWIFT_BUILD_FLAGS:-} --sdk "$IOS_SDK" --triple "$TRIPLE" --configuration "$CONFIG" --show-bin-path)"
STAGE_DIR="build/ios-stage"
PAYLOAD_APP="$STAGE_DIR/Payload/Volna.app"

rm -rf "$STAGE_DIR" "build/Volna-iOS.ipa"
mkdir -p "$PAYLOAD_APP"

cp "$BIN_DIR/VolnaIOS" "$PAYLOAD_APP/Volna"
find "$BIN_DIR" -maxdepth 1 -name "*.bundle" -exec cp -R {} "$PAYLOAD_APP/" \;
cp "Resources/AppIcon.png" "$PAYLOAD_APP/AppIcon60x60@2x.png" 2>/dev/null || true
cp "Resources/AppIcon.png" "$PAYLOAD_APP/AppIcon76x76@2x~ipad.png" 2>/dev/null || true
if [ -d "Sources/Volna/Resources/VocalModel" ]; then
    cp -R "Sources/Volna/Resources/VocalModel" "$PAYLOAD_APP/VocalModel"
fi

sed \
    -e 's/$(EXECUTABLE_NAME)/Volna/g' \
    -e 's/$(PRODUCT_BUNDLE_IDENTIFIER)/com.griffoon.volna/g' \
    -e 's/$(PRODUCT_NAME)/Волна/g' \
    -e 's/$(DEVELOPMENT_LANGUAGE)/ru/g' \
    "Info.plist" > "$PAYLOAD_APP/Info.plist"

/usr/libexec/PlistBuddy -c "Add :CFBundlePackageType string APPL" "$PAYLOAD_APP/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :CFBundleExecutable string Volna" "$PAYLOAD_APP/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string com.griffoon.volna" "$PAYLOAD_APP/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string 0.13.0" "$PAYLOAD_APP/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :CFBundleVersion string 13" "$PAYLOAD_APP/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :MinimumOSVersion string 26.0" "$PAYLOAD_APP/Info.plist" 2>/dev/null || true

(
    cd "$STAGE_DIR"
    ditto -c -k --sequesterRsrc --keepParent Payload ../Volna-iOS.ipa
)
rm -rf "$STAGE_DIR"

echo "> Built: $(pwd)/build/Volna-iOS.ipa"
