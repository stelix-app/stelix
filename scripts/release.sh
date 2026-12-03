#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.
# Builds a release DMG: release/Stelix.dmg (Stelix.app, an Applications link and a window that says to
# drag one onto the other: see scripts/make-dmg.sh), checked with scripts/check-dmg.sh.
# The file name has no version, so
# https://github.com/stelix-app/stelix/releases/latest/download/Stelix.dmg always points to the latest.
# Usage: scripts/release.sh <version> [--no-stats]    e.g. scripts/release.sh 1.0.0
# Requires: CFBundleShortVersionString == <version> and a clean working tree, and the key of the
# statistics in release/stats-key.txt. With --no-stats the app has no statistics and asks no consent.
# Next to it, release/Stelix-<version>-lgpl-sources.tar.gz: the source of the LGPL libraries in the app.
# It only builds them locally; uploading both is a manual step.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="${1:-}"
STATS="${2:-}"
[ -n "$VERSION" ] && [ $# -le 2 ] && { [ -z "$STATS" ] || [ "$STATS" = --no-stats ]; } \
  || { echo "Usage: scripts/release.sh <version> [--no-stats]" >&2; exit 64; }

PLIST="$ROOT/App/Resources/Info.plist"
PLIST_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")"
BUILD_NUMBER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST")"
[ "$PLIST_VERSION" = "$VERSION" ] || {
  echo "Error: Info.plist says $PLIST_VERSION, not $VERSION" >&2
  exit 1
}
[ -z "$(git status --porcelain)" ] || {
  echo "Error: the working tree is not clean; commit or stash first" >&2
  git status --short >&2
  exit 1
}

# Whoever opens the welcome window without the consent is not asked later: no release without the key by mistake.
unset STELIX_STATS_KEY_FILE
if [ -z "$STATS" ]; then
  KEY_FILE="$ROOT/release/stats-key.txt"
  /usr/bin/python3 -I -B "$ROOT/scripts/stats-key.py" --check-file "$KEY_FILE" || {
    echo "Error: no key for the statistics; with --no-stats the app has none" >&2
    exit 1
  }
  export STELIX_STATS_KEY_FILE="$KEY_FILE"
fi

APP="$ROOT/build/Build/Products/Release/Stelix.app"
# Local tests launch the app of the build folder: the one with the key is only in the DMG.
trap 'rm -rf "$APP"' EXIT
"$ROOT/scripts/build.sh" --no-install

CHECK=0
/usr/bin/python3 -I -B "$ROOT/scripts/stats-key.py" "$APP/Contents/Info.plist" --check || CHECK=$?
case "$CHECK" in
  0) HAS_STATS=on ;;
  1) HAS_STATS=off ;;
  *) echo "Error: the key of the statistics in the app is not valid" >&2; exit 1 ;;
esac
WANTED=on
[ -z "$STATS" ] || WANTED=off
[ "$HAS_STATS" = "$WANTED" ] || { echo "Error: statistics are $HAS_STATS in the app, not $WANTED" >&2; exit 1; }
codesign --verify --strict --deep "$APP"

# Model weights never ship with the app.
WEIGHTS="$(find "$APP" \( -name '*.safetensors' -o -name '*.ckpt' -o -name '*.th' \
  -o -name '*.pt' -o -name '*.pth' -o -name '*.onnx' \) -print)"
[ -z "$WEIGHTS" ] || { echo "Error: model weights inside the app:" >&2; echo "$WEIGHTS" >&2; exit 1; }

RELEASE="$ROOT/release"
DMG="$RELEASE/Stelix.dmg"
mkdir -p "$RELEASE"
"$ROOT/scripts/make-dmg.sh" "$APP" "Stelix $VERSION" "$DMG"
hdiutil verify "$DMG"
# The DMG as uploaded must pass the check every installed Stelix runs before opening an update.
DESIGNATED="$(codesign -d -r- "$APP" 2>&1 | sed -n 's/^designated => //p')"
[ -n "$DESIGNATED" ] || { echo "Error: no designated requirement for $APP" >&2; exit 77; }
"$ROOT/scripts/check-dmg.sh" "$DMG" "$VERSION" "$DESIGNATED"

BYTES="$(stat -f %z "$DMG")"
LIMIT=$((2 * 1024 * 1024 * 1024))
[ "$BYTES" -lt "$LIMIT" ] || { echo "Error: $DMG is $BYTES bytes, over the 2 GB release limit" >&2; exit 1; }

# The LGPL asks for the source of LAME and libsoxr to be offered from the same place as the app:
# this archive is published next to the DMG.
LGPL="$RELEASE/Stelix-$VERSION-lgpl-sources.tar.gz"
"$ROOT/sidecar/dist/python/bin/python3" -I -B "$ROOT/scripts/third-party-notices.py" --lgpl-sources "$LGPL"

LEAF="$(codesign -d -r- "$APP" 2>&1 | grep -o 'certificate leaf = H"[0-9a-f]*"' || true)"
[ -n "$LEAF" ] || { echo "Error: no certificate leaf hash in the designated requirement" >&2; exit 77; }

echo
echo "Stelix $VERSION (build $BUILD_NUMBER)"
echo "Statistics: $HAS_STATS"
echo "DMG:     ${DMG#"$ROOT"/}"
echo "Size:    $BYTES bytes ($(du -h "$DMG" | cut -f1))"
echo "SHA-256: $(shasum -a 256 "$DMG" | cut -d' ' -f1)"
echo "LGPL sources: ${LGPL#"$ROOT"/}"
echo "SHA-256: $(shasum -a 256 "$LGPL" | cut -d' ' -f1)"
echo "Signing: $LEAF"
echo "         (must be the same in every release, or users grant the audio permission again)"
