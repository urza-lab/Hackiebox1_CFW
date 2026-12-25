#!/usr/bin/env python3
"""A content file with one chapter, as teddyCloud streams are, from one with several.
SPDX-License-Identifier: GPL-3.0-or-later
usage: onechapter.py <in> <out>"""
import sys


def varint(d, i):
    v = s = 0
    while True:
        b = d[i]
        v |= (b & 0x7F) << s
        i, s = i + 1, s + 7
        if not b & 0x80:
            return v, i


data = open(sys.argv[1], "rb").read()
n = int.from_bytes(data[:4], "big")
msg, out, i = data[4:4 + n], b"", 0
while i < n:
    start = i
    key, i = varint(msg, i)
    if key & 7 == 2:
        length, i = varint(msg, i)
        i += length
    else:
        _, i = varint(msg, i)
    if key >> 3 in (1, 2, 3):
        out += msg[start:i]
out += b"\x22\x01\x00"
fill = n - len(out) - 3
out += b"\x2a" + bytes([fill & 0x7F | 0x80, fill >> 7]) + bytes(fill)
assert len(out) == n
open(sys.argv[2], "wb").write(data[:4] + out + data[4 + n:])
