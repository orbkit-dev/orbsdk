#!/usr/bin/env python3
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
"""The list of libretro cores, read from the recipes in cores/. doc-43.

  ports/libretro-cores/cores.py            the list as JSON
  ports/libretro-cores/cores.py --check    every recipe has a source, a full commit and a licence
  ports/libretro-cores/cores.py --newer    the cores whose source has a newer commit

Exit codes: 0 ok, 1 a recipe is wrong, 2 usage, 4 a source does not answer
"""
import json
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
LICENCES = {"GPL-2.0", "GPL-3.0", "LGPL-2.1", "MIT", "BSD-3-Clause", "Zlib", "Unlicense",
            "LicenseRef-non-commercial", "LicenseRef-unclear"}


def cores():
    for path in sorted((HERE / "cores").iterdir()):
        fields = dict(re.findall(r"^(\w+):[ \t]*(.*)$", path.read_text(), re.M))
        licence = fields.get("licence", "")
        yield {"core": path.name, "source": fields.get("upstream", "").removesuffix(".git"),
               "commit": fields.get("ref", ""), "licence": licence,
               "commercial_use": licence not in ("LicenseRef-non-commercial", "LicenseRef-unclear"),
               "publish": fields.get("publish") != "no",
               "patches": sorted(p.name for p in (HERE / "patches" / path.name).glob("*.patch"))}


def recipe_commit():
    """The commit of orbsdk that has these recipes, or None while they differ from it."""
    git = ["git", "-C", str(HERE)]
    if subprocess.run(git + ["status", "--porcelain", "."], capture_output=True, text=True, check=True).stdout:
        return None
    return subprocess.run(git + ["rev-parse", "HEAD"], capture_output=True, text=True, check=True).stdout.strip()


def check(listed):
    bad = 0
    for c in listed:
        wrong = [what for what, ok in (
            ("no source on https", c["source"].startswith("https://")),
            ("no full commit", re.fullmatch(r"[0-9a-f]{40}", c["commit"])),
            (f"licence {c['licence'] or 'missing'}", c["licence"] in LICENCES)) if not ok]
        if wrong:
            bad = 1
            print(f"FAILED   {c['core']}: {', '.join(wrong)}")
    print(f"{len(listed)} cores" + ("" if bad else ", each with a source, a commit and a licence"))
    return bad if listed else 1


def newest(core):
    run = subprocess.run(["git", "ls-remote", core["source"], "HEAD"], capture_output=True, text=True, timeout=60,
                         env={"PATH": "/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin", "GIT_TERMINAL_PROMPT": "0"})
    return run.stdout.split()[0] if run.returncode == 0 and run.stdout else None


def newer(listed):
    silent = 0
    with ThreadPoolExecutor(8) as pool:
        for c, tip in zip(listed, pool.map(newest, listed)):
            if tip is None:
                silent = 4
                print(f"no answer  {c['core']}: {c['source']}")
            elif tip != c["commit"]:
                print(f"newer      {c['core']:20} {c['commit'][:7]} -> {tip[:7]}  {c['source']}/compare/{c['commit'][:12]}...{tip[:12]}")
    return silent


def main(args):
    listed = list(cores())
    if not args:
        commit = recipe_commit()
        print(json.dumps([{**c, "recipe_commit": commit} for c in listed], indent=1))
        return 0
    if args == ["--check"]:
        return check(listed)
    if args == ["--newer"]:
        return newer(listed)
    print(__doc__, file=sys.stderr)
    return 2


sys.exit(main(sys.argv[1:]))
