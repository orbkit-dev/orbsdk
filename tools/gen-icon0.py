#!/usr/bin/env python3
# Copyright (c) 2026 Mikołaj Mikołajczyk
# SPDX-License-Identifier: MIT
"""Generate the 512x512 sce_sys/icon0.png a PS4 package shows on the home menu.

    tools/gen-icon0.py --out <path> [--title-id TMPS10000]
    tools/gen-icon0.py --out <path> --source <title.png>

The title id seeds the tile's colour through crc32, so two ids give two different icons; the
default is TMPS10000. ⚠ --source HAS NO CALLER IN THIS TREE: cmake/orbsdk/package.cmake either
takes a ready-made PNG through orbis_create_pkg(ICON ...), which never runs this script, or calls
it with --out and --title-id only, and no CMakeLists.txt passes ICON. Roughly half this file is
therefore unreachable; ORB-64 recorded it rather than deleting it, because a port that ships its
own artwork is the case it was written for.

Standard library only, so a package build needs nothing beyond python3. Without --source the icon is
a two-tone tile whose hue comes from the title id. With --source the title's own PNG (8-bit,
non-interlaced) is composited onto white, because the console shows a PNG with alpha as a blank tile.
See doc-12.
"""

from __future__ import annotations

import argparse
import struct
import sys
import zlib

SIZE = 512


def _hue_from(title_id: str) -> tuple[int, int, int]:
    h = zlib.crc32(title_id.encode("ascii")) & 0xFFFFFF
    r = 40 + (h & 0x7F)
    g = 40 + ((h >> 8) & 0x7F)
    b = 60 + ((h >> 16) & 0x7F)
    return r, g, b


def _pixels(title_id: str) -> bytearray:
    br, bg, bb = _hue_from(title_id)
    rows = bytearray()
    for y in range(SIZE):
        rows.append(0)  # PNG filter type 0 (None) for this scanline
        # vertical gradient, darker at the bottom
        f = 1.0 - 0.45 * (y / (SIZE - 1))
        base = (int(br * f), int(bg * f), int(bb * f))
        for x in range(SIZE):
            # centred wordmark block: a "T" bar plus stem
            in_bar = 96 <= y < 160 and 96 <= x < 416
            in_stem = 160 <= y < 416 and 224 <= x < 288
            if in_bar or in_stem:
                rows += bytes((235, 235, 240))
            else:
                rows += bytes(base)
    return rows


def _paeth(a: int, b: int, c: int) -> int:
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    return b if pb <= pc else c


def _unfilter(raw: bytes, width: int, height: int, bpp: int) -> bytearray:
    """PNG scanline filters 0-4, in place, one row at a time (RFC-free, spec 9.2)."""
    stride = width * bpp
    out = bytearray(stride * height)
    pos = 0
    for y in range(height):
        ft = raw[pos]
        pos += 1
        row = bytearray(raw[pos:pos + stride])
        pos += stride
        prev = out[(y - 1) * stride:y * stride] if y else bytearray(stride)
        if ft == 1:
            for i in range(bpp, stride):
                row[i] = (row[i] + row[i - bpp]) & 0xFF
        elif ft == 2:
            for i in range(stride):
                row[i] = (row[i] + prev[i]) & 0xFF
        elif ft == 3:
            for i in range(stride):
                left = row[i - bpp] if i >= bpp else 0
                row[i] = (row[i] + ((left + prev[i]) >> 1)) & 0xFF
        elif ft == 4:
            for i in range(stride):
                left = row[i - bpp] if i >= bpp else 0
                upleft = prev[i - bpp] if i >= bpp else 0
                row[i] = (row[i] + _paeth(left, prev[i], upleft)) & 0xFF
        elif ft != 0:
            raise ValueError("unknown PNG filter type %d on row %d" % (ft, y))
        out[y * stride:(y + 1) * stride] = row
    return out


