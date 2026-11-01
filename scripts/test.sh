#!/bin/zsh
set -euo pipefail

PROJECT_ROOT="${0:A:h:h}"
cd "$PROJECT_ROOT"

if [[ -n "${SDKROOT:-}" ]]; then
    ACTIVE_SDK="$SDKROOT"
elif /usr/bin/xcodebuild -version >/dev/null 2>&1; then
    ACTIVE_SDK="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
elif [[ -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ]]; then
    ACTIVE_SDK="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
else
    ACTIVE_SDK="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
fi

MODULE_CACHE="$PROJECT_ROOT/.build/ModuleCache"
PACKAGE_FRAMEWORKS="$PROJECT_ROOT/.build/out/Products/Debug/PackageFrameworks"
SWIFTPM_CACHE="$PROJECT_ROOT/.build/swiftpm-cache"
SWIFTPM_CONFIG="$PROJECT_ROOT/.build/swiftpm-config"
SWIFTPM_SECURITY="$PROJECT_ROOT/.build/swiftpm-security"
mkdir -p "$MODULE_CACHE" "$PACKAGE_FRAMEWORKS" "$SWIFTPM_CACHE" "$SWIFTPM_CONFIG" "$SWIFTPM_SECURITY"

# Xcode normally supplies Testing at build and run time. Command Line Tools-only
# installs need a complete copy beside the test bundle.
DEVELOPER_DIRECTORY="$(/usr/bin/xcode-select -p)"
TESTING_FRAMEWORK_SOURCE="$DEVELOPER_DIRECTORY/Library/Developer/Frameworks/Testing.framework"
if [[ -d "$TESTING_FRAMEWORK_SOURCE" ]]; then
    /bin/rm -rf "$PACKAGE_FRAMEWORKS/Testing.framework"
    /usr/bin/ditto "$TESTING_FRAMEWORK_SOURCE" "$PACKAGE_FRAMEWORKS/Testing.framework"
fi
TESTING_INTEROP_SOURCE="$DEVELOPER_DIRECTORY/Library/Developer/usr/lib/lib_TestingInterop.dylib"
if [[ -f "$TESTING_INTEROP_SOURCE" ]]; then
    /bin/rm -f "$PACKAGE_FRAMEWORKS/lib_TestingInterop.dylib"
    /usr/bin/ditto "$TESTING_INTEROP_SOURCE" "$PACKAGE_FRAMEWORKS/lib_TestingInterop.dylib"
fi

TESTING_MACROS="$DEVELOPER_DIRECTORY/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
TESTING_MACRO_FLAGS=()
if [[ -f "$TESTING_MACROS" ]]; then
    TESTING_MACRO_FLAGS=(
        -Xswiftc -load-plugin-library
        -Xswiftc "$TESTING_MACROS"
    )
fi

env \
    SDKROOT="$ACTIVE_SDK" \
    CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" \
    SWIFTPM_MODULECACHE_OVERRIDE="$MODULE_CACHE" \
    /usr/bin/swift test \
        --disable-sandbox \
        --cache-path "$SWIFTPM_CACHE" \
        --config-path "$SWIFTPM_CONFIG" \
        --security-path "$SWIFTPM_SECURITY" \
        "${TESTING_MACRO_FLAGS[@]}"
