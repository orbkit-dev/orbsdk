#!/usr/bin/env python3
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
#
# Generate ABI.md from orbis_abi.h. See ORB-3.
#
# The header is the source of truth and this is a view of it. Nothing is written here that is not
# in the header, so the document cannot drift from what the compiler checks — which is the entire
# reason the numbers live in a header and not in prose.
#
# Usage: gen-abi-md.py [--check]
#   --check  regenerate into memory and fail if ABI.md on disk differs
#
# Exit codes:  0 ok  ·  1 out of date  ·  2 usage
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
HEADER = HERE / "orbis_abi.h"
OUT = HERE / "ABI.md"

SECTION = re.compile(r"^/\* -+ (.+?)$")
ENUM_MEMBER = re.compile(r"^\s*(ORBIS_ABI_[A-Z0-9_]+)\s*=\s*([^,\s]+)\s*,?\s*(?:/\*\s*(.*?)\s*\*/)?")


def parse(text):
    """Yield (section, [(name, value, note), ...]) in file order."""
    section = None
    rows = []
    for line in text.splitlines():
        m = SECTION.match(line)
        if m:
            if section and rows:
                yield section, rows
            section, rows = m.group(1).strip(), []
            continue
        m = ENUM_MEMBER.match(line)
        if m and section:
            rows.append((m.group(1), m.group(2).strip(), (m.group(3) or "").strip()))
    if section and rows:
        yield section, rows


def render(text):
    out = [
        "# The PlayStation 4 ABI, as measured",
        "",
        "Generated from `orbis_abi.h` by `gen-abi-md.py`. **Do not edit.** Change the header; the",
        "header is what the compiler checks, and this file is a view of it.",
        "",
        "Every number here was measured on the console or read out of a disassembly. None of it is",
        "taken from a header that was already suspected of lying. The header carries the date and the",
        "method for each one; this table carries the values.",
        "",
    ]
    for section, rows in parse(text):
        if section.lower().startswith("header state"):
            continue  # transitional assertions about the current include path, not about the console
        out.append(f"## {section}")
        out.append("")
        out.append("| constant | value | |")
        out.append("|---|---|---|")
        for name, value, note in rows:
            v = value
            if v.startswith("0x"):
                try:
                    v = f"`{value}` ({int(value, 16)})"
                except ValueError:
                    v = f"`{value}`"
            else:
                v = f"`{value}`"
            out.append(f"| `{name}` | {v} | {note} |")
        out.append("")
    out.append("---")
    out.append("")
    out.append("Raw evidence — export tables and file listings — is in `measure/`.")
    out.append("")
    return "\n".join(out)


def main(argv):
    if len(argv) > 2 or (len(argv) == 2 and argv[1] != "--check"):
        print(__doc__ or "usage: gen-abi-md.py [--check]", file=sys.stderr)
        return 2
    text = HEADER.read_text()
    generated = render(text)
    if len(argv) == 2:
        current = OUT.read_text() if OUT.exists() else ""
        if current != generated:
            print(f"{OUT.name} is out of date; run {Path(__file__).name}", file=sys.stderr)
            return 1
        print(f"ok      {OUT.name} matches {HEADER.name}")
        return 0
    OUT.write_text(generated)
    print(f"ok      wrote {OUT.name} from {HEADER.name}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
