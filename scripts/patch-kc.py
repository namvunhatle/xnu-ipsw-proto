#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""patch-kc.py KC OUT: xnulinux's kernel collection with real-time memory (VM_WIMG_RT) mapped as write-combined memory is.

XNU gives it memory attribute index 7, which is unused in Linux's MAIR_EL1 and so means device memory: an unaligned access
to it is a bus error, and Metal's drawables are such memory (docs/findings.md). Apple's own kernel for virtual machines has
CACHE_ATTRINDX_RT = CACHE_ATTRINDX_WRITECOMB. This changes one branch in wimg_to_pte: for the kernel's own memory the RT case
goes on where the WCOMB case makes its index. It only knows the kernel of xnulinux's kit e1aacf6 and refuses any other.
"""
import struct
import sys

WCOMB = bytes.fromhex("006000d1" "1c000014")            # sub x0, x0, #0x18; b out
RT_END = bytes.fromhex("1f0109eb" "63020054")           # cmp x8, x9; b.lo out (x0: index 7)
RT_NEW = bytes.fromhex("1f0109eb" "c3feff54")           # cmp x8, x9; b.lo WCOMB
START = bytes.fromhex("7f2303d5" "fd7bbfa9" "fd030091" "e80300aa" "800380d2" "000ce0f2" "081d0012" "1f590071")
WCOMB_AT, RT_AT = 0xec, 0x110


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    data = bytearray(open(sys.argv[1], "rb").read())
    at = data.find(START)
    if at < 0 or data.find(START, at + 1) >= 0:
        sys.exit("wimg_to_pte not found, or more than once: another kernel?")
    if data[at + WCOMB_AT:at + WCOMB_AT + 8] != WCOMB:
        sys.exit("wimg_to_pte is not the one this script knows")
    end = data[at + RT_AT:at + RT_AT + 8]
    if end == RT_NEW:
        sys.exit("already patched")
    if end != RT_END:
        sys.exit("wimg_to_pte is not the one this script knows")
    target = RT_AT + 4 + ((struct.unpack("<i", RT_NEW[4:])[0] >> 5 & 0x7ffff) - 0x80000) * 4
    assert target == WCOMB_AT
    data[at + RT_AT:at + RT_AT + 8] = RT_NEW
    with open(sys.argv[2], "wb") as f:
        f.write(data)
    print(f"wimg_to_pte at {at:#x}: patched")


main()
