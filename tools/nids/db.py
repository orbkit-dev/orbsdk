# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
"""Read and write nids/<module>.yaml.

The files are YAML whose scalars are written as JSON (YAML 1.2 is a superset of JSON), one symbol
per line, so this reader needs no YAML library and any YAML reader also accepts them:

    module: "libSceNet"
    <key>: <json>
    libraries:
    - library: "libSceNet"
      <key>: <json>
      symbols:
      - {"name": "sceNetAccept", "nid": "PIWqhn9oSxc", "type": "function", ...}
"""

import glob
import json
import os

MODULE_KEYS = ("module", "file", "variants", "firmware", "sdk_version", "version", "source")
LIBRARY_KEYS = ("file", "version", "exported", "named")
SYMBOL_KEYS = ("name", "nid", "type", "size", "args", "variadic", "args_from", "args_conflict", "sig")


def _j(v):
    return json.dumps(v, ensure_ascii=False)


def write(path, mod, header):
    with open(path, "w", encoding="utf-8") as f:
        for line in header:
            f.write(f"# {line}\n" if line else "#\n")
        for k in MODULE_KEYS:
            if k in mod:
                f.write(f"{k}: {_j(mod[k])}\n")
        f.write("libraries:\n")
        for lib in mod["libraries"]:
            f.write(f"- library: {_j(lib['library'])}\n")
            for k in LIBRARY_KEYS:
                if k in lib:
                    f.write(f"  {k}: {_j(lib[k])}\n")
            f.write("  symbols:\n")
            for s in lib["symbols"]:
                body = ", ".join(f"{_j(k)}: {_j(s[k])}" for k in SYMBOL_KEYS if k in s)
                f.write(f"  - {{{body}}}\n")


def read(path):
    mod, lib = {"libraries": []}, None
    with open(path, encoding="utf-8") as f:
        for n, raw in enumerate(f, 1):
            line = raw.rstrip("\n")
            if not line.strip() or line.lstrip().startswith("#"):
                continue
            try:
                if line.startswith("  - {"):
                    lib["symbols"].append(json.loads(line[4:]))
                elif line.startswith("- library: "):
                    lib = {"library": json.loads(line[len("- library: "):]), "symbols": []}
                    mod["libraries"].append(lib)
                elif line == "  symbols:":
                    pass
                elif line.startswith("  "):
                    k, v = line.strip().split(": ", 1)
                    lib[k] = json.loads(v)
                elif line == "libraries:":
                    pass
                else:
                    k, v = line.split(": ", 1)
                    mod[k] = json.loads(v)
            except (ValueError, TypeError, AttributeError) as e:
                raise ValueError(f"{path}:{n}: cannot read {line!r}: {e}") from None
    return mod


def needed_file(name, mod):
    """What DT_NEEDED calls a module in a PS5 image: its file, which is not always the module's name (doc-32)."""
    stem, ext = os.path.splitext(os.path.basename(mod.get("file", "")))
    return (stem if ext in (".sprx", ".prx") else name) + ".prx"


def read_all(directory):
    return {m["module"]: m for m in (read(p) for p in sorted(glob.glob(os.path.join(directory, "*.yaml"))))}
