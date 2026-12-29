#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.
# The welcome window's pictures are all there, in both languages, at the size the slides expect:
# with one missing the slide would show its text alone. Called by lint-ui.sh.
# Usage: scripts/check-welcome.sh [folder]
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FOLDER="${1:-$ROOT/App/Resources/Welcome}"
FAIL=0
fail() { echo "check-welcome: $1" >&2; FAIL=1; }

# Name, width and height in points (as in App/Views/Welcome): the files are @2x.
PICTURES="live 406 774
studio-empty 406 915
studio-rows 350 401
controls-base 328 283
controls-transposed 328 283
controls-tuned 328 283
controls-slow 328 283
controls-sound 328 283
original 406 296"

while read -r name width height; do
  for lang in it en; do
    file="$FOLDER/welcome-$name-$lang@2x.png"
    if [ ! -f "$file" ]; then
      fail "missing $(basename "$file")"
      continue
    fi
    size=$(sips -g pixelWidth -g pixelHeight "$file" 2>/dev/null | awk '/pixel/ { printf "%s ", $2 }')
    [ "$size" = "$((width * 2)) $((height * 2)) " ] \
      || fail "$(basename "$file") is ${size:-unreadable }pixels, not $((width * 2)) $((height * 2))"
  done
done <<< "$PICTURES"

[ $FAIL -eq 0 ] && echo "check-welcome: ok"
exit $FAIL
