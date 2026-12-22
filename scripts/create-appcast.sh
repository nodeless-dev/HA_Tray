#!/bin/zsh
set -euo pipefail

PROJECT_ROOT="${0:A:h:h}"
cd "$PROJECT_ROOT"

APP_BUNDLE="$PROJECT_ROOT/dist/HA Tray.app"
INFO_PLIST="$APP_BUNDLE/Contents/Info.plist"
TOOLS_DIR="${SPARKLE_TOOLS_DIR:-$PROJECT_ROOT/.build/artifacts/sparkle/Sparkle/bin}"
PLIST_BUDDY=/usr/libexec/PlistBuddy
VERSION="$($PLIST_BUDDY -c 'Print :CFBundleShortVersionString' "$INFO_PLIST")"
BUILD="$($PLIST_BUDDY -c 'Print :CFBundleVersion' "$INFO_PLIST")"
RELEASE_DIR="${1:-$PROJECT_ROOT/dist/sparkle-$VERSION}"
RELEASE_NOTES="${2:-}"
ARCHIVE_NAME="HA-Tray-$VERSION.zip"
DOWNLOAD_PREFIX="https://github.com/nodeless-dev/HA_Tray/releases/download/v$VERSION/"

/usr/bin/codesign --verify --deep --strict "$APP_BUNDLE"
[[ "$($PLIST_BUDDY -c 'Print :SURequireSignedFeed' "$INFO_PLIST")" == true ]]
[[ "$($PLIST_BUDDY -c 'Print :SURequireFeedBundleIdentifier' "$INFO_PLIST")" == true ]]
[[ "$($PLIST_BUDDY -c 'Print :SUVerifyUpdateBeforeExtraction' "$INFO_PLIST")" == true ]]
[[ -d "$APP_BUNDLE/Contents/Frameworks/Sparkle.framework" ]]
PUBLIC_KEY="$($PLIST_BUDDY -c 'Print :SUPublicEDKey' "$INFO_PLIST")"
if [[ "$PUBLIC_KEY" != "$(<Support/SparklePublicKey.txt)" || "$PUBLIC_KEY" != "$("$TOOLS_DIR/generate_keys" --account ha-tray -p)" ]]; then
    print -u2 "La clé de mise à jour ne correspond pas à celle du projet."
    exit 1
fi

mkdir "$RELEASE_DIR"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$RELEASE_DIR/$ARCHIVE_NAME"
if [[ -n "$RELEASE_NOTES" ]]; then
    /bin/cp "$RELEASE_NOTES" "$RELEASE_DIR/HA-Tray-$VERSION.md"
fi
"$TOOLS_DIR/generate_appcast" --account ha-tray --maximum-deltas 0 --embed-release-notes \
    --download-url-prefix "$DOWNLOAD_PREFIX" "$RELEASE_DIR"

# Verify the signed feed and the exact archive it advertises before upload.
"$TOOLS_DIR/sign_update" --account ha-tray --verify "$RELEASE_DIR/appcast.xml"
ARCHIVE_SIGNATURE="$(python3 - "$RELEASE_DIR" "$ARCHIVE_NAME" "$VERSION" "$BUILD" "$DOWNLOAD_PREFIX" <<'PY'
import sys
from pathlib import Path
from xml.etree import ElementTree as ET

folder, filename, version, build, url_prefix = sys.argv[1:]
folder = Path(folder)
ns = {"sparkle": "http://www.andymatuschak.org/xml-namespaces/sparkle"}
root = ET.parse(folder / "appcast.xml").getroot()
item = root.find("./channel/item")
assert item is not None, "Missing update"
assert item.findtext("sparkle:shortVersionString", namespaces=ns) == version
assert item.findtext("sparkle:version", namespaces=ns) == build
assert root.findtext("./channel/sparkle:bundleIdentifier", namespaces=ns) == "com.hatray.HomeAssistantTray"
enclosure = item.find("enclosure")
assert enclosure is not None
assert enclosure.get("url") == url_prefix + filename
assert int(enclosure.get("length", "0")) == (folder / filename).stat().st_size
signature = enclosure.get(f"{{{ns['sparkle']}}}edSignature")
assert signature, "Missing archive signature"
print(signature)
PY
)"
"$TOOLS_DIR/sign_update" --account ha-tray --verify "$RELEASE_DIR/$ARCHIVE_NAME" "$ARCHIVE_SIGNATURE"
print "Flux et archive vérifiés : $RELEASE_DIR"
