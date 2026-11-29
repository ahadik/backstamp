#!/bin/bash
# Build the signed, notarized Backstamp.app and wrap it in a notarized DMG.
#
#   source .env.release && scripts/release-build.sh
#
# Needs APPLE_SIGNING_IDENTITY, APPLE_ID, APPLE_PASSWORD and APPLE_TEAM_ID (see
# README: Code Signing & Notarization). ALLOW_UNNOTARIZED=1 builds an ad-hoc
# signed, un-notarized DMG for local testing only.
set -e
cd "$(dirname "$0")/.."

PLIST=Resources/Info.plist
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$PLIST")
ARCH=$(uname -m)
case "$ARCH" in
  arm64) DMG_ARCH="aarch64" ;;
  x86_64) DMG_ARCH="x64" ;;
  *) echo "Unsupported architecture: $ARCH"; exit 1 ;;
esac

APP=build/Backstamp.app
DMG_PATH="build/backstamp_${VERSION}_${DMG_ARCH}.dmg"
NOTARIZE=1

if [ -z "$APPLE_SIGNING_IDENTITY" ] || [ -z "$APPLE_ID" ] || [ -z "$APPLE_PASSWORD" ] || [ -z "$APPLE_TEAM_ID" ]; then
  # Hard-fail rather than warn: a silently un-notarized DMG is Gatekeeper-blocked
  # on every user's machine (the v0.2.0 failure class). Sourcing .env.release is
  # the normal path. Intentional un-notarized local builds must opt in explicitly.
  if [ "$ALLOW_UNNOTARIZED" = "1" ]; then
    echo "Warning: signing/notarization variables not all set, but ALLOW_UNNOTARIZED=1 —"
    echo "producing an ad-hoc signed, UN-NOTARIZED DMG for local testing only."
    echo "Do NOT publish this build; users will hit a Gatekeeper block on mount."
    NOTARIZE=0
  else
    echo "Error: APPLE_SIGNING_IDENTITY / APPLE_ID / APPLE_PASSWORD / APPLE_TEAM_ID not all set."
    echo "Refusing to build an un-notarized DMG that users cannot open."
    echo "  - source .env.release, then re-run, to produce a notarized DMG, or"
    echo "  - set ALLOW_UNNOTARIZED=1 to build a local-testing-only DMG."
    exit 1
  fi
fi

echo "==> Building Backstamp v$VERSION ($DMG_ARCH)"
if [ "$NOTARIZE" = "1" ]; then
  CODESIGN_IDENTITY="$APPLE_SIGNING_IDENTITY" scripts/build-app.sh
else
  scripts/build-app.sh
fi

notarize() {
  echo ""
  echo "==> Submitting $(basename "$1") to Apple notary service"
  xcrun notarytool submit "$1" \
    --apple-id "$APPLE_ID" \
    --password "$APPLE_PASSWORD" \
    --team-id "$APPLE_TEAM_ID" \
    --wait
}

if [ "$NOTARIZE" = "1" ]; then
  ZIP="build/Backstamp-notarize.zip"
  rm -f "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"
  notarize "$ZIP"
  rm -f "$ZIP"
  echo "==> Stapling notarization ticket to the app"
  xcrun stapler staple "$APP"
fi

echo ""
echo "==> Creating DMG"
STAGING=$(mktemp -d /tmp/backstamp-dmg.XXXX)
cp -R "$APP" "$STAGING/"
ln -s /Applications "$STAGING/Applications"
rm -f "$DMG_PATH"
hdiutil create -volname "Backstamp" -srcfolder "$STAGING" -ov -format UDZO "$DMG_PATH" >/dev/null
rm -rf "$STAGING"

if [ "$NOTARIZE" = "1" ]; then
  codesign --force --timestamp --sign "$APPLE_SIGNING_IDENTITY" "$DMG_PATH"
  notarize "$DMG_PATH"
  echo "==> Stapling notarization ticket to the DMG"
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"
fi

echo ""
echo "Built: $DMG_PATH ($(du -h "$DMG_PATH" | cut -f1))"
echo "Next: smoke-test the DMG, then scripts/release-publish.sh."
