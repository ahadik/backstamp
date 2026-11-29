#!/bin/bash
# Bump the version (optional), verify the bundled ExifTool payload, create the
# release-notes stub, and run the build + tests.
#
#   scripts/release-pre-build.sh            # verify only
#   scripts/release-pre-build.sh patch      # or: minor | major | X.Y.Z
set -e
cd "$(dirname "$0")/.."

PLIST=Resources/Info.plist
PB=/usr/libexec/PlistBuddy
BUMP_ARG="${1:-}"
CURRENT_VERSION=$("$PB" -c "Print CFBundleShortVersionString" "$PLIST")

# ── Optional version bump ─────────────────────────────────────────────────────

if [ -n "$BUMP_ARG" ]; then
  IFS=. read -r MAJ MIN PAT <<< "$CURRENT_VERSION"
  case "$BUMP_ARG" in
    patch) NEW_VERSION="$MAJ.$MIN.$((PAT + 1))" ;;
    minor) NEW_VERSION="$MAJ.$((MIN + 1)).0" ;;
    major) NEW_VERSION="$((MAJ + 1)).0.0" ;;
    *)
      if [[ "$BUMP_ARG" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        NEW_VERSION="$BUMP_ARG"
      else
        echo "Error: invalid version argument '$BUMP_ARG'."
        echo "Pass patch, minor, major, or an explicit X.Y.Z version."
        exit 1
      fi
      ;;
  esac

  if [ "$NEW_VERSION" = "$CURRENT_VERSION" ]; then
    echo "==> Version already at $CURRENT_VERSION; skipping bump."
  else
    echo "==> Bumping version: $CURRENT_VERSION -> $NEW_VERSION"
    BUILD=$("$PB" -c "Print CFBundleVersion" "$PLIST")
    "$PB" -c "Set CFBundleShortVersionString $NEW_VERSION" "$PLIST"
    "$PB" -c "Set CFBundleVersion $((BUILD + 1))" "$PLIST"
    echo "  Updated $PLIST (build $((BUILD + 1)))"
    echo ""
  fi
fi

VERSION=$("$PB" -c "Print CFBundleShortVersionString" "$PLIST")
echo "Version: $VERSION (build $("$PB" -c "Print CFBundleVersion" "$PLIST"))"

# ── Bundled exiftool payload verification ─────────────────────────────────────
# The exiftool script, its Perl module tree (lib/) and exiftool.config live in
# Resources/exiftool; the script and lib/ are gitignored and installed manually
# (see README). A fresh clone has none of them, and build-app.sh would ship a
# bundle missing the metadata engine. Verify the payload exists AND runs.

echo ""
echo "==> Verifying bundled exiftool payload"

RES_DIR="Resources/exiftool"
MISSING=0
for f in "$RES_DIR/exiftool" "$RES_DIR/exiftool.config" "$RES_DIR/lib/Image/ExifTool.pm"; do
  if [ ! -e "$f" ]; then
    echo "  MISSING: $f"
    MISSING=1
  fi
done

if [ "$MISSING" -ne 0 ]; then
  echo ""
  echo "Error: bundled exiftool payload is incomplete. The script and lib/ are"
  echo "gitignored and must be installed manually (see README: ExifTool setup)."
  exit 1
fi

if [ -x /usr/bin/perl ]; then
  ET_VER=$(/usr/bin/perl "$RES_DIR/exiftool" -ver 2>&1) || {
    echo ""
    echo "Error: bundled exiftool failed to run:"
    echo "$ET_VER" | sed 's/^/    /'
    echo "The lib/ module tree is likely incomplete. Reinstall it (see README)."
    exit 1
  }
  echo "  exiftool $ET_VER OK (script + lib/ + config present)"
else
  echo "  Warning: /usr/bin/perl not found; skipped runtime check (files present)."
fi

# ── Release notes stub ────────────────────────────────────────────────────────

NOTES_FILE="release-notes/v${VERSION}.md"
mkdir -p release-notes
if [ ! -f "$NOTES_FILE" ]; then
  cat > "$NOTES_FILE" <<NOTES
# v${VERSION}

## Added

## Changed

## Fixed

NOTES
  echo ""
  echo "Created $NOTES_FILE — fill in before running release-publish."
else
  echo ""
  echo "Release notes already exist at $NOTES_FILE — leaving untouched."
fi

# ── Checks ────────────────────────────────────────────────────────────────────

echo ""
echo "==> Release build"
swift build -c release 2>&1 | grep -v "Source files for target" || true
[ -x "$(swift build -c release --show-bin-path)/Backstamp" ] || { echo "Error: release build failed"; exit 1; }

echo ""
echo "==> Tests"
swift test

echo ""
echo "Pre-build checks passed for v$VERSION."
