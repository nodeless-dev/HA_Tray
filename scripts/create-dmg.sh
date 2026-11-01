#!/bin/zsh

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_PATH="$ROOT_DIR/dist/HA Tray.app"

if [[ "${SKIP_BUILD:-0}" != "1" ]]; then
  "$ROOT_DIR/scripts/build-app.sh"
fi

if [[ ! -d "$APP_PATH" ]]; then
  print -u2 "App introuvable : $APP_PATH"
  exit 1
fi

codesign --verify --deep --strict "$APP_PATH"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_PATH/Contents/Info.plist")"
VOLUME_NAME="HA Tray $VERSION"
OUTPUT_PATH="${OUTPUT_PATH:-$ROOT_DIR/dist/HA Tray-$VERSION.dmg}"

if ! python3 -c 'import dmgbuild' >/dev/null 2>&1; then
  print -u2 "dmgbuild est requis. Installez-le avec : python3 -m pip install --user dmgbuild==1.6.5"
  exit 1
fi

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/ha-tray-dmg.XXXXXX")"
BACKUP_PATH=""

cleanup() {
  local exit_code=$?
  if (( exit_code != 0 )) && [[ -n "$BACKUP_PATH" && ! -e "$OUTPUT_PATH" ]]; then
    mv "$BACKUP_PATH" "$OUTPUT_PATH"
  fi
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

mkdir -p "$(dirname "$OUTPUT_PATH")"
if [[ -e "$OUTPUT_PATH" ]]; then
  BACKUP_PATH="$WORK_DIR/previous.dmg"
  mv "$OUTPUT_PATH" "$BACKUP_PATH"
fi

python3 -m dmgbuild \
  -s "$ROOT_DIR/scripts/dmg-settings.py" \
  -D "app=$APP_PATH" \
  -D "background=$ROOT_DIR/Support/DMGBackground.png" \
  "$VOLUME_NAME" \
  "$OUTPUT_PATH"

hdiutil verify -quiet "$OUTPUT_PATH"
BACKUP_PATH=""

print "DMG créé : $OUTPUT_PATH"
