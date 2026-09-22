# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: BSD-2-Clause
"""A symbol's NID: the first 8 bytes of SHA-1(name + a fixed 16-byte suffix), read little-endian,
written as 11 characters of Sony's base64 alphabet. See doc-18."""

import hashlib
import struct

SUFFIX = bytes.fromhex("518D64A635DED8C1E6B039B1C3E55230")
ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+-"


def nid_value(name):
    return struct.unpack("<Q", hashlib.sha1(name.encode() + SUFFIX).digest()[:8])[0]


def encode(v):
    # Ten 6-bit digits from the top, then the low 4 bits shifted into an eleventh.
    return "".join(ALPHABET[(v >> (58 - 6 * i)) & 63] for i in range(10)) + ALPHABET[(v & 15) << 2]


def decode(s):
    if len(s) != 11:
        raise ValueError(f"not an 11-character NID: {s!r}")
    v = 0
    for c in s[:10]:
        v = (v << 6) | ALPHABET.index(c)
    return (v << 4) | (ALPHABET.index(s[10]) >> 2)


def nid(name):
    return encode(nid_value(name))
