#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.
"""The key of the statistics in the app's Info.plist (StelixStatsKey). Only release.sh puts one there:
an app without it asks for no consent and sends nothing. The key itself is never printed.

Usage: scripts/stats-key.py <Info.plist>                removes it
       scripts/stats-key.py <Info.plist> --from <file>  removes it, then puts the one in <file>
       scripts/stats-key.py <Info.plist> --check        exits with 0 if there is one, 1 if there
                                                is none, 2 for anything else
       scripts/stats-key.py --check-file <file>         exits with 1 if <file> has no valid one
"""
import plistlib
import re
import sys
from pathlib import Path

NAME = "StelixStatsKey"
# As StatsKey in StelixCore: an app in the European region.
VALID = re.compile(r"A-EU-[0-9A-Za-z]{4,32}")


def valid(text) -> bool:
    return isinstance(text, str) and VALID.fullmatch(text) is not None


def key_in(file: str) -> str:
    try:
        text = Path(file).read_text(encoding="utf-8").strip()
    except (OSError, UnicodeDecodeError):
        sys.exit(f"stats-key: can't read {file}")
    if not valid(text):
        sys.exit(f"stats-key: {file} does not hold the key of an app in Aptabase's European region")
    return text


def main(args: list) -> None:
    if len(args) == 2 and args[0] == "--check-file":
        key_in(args[1])
        return
    if not (len(args) == 1 or args[1:] == ["--check"] or len(args) == 3 and args[1] == "--from"):
        sys.exit(__doc__)
    path = Path(args[0])
    check = args[1:] == ["--check"]
    try:
        data = path.read_bytes()
        plist = plistlib.loads(data)
    except Exception:
        print(f"stats-key: can't read {path}", file=sys.stderr)
        sys.exit(2)
    if check:
        sys.exit(1 if NAME not in plist else 0 if valid(plist[NAME]) else 2)

    def write() -> None:
        fmt = plistlib.FMT_BINARY if data.startswith(b"bplist") else plistlib.FMT_XML
        path.write_bytes(plistlib.dumps(plist, fmt=fmt, sort_keys=False))

    if plist.pop(NAME, None) is not None:
        write()
    if len(args) == 3:
        plist[NAME] = key_in(args[2])
        write()


if __name__ == "__main__":
    main(sys.argv[1:])
