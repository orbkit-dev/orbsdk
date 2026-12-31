#!/usr/bin/env python3
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
"""Write a function for every command of desktop OpenGL, which passes the call to Mesa (doc-44).

    gen.py --headers <directory with gl.h and glext.h> --out <file.c>
"""
import argparse
import pathlib
import re

PROTOTYPE = re.compile(r"^\s*GLAPI\s+([^;()]+?)\s*(?:GL)?APIENTRY\s+(gl\w+)\s*\(([^;]*?)\)\s*;", re.S | re.M)

HEAD = """/* Written by orbsdk's runtime/libgl/gen.py. */
#define GL_GLEXT_PROTOTYPES
#include <GL/gl.h>
#include <GL/glext.h>
#include "libgl.h"
"""

# Weak, because Mesa's libGLESv2.a has the names that OpenGL ES shares. Two threads may look a command up at the same
# time; both store the same pointer.
THUNK = """
__attribute__((weak)) {ret} APIENTRY
{name}({params})
{{
  static __typeof__({name}) *function;
  if(!function)
    function = (__typeof__({name}) *)orbsdk_gl_require("{name}");
  {give}function({args});
}}
"""


def argument(declaration):
    """The name that a parameter's declaration gives: `const GLfloat m[16]` is m."""
    return re.search(r"(\w+)\s*(?:\[[^\]]*\]\s*)?$", declaration).group(1)


def thunk(ret, name, params):
    params = " ".join(params.split())
    names = [] if params in ("", "void") else [argument(p) for p in params.split(",")]
    return THUNK.format(ret=ret, name=name, params=params or "void", args=", ".join(names),
                        give="" if ret == "void" else "return ")


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--headers", required=True, type=pathlib.Path)
    ap.add_argument("--out", required=True, type=pathlib.Path)
    args = ap.parse_args()
    commands = {}
    for header in ("gl.h", "glext.h"):
        for ret, name, params in PROTOTYPE.findall((args.headers / header).read_text(encoding="utf-8")):
            commands[name] = (ret, params)
    args.out.write_text(HEAD + "".join(thunk(commands[n][0], n, commands[n][1]) for n in sorted(commands)), encoding="utf-8")


if __name__ == "__main__":
    main()