def _decode_png(path: str) -> tuple[int, int, bytearray]:
    """-> (width, height, RGB bytes), alpha composited onto white."""
    data = open(path, "rb").read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("not a PNG")
    pos, idat, plte, trns = 8, bytearray(), b"", b""
    width = height = depth = ctype = interlace = 0
    while pos < len(data):
        (length,) = struct.unpack(">I", data[pos:pos + 4])
        tag = data[pos + 4:pos + 8]
        body = data[pos + 8:pos + 8 + length]
        if tag == b"IHDR":
            width, height, depth, ctype, _, _, interlace = struct.unpack(">IIBBBBB", body[:13])
        elif tag == b"PLTE":
            plte = body
        elif tag == b"tRNS":
            trns = body
        elif tag == b"IDAT":
            idat += body
        elif tag == b"IEND":
            break
        pos += 12 + length
    if depth != 8:
        raise ValueError("only 8-bit samples are supported, this is %d-bit" % depth)
    if interlace:
        raise ValueError("interlaced (Adam7) PNG is not supported")
    channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}.get(ctype)
    if channels is None:
        raise ValueError("unsupported PNG colour type %d" % ctype)
    raw = _unfilter(zlib.decompress(bytes(idat)), width, height, channels)

    rgb = bytearray(width * height * 3)
    for i in range(width * height):
        src = i * channels
        if ctype == 3:
            idx = raw[src]
            r, g, b = plte[idx * 3], plte[idx * 3 + 1], plte[idx * 3 + 2]
            a = trns[idx] if idx < len(trns) else 255
        elif ctype in (0, 4):
            r = g = b = raw[src]
            a = raw[src + 1] if ctype == 4 else 255
        else:
            r, g, b = raw[src], raw[src + 1], raw[src + 2]
            a = raw[src + 3] if ctype == 6 else 255
        if a != 255:
            # onto WHITE, which is what the ImageMagick line this replaces did
            # (-background white -alpha remove): the console draws the icon on a
            # light tile and a transparent pixel left black reads as a hole.
            r = (r * a + 255 * (255 - a)) // 255
            g = (g * a + 255 * (255 - a)) // 255
            b = (b * a + 255 * (255 - a)) // 255
        rgb[i * 3:i * 3 + 3] = bytes((r, g, b))
    return width, height, rgb


def _resize_nearest(src: bytearray, sw: int, sh: int, dw: int, dh: int) -> bytearray:
    """Nearest neighbour, and that is a deliberate limit: every icon here is
    already 512x512, so this runs only when somebody points --source at something
    else, and a slightly hard-edged icon beats no icon and beats a dependency."""
    if (sw, sh) == (dw, dh):
        return src
    out = bytearray(dw * dh * 3)
    for y in range(dh):
        syo = (y * sh // dh) * sw
        for x in range(dw):
            s = (syo + (x * sw // dw)) * 3
            d = (y * dw + x) * 3
            out[d:d + 3] = src[s:s + 3]
    return out


def _rows_to_idat(rgb: bytearray, width: int, height: int) -> bytes:
    """Filter type 0 on every row - the tile writer above does the same, and an
    icon is written once per build, so the smaller file is not worth the code."""
    stride = width * 3
    raw = bytearray()
    for y in range(height):
        raw.append(0)
        raw += rgb[y * stride:(y + 1) * stride]
    return zlib.compress(bytes(raw), 9)


def _chunk(tag: bytes, data: bytes) -> bytes:
    return (
        struct.pack(">I", len(data))
        + tag
        + data
        + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    )


def write_png(path: str, title_id: str) -> None:
    ihdr = struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0)  # 8-bit truecolour
    png = b"\x89PNG\r\n\x1a\n"
    png += _chunk(b"IHDR", ihdr)
    png += _chunk(b"IDAT", zlib.compress(bytes(_pixels(title_id)), 9))
    png += _chunk(b"IEND", b"")
    with open(path, "wb") as fh:
        fh.write(png)


def write_png_from(path: str, source: str) -> None:
    w, h, rgb = _decode_png(source)
    rgb = _resize_nearest(rgb, w, h, SIZE, SIZE)
    png = b"\x89PNG\r\n\x1a\n"
    png += _chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0))
    png += _chunk(b"IDAT", _rows_to_idat(rgb, SIZE, SIZE))
    png += _chunk(b"IEND", b"")
    with open(path, "wb") as fh:
        fh.write(png)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--out", required=True, help="output png path")
    ap.add_argument("--title-id", default="TMPS10000", help="title id, seeds the tile colour")
    ap.add_argument("--source", help="the title's own PNG; without it, the generated tile")
    args = ap.parse_args()
    if args.source:
        try:
            write_png_from(args.out, args.source)
            return
        except (OSError, ValueError, zlib.error) as err:
            # ⚠ NAMED, NOT SWALLOWED. The build that lost sonic3air's icon printed
            # nothing a reader would stop on. A fallback that cannot be seen in a
            # build log is how the wrong bytes ship.
            print("gen-icon0: %s: %s - falling back to the generated tile" % (args.source, err),
                  file=sys.stderr)
    write_png(args.out, args.title_id)


if __name__ == "__main__":
    main()
