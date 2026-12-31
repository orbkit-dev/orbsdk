#!/usr/bin/env python3
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
"""Write a function for every Vulkan command, which passes the call to the driver linked into the program (doc-12).

    gen.py --header <vulkan_core.h of the driver> --out <file.c>
"""
import argparse
import re

# In vkloader.c.
HAND_WRITTEN = {
    "vkCreateInstance",
    "vkDestroyInstance",
    "vkEnumerateInstanceExtensionProperties",
    "vkEnumerateInstanceLayerProperties",
    "vkGetInstanceProcAddr",
}

PROTOTYPE = re.compile(r"VKAPI_ATTR\s+(.+?)\s+VKAPI_CALL\s+(vk\w+)\s*\(([^;]*?)\)\s*;", re.S)

# Weak, so that a program which has its own version of a command keeps it. Two threads may look a command up at the
# same time; both store the same pointer.
THUNK = """
__attribute__((weak)) VKAPI_ATTR {ret} VKAPI_CALL
{name}({params})
{{
  static PFN_{name} pfn;
  if(pfn == NULL)
    pfn = (PFN_{name})vkl_require("{name}");
  {give}pfn({args});
}}
"""


def argument(declaration):
    """The name that a parameter's declaration gives: `const float blendConstants[4]` is blendConstants."""
    return re.search(r"(\w+)\s*(?:\[[^\]]*\]\s*)?$", declaration).group(1)


def thunk(ret, name, params):
    # No command takes a function as a declaration with parentheses, so a comma always ends a parameter.
    params = " ".join(params.split())
    names = [] if params in ("", "void") else [argument(p) for p in params.split(",")]
    return THUNK.format(ret=ret, name=name, params=params or "void", args=", ".join(names),
                        give="" if ret == "void" else "return ")


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--header", required=True)
    ap.add_argument("--out", required=True)
    args = ap.parse_args()
    with open(args.header, encoding="utf-8") as f:
        commands = {name: (ret, params) for ret, name, params in PROTOTYPE.findall(f.read())}
    with open(args.out, "w", encoding="utf-8") as f:
        f.write('/* Written by orbsdk\'s runtime/vkloader/gen.py. */\n#include "vkloader.h"\n')
        for name in sorted(commands.keys() - HAND_WRITTEN):
            ret, params = commands[name]
            f.write(thunk(ret, name, params))


if __name__ == "__main__":
    main()
