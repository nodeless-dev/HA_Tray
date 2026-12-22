#!/bin/zsh
set -euo pipefail

PROJECT_ROOT="${0:A:h:h}"
cd "$PROJECT_ROOT"

SIGNING_IDENTITY="${SIGNING_IDENTITY:--}"
ENABLE_SPARKLE=0
if [[ "$SIGNING_IDENTITY" != "-" ]]; then
    SPARKLE_PUBLIC_KEY="${SPARKLE_PUBLIC_KEY:-$(<"$PROJECT_ROOT/Support/SparklePublicKey.txt")}"
    if [[ ! "$SPARKLE_PUBLIC_KEY" =~ '^[A-Za-z0-9+/]{43}=$' ]]; then
        print -u2 "SPARKLE_PUBLIC_KEY doit contenir la clé publique EdDSA fournie par Sparkle."
        exit 1
    fi
    ENABLE_SPARKLE=1
elif [[ -n "${SPARKLE_PUBLIC_KEY:-}" ]]; then
    print -u2 "Les mises à jour intégrées nécessitent une identité de signature Apple."
    exit 1
fi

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
    HA_TRAY_ENABLE_SPARKLE="$ENABLE_SPARKLE" \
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
        -Xlinker -rpath \
        -Xlinker @executable_path/../Frameworks \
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

ENTITLEMENTS="$PROJECT_ROOT/Support/HA Tray.entitlements"
if [[ "$ENABLE_SPARKLE" == 1 ]]; then
    SPARKLE_ROOT="$PROJECT_ROOT/.build/artifacts/sparkle/Sparkle"
    SPARKLE_SOURCE="$(find "$SPARKLE_ROOT" -type d -path '*/macos-*/Sparkle.framework' -print -quit)"
    if [[ ! -d "$SPARKLE_SOURCE" ]]; then
        print -u2 "Framework Sparkle introuvable après la compilation."
        exit 1
    fi

    FRAMEWORK="$APP_BUNDLE/Contents/Frameworks/Sparkle.framework"
    mkdir -p "$APP_BUNDLE/Contents/Frameworks"
    /usr/bin/ditto "$SPARKLE_SOURCE" "$FRAMEWORK"
    /usr/bin/ditto "$SPARKLE_ROOT/LICENSE" "$APP_BUNDLE/Contents/Resources/Sparkle-LICENSE.txt"
    SPARKLE_VERSION="$FRAMEWORK/Versions/Current"
    /usr/bin/codesign --force --sign "$SIGNING_IDENTITY" --options runtime \
        "$SPARKLE_VERSION/XPCServices/Installer.xpc"
    /usr/bin/codesign --force --sign "$SIGNING_IDENTITY" --options runtime \
        --preserve-metadata=entitlements "$SPARKLE_VERSION/XPCServices/Downloader.xpc"
    /usr/bin/codesign --force --sign "$SIGNING_IDENTITY" --options runtime \
        "$SPARKLE_VERSION/Autoupdate"
    /usr/bin/codesign --force --sign "$SIGNING_IDENTITY" --options runtime \
        "$SPARKLE_VERSION/Updater.app"
    /usr/bin/codesign --force --sign "$SIGNING_IDENTITY" --options runtime "$FRAMEWORK"

    INFO_PLIST="$APP_BUNDLE/Contents/Info.plist"
    /usr/bin/plutil -insert SUFeedURL -string 'https://github.com/nodeless-dev/HA_Tray/releases/latest/download/appcast.xml' "$INFO_PLIST"
    /usr/bin/plutil -insert SUPublicEDKey -string "$SPARKLE_PUBLIC_KEY" "$INFO_PLIST"
    /usr/bin/plutil -insert SUEnableInstallerLauncherService -bool true "$INFO_PLIST"
    /usr/bin/plutil -insert SUEnableAutomaticChecks -bool false "$INFO_PLIST"
    /usr/bin/plutil -insert SUAllowsAutomaticUpdates -bool false "$INFO_PLIST"
    /usr/bin/plutil -insert SUVerifyUpdateBeforeExtraction -bool true "$INFO_PLIST"
    /usr/bin/plutil -insert SURequireSignedFeed -bool true "$INFO_PLIST"
    /usr/bin/plutil -insert SURequireFeedBundleIdentifier -bool true "$INFO_PLIST"

    /usr/bin/ditto "$ENTITLEMENTS" "$ICON_TEMP/entitlements.plist"
    ENTITLEMENTS="$ICON_TEMP/entitlements.plist"
    /usr/libexec/PlistBuddy \
        -c 'Add :com.apple.security.temporary-exception.mach-lookup.global-name array' \
        -c 'Add :com.apple.security.temporary-exception.mach-lookup.global-name:0 string com.hatray.HomeAssistantTray-spks' \
        -c 'Add :com.apple.security.temporary-exception.mach-lookup.global-name:1 string com.hatray.HomeAssistantTray-spki' \
        "$ENTITLEMENTS"
fi
/usr/bin/plutil -lint "$APP_BUNDLE/Contents/Info.plist" >/dev/null
if [[ "$SIGNING_IDENTITY" == "-" ]]; then
    print -u2 "Avertissement : signature ad hoc de développement; utilisez SIGNING_IDENTITY pour une identité stable."
fi

/usr/bin/codesign \
    --force \
    --sign "$SIGNING_IDENTITY" \
    --identifier com.hatray.HomeAssistantTray \
    --options runtime \
    --entitlements "$ENTITLEMENTS" \
    "$APP_BUNDLE"
/usr/bin/codesign --verify --deep --strict "$APP_BUNDLE"

print ""
print "App créée : $APP_BUNDLE"
/usr/bin/file "$APP_BUNDLE/Contents/MacOS/HomeAssistantTray"
