#!/bin/zsh
set -euo pipefail

PROJECT_ROOT="${0:A:h:h}"
cd "$PROJECT_ROOT"

if [[ -n "${SDKROOT:-}" ]]; then
    ACTIVE_SDK="$SDKROOT"
elif /usr/bin/xcodebuild -version >/dev/null 2>&1; then
    ACTIVE_SDK="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
elif [[ -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ]]; then
    # Some macOS 27 beta Command Line Tools bundle a compiler and SDK with
    # different patch revisions. The stable SDK remains fully compatible.
    ACTIVE_SDK="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
else
    ACTIVE_SDK="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
fi
LINK_SDK="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
LINK_SDK_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :Version' "$LINK_SDK/SDKSettings.plist")"

MODULE_CACHE="$PROJECT_ROOT/.build/ModuleCache"
SWIFTPM_CACHE="$PROJECT_ROOT/.build/swiftpm-cache"
SWIFTPM_CONFIG="$PROJECT_ROOT/.build/swiftpm-config"
SWIFTPM_SECURITY="$PROJECT_ROOT/.build/swiftpm-security"
mkdir -p "$MODULE_CACHE" "$SWIFTPM_CACHE" "$SWIFTPM_CONFIG" "$SWIFTPM_SECURITY"

PRIMARY_BINARY="$PROJECT_ROOT/.build/out/Products/Release/HomeAssistantTray"
LEGACY_BINARY="$PROJECT_ROOT/.build/arm64-apple-macosx/release/HomeAssistantTray"
STANDARD_BINARY="$PROJECT_ROOT/.build/release/HomeAssistantTray"
BUILD_LOG="$PROJECT_ROOT/.build/release-build.log"
/bin/rm -f "$PRIMARY_BINARY" "$LEGACY_BINARY" "$STANDARD_BINARY" "$BUILD_LOG"

env \
    SDKROOT="$ACTIVE_SDK" \
    CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" \
    SWIFTPM_MODULECACHE_OVERRIDE="$MODULE_CACHE" \
    /usr/bin/swift build \
        --disable-sandbox \
        --cache-path "$SWIFTPM_CACHE" \
        --config-path "$SWIFTPM_CONFIG" \
        --security-path "$SWIFTPM_SECURITY" \
        --configuration release \
        --arch arm64 \
        --product HomeAssistantTray \
        -Xlinker -platform_version \
        -Xlinker macos \
        -Xlinker 14.0 \
        -Xlinker "$LINK_SDK_VERSION" \
        -debug-info-format none 2>&1 | /usr/bin/tee "$BUILD_LOG"

BINARY="$PRIMARY_BINARY"
if [[ ! -f "$BINARY" ]]; then
    BINARY="$LEGACY_BINARY"
fi
if [[ ! -f "$BINARY" ]]; then
    BINARY="$STANDARD_BINARY"
fi
if [[ ! -f "$BINARY" ]]; then
    print -u2 "Binaire HomeAssistantTray introuvable après la compilation."
    exit 1
fi

APP_BUNDLE="$PROJECT_ROOT/dist/HA Tray.app"
/bin/rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
/usr/bin/ditto "$BINARY" "$APP_BUNDLE/Contents/MacOS/HomeAssistantTray"
/usr/bin/ditto "$PROJECT_ROOT/Support/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
/usr/bin/ditto "$PROJECT_ROOT/THIRD_PARTY_NOTICES.md" "$APP_BUNDLE/Contents/Resources/THIRD_PARTY_NOTICES.md"

RESOURCE_BUNDLE="$PROJECT_ROOT/.build/out/Products/Release/HomeAssistantTray_HomeAssistantTray.bundle"
if [[ ! -d "$RESOURCE_BUNDLE" ]]; then
    print -u2 "Bundle de ressources HomeAssistantTray introuvable après la compilation."
    exit 1
fi
/usr/bin/ditto \
    "$RESOURCE_BUNDLE" \
    "$APP_BUNDLE/Contents/Resources/HomeAssistantTray_HomeAssistantTray.bundle"
/bin/chmod 755 "$APP_BUNDLE/Contents/MacOS/HomeAssistantTray"

ICON_TEMP="$(/usr/bin/mktemp -d)"
trap '/bin/rm -rf "$ICON_TEMP"' EXIT

env \
    SDKROOT="$ACTIVE_SDK" \
    CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" \
    /usr/bin/xcrun --sdk macosx swiftc \
        -O \
        -sdk "$ACTIVE_SDK" \
        -module-cache-path "$MODULE_CACHE" \
        "$PROJECT_ROOT/Support/GenerateIcon.swift" \
        -o "$ICON_TEMP/generate-icon"
"$ICON_TEMP/generate-icon" \
    "$ICON_TEMP/AppIcon.png" \
    "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

/usr/bin/plutil -lint "$APP_BUNDLE/Contents/Info.plist" >/dev/null
SIGNING_IDENTITY="${SIGNING_IDENTITY:--}"
if [[ "$SIGNING_IDENTITY" == "-" ]]; then
    print -u2 "Avertissement : signature ad hoc de développement; utilisez SIGNING_IDENTITY pour une identité stable."
fi

/usr/bin/codesign \
    --force \
    --sign "$SIGNING_IDENTITY" \
    --identifier com.hatray.HomeAssistantTray \
    --options runtime \
    --entitlements "$PROJECT_ROOT/Support/HA Tray.entitlements" \
    "$APP_BUNDLE"
/usr/bin/codesign --verify --strict "$APP_BUNDLE"

print ""
print "App créée : $APP_BUNDLE"
/usr/bin/file "$APP_BUNDLE/Contents/MacOS/HomeAssistantTray"
