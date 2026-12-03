# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.
"""Tests of scripts/stats-key.py and of how build.sh and release.sh use it. The keys are made up."""
import os
import plistlib
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent.parent
SCRIPT = ROOT / "scripts" / "stats-key.py"
KEY = "A-EU-0000000000"
STALE = "A-EU-1111111111"


def make_plist(folder: Path, fmt=plistlib.FMT_XML, **more) -> Path:
    path = folder / "Info.plist"
    path.write_bytes(plistlib.dumps({"CFBundleName": "Stelix", "CFBundleVersion": "3", **more}, fmt=fmt))
    return path


def key_file(folder: Path, text: str) -> Path:
    path = folder / "key file.txt"
    path.write_text(text)
    return path


def run(*args) -> subprocess.CompletedProcess:
    return subprocess.run([sys.executable, "-I", "-B", str(SCRIPT), *map(str, args)], capture_output=True, text=True)


def read(path: Path) -> dict:
    return plistlib.loads(path.read_bytes())


def test_removes_a_stale_key(tmp_path):
    plist = make_plist(tmp_path, StelixStatsKey=STALE)
    assert run(plist).returncode == 0
    assert read(plist) == {"CFBundleName": "Stelix", "CFBundleVersion": "3"}


def test_without_a_key_leaves_the_plist_alone(tmp_path):
    plist = make_plist(tmp_path)
    before = plist.read_bytes()
    assert run(plist).returncode == 0
    assert plist.read_bytes() == before


@pytest.mark.parametrize("text", [KEY, KEY + "\n", "  " + KEY + " \r\n"])
def test_writes_the_key_from_the_file(tmp_path, text):
    plist = make_plist(tmp_path, StelixStatsKey=STALE)
    assert run(plist, "--from", key_file(tmp_path, text)).returncode == 0
    assert read(plist) == {"CFBundleName": "Stelix", "CFBundleVersion": "3", "StelixStatsKey": KEY}


@pytest.mark.parametrize("text", ["A-US-0000000000", "", "\n", "A-EU-", "A-EU-000 000", KEY + "\n" + STALE,
                                  "A-SH-0000000000", "$(KEY)"])
def test_refuses_anything_else_and_leaves_no_key(tmp_path, text):
    plist = make_plist(tmp_path, StelixStatsKey=STALE)
    assert run(plist, "--from", key_file(tmp_path, text)).returncode != 0
    assert "StelixStatsKey" not in read(plist)


def test_refuses_a_missing_file(tmp_path):
    plist = make_plist(tmp_path, StelixStatsKey=STALE)
    assert run(plist, "--from", tmp_path / "none.txt").returncode != 0
    assert "StelixStatsKey" not in read(plist)


def test_never_prints_the_key(tmp_path):
    plist = make_plist(tmp_path)
    for text in [KEY, "A-US-0000000000", "A-EU-0000000000 x"]:
        for args in [(plist, "--from", key_file(tmp_path, text)), (plist, "--check"), (plist,)]:
            result = run(*args)
            assert "0000000000" not in result.stdout + result.stderr


def test_check_tells_present_from_absent(tmp_path):
    assert run(make_plist(tmp_path, StelixStatsKey=KEY), "--check").returncode == 0
    assert run(make_plist(tmp_path), "--check").returncode == 1
    # Neither: a key the app ignores still ships, and a file that can't be read says nothing.
    assert run(make_plist(tmp_path, StelixStatsKey="A-US-0000000000"), "--check").returncode == 2
    (tmp_path / "Info.plist").write_text("not a plist")
    assert run(tmp_path / "Info.plist", "--check").returncode == 2
    assert run(tmp_path / "none.plist", "--check").returncode == 2


def test_check_changes_nothing(tmp_path):
    plist = make_plist(tmp_path, StelixStatsKey=KEY)
    before = plist.read_bytes()
    run(plist, "--check")
    assert plist.read_bytes() == before


def test_keeps_a_binary_plist_binary(tmp_path):
    plist = make_plist(tmp_path, fmt=plistlib.FMT_BINARY)
    assert run(plist, "--from", key_file(tmp_path, KEY)).returncode == 0
    assert plist.read_bytes().startswith(b"bplist00")
    assert read(plist)["StelixStatsKey"] == KEY


