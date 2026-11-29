#!/bin/bash
# Build Backstamp.app from the Swift package.
#
#   scripts/build-app.sh            # release build → build/Backstamp.app
#   scripts/build-app.sh --debug    # debug build
#   EXIFTOOL_RESOURCES=/path scripts/build-app.sh
#   CODESIGN_IDENTITY="Developer ID Application: …" scripts/build-app.sh
#
# ExifTool (the script, its lib/ tree and exiftool.config) is copied from
# Resources/exiftool by default (see README: ExifTool setup). With a real
# signing identity the bundle is signed with the hardened runtime and a secure
# timestamp, as notarization requires; otherwise it is ad-hoc signed.
set -euo pipefail

cd "$(dirname "$0")/.."
CONFIG=release
if [[ "${1:-}" == "--debug" ]]; then CONFIG=debug; fi

RESOURCES_SRC="${EXIFTOOL_RESOURCES:-Resources/exiftool}"
if [[ ! -f "$RESOURCES_SRC/exiftool" ]]; then
  echo "error: exiftool not found at $RESOURCES_SRC/exiftool (see README: ExifTool setup)" >&2
  exit 1
fi

echo "Building ($CONFIG)…"
swift build -c "$CONFIG" 2>&1 | grep -v "Source files for target" || true
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
[[ -x "$BIN_DIR/Backstamp" ]] || { echo "error: build failed" >&2; exit 1; }

APP=build/Backstamp.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN_DIR/Backstamp" "$APP/Contents/MacOS/Backstamp"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
echo -n "APPL????" > "$APP/Contents/PkgInfo"

# SwiftPM resource bundle (timezone database).
if [[ -d "$BIN_DIR/Backstamp_BackstampCore.bundle" ]]; then
  cp -R "$BIN_DIR/Backstamp_BackstampCore.bundle" "$APP/Contents/Resources/"
fi

# ExifTool: script + Perl library + the FilmStock tag config.
cp "$RESOURCES_SRC/exiftool" "$APP/Contents/Resources/exiftool"
chmod +x "$APP/Contents/Resources/exiftool"
cp -R "$RESOURCES_SRC/lib" "$APP/Contents/Resources/lib"
[[ -f "$RESOURCES_SRC/exiftool.config" ]] && cp "$RESOURCES_SRC/exiftool.config" "$APP/Contents/Resources/exiftool.config"

IDENTITY="${CODESIGN_IDENTITY:--}"
if [[ "$IDENTITY" == "-" ]]; then
  codesign --force --deep --sign - "$APP" 2>&1 | grep -v "replacing existing signature" || true
else
  codesign --force --deep --options runtime --timestamp --sign "$IDENTITY" "$APP"
  codesign --verify --deep --strict "$APP"
fi

echo "Built $APP"