# A build is incremental, and can stop half way: the Info.plist of a release, with its key, can still be there.
def test_every_build_takes_the_key_away_first_and_before_signing():
    lines = (ROOT / "scripts" / "build.sh").read_text().splitlines()
    removals = [i for i, line in enumerate(lines)
                if "stats-key.py" in line and "--from" not in line and not line.startswith(" ")]
    building = next(i for i, line in enumerate(lines) if line.startswith("xcodebuild"))
    signing = next(i for i, line in enumerate(lines) if line.startswith("codesign --force"))
    assert removals[0] < building < removals[-1] < signing


def test_a_build_that_installs_refuses_a_key():
    result = subprocess.run([str(ROOT / "scripts" / "build.sh")], capture_output=True, text=True,
                            env={**os.environ, "STELIX_STATS_KEY_FILE": "/nowhere", "PATH": "/usr/bin:/bin"})
    assert result.returncode == 64
    assert "STELIX_STATS_KEY_FILE" in result.stderr


def test_the_fake_update_loses_the_key():
    lines = (ROOT / "scripts" / "update-test-feed.sh").read_text().splitlines()
    key = next(i for i, line in enumerate(lines) if "stats-key.py" in line)
    signing = next(i for i, line in enumerate(lines) if line.strip().startswith("codesign --force"))
    assert key < signing


def make_release(folder: Path) -> Path:
    """release.sh in a repository of its own, with a build.sh that only says what it was given."""
    (folder / "scripts").mkdir(parents=True)
    (folder / "App" / "Resources").mkdir(parents=True)
    for name in ["release.sh", "stats-key.py"]:
        shutil.copy(ROOT / "scripts" / name, folder / "scripts" / name)
    build = folder / "scripts" / "build.sh"
    build.write_text('#!/bin/bash\necho "BUILD ${STELIX_STATS_KEY_FILE-none}"\n'
                     'mkdir -p build/Build/Products/Release/Stelix.app/Contents\nexit 42\n')
    build.chmod(0o755)
    (folder / "App" / "Resources" / "Info.plist").write_bytes(
        plistlib.dumps({"CFBundleShortVersionString": "9.9.9", "CFBundleVersion": "1"}))
    (folder / ".gitignore").write_text("release/\nbuild/\n")
    plain = {**os.environ, "GIT_CONFIG_GLOBAL": "/dev/null"}
    git = ["git", "-C", str(folder), "-c", "user.name=x", "-c", "user.email=x@example.com"]
    subprocess.run([*git, "init", "-q"], check=True, env=plain)
    subprocess.run([*git, "add", "."], check=True, env=plain)
    subprocess.run([*git, "commit", "-qm", "x"], check=True, env=plain)
    return folder


def release(folder: Path, *args) -> subprocess.CompletedProcess:
    return subprocess.run([str(folder / "scripts" / "release.sh"), "9.9.9", *args], capture_output=True, text=True,
                          env={**os.environ, "STELIX_STATS_KEY_FILE": "/inherited"})


def test_a_release_without_the_key_stops_before_building(tmp_path):
    result = release(make_release(tmp_path / "repo"))
    assert result.returncode not in (0, 42)
    assert "BUILD" not in result.stdout
    assert "--no-stats" in result.stderr


def test_a_release_with_a_wrong_key_stops_before_building(tmp_path):
    repo = make_release(tmp_path / "repo")
    (repo / "release").mkdir()
    (repo / "release" / "stats-key.txt").write_text("A-US-0000000000\n")
    result = release(repo)
    assert "BUILD" not in result.stdout
    assert result.returncode not in (0, 42)
    assert "0000000000" not in result.stdout + result.stderr


def test_a_release_gives_the_build_the_file_and_not_the_key(tmp_path):
    repo = make_release(tmp_path / "repo")
    (repo / "release").mkdir()
    (repo / "release" / "stats-key.txt").write_text(KEY + "\n")
    result = release(repo)
    assert result.returncode == 42
    assert "BUILD " in result.stdout and result.stdout.strip().endswith("release/stats-key.txt")
    assert KEY not in result.stdout + result.stderr


def test_a_release_without_statistics_ignores_the_key(tmp_path):
    repo = make_release(tmp_path / "repo")
    (repo / "release").mkdir()
    (repo / "release" / "stats-key.txt").write_text(KEY + "\n")
    assert "BUILD none" in release(repo, "--no-stats").stdout


# The app stays in the build folder, where local tests launch it: not with the key.
def test_a_release_leaves_no_app_with_the_key_behind(tmp_path):
    repo = make_release(tmp_path / "repo")
    (repo / "release").mkdir()
    (repo / "release" / "stats-key.txt").write_text(KEY + "\n")
    assert release(repo).returncode == 42
    assert not (repo / "build" / "Build" / "Products" / "Release" / "Stelix.app").exists()
