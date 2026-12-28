#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""GPT disk with the first two partitions of what Apple's installer makes: p1 iBootSystemContainer, p2 the main APFS container.

gpt.py ISC.img MAIN.img OUT.img     (copies are reflinks where the filesystem can)
"""
import os
import struct
import sys
import uuid
import zlib

ISC = uuid.UUID("69646961-6700-11AA-AA11-00306543ECAC")
APFS = uuid.UUID("7C3457EF-0000-11AA-AA11-00306543ECAC")


def main():
    isc, main_, out = sys.argv[1:]
    parts = [(ISC, "iBootSystemContainer", isc), (APFS, "Container", main_)]
    lba, ents, spans = 40, b"", []
    for typ, name, src in parts:
        n = os.path.getsize(src)
        assert n % 4096 == 0
        ents += typ.bytes_le + uuid.uuid4().bytes_le + struct.pack("<QQQ", lba, lba + n // 512 - 1, 0) + \
            name.encode("utf-16-le").ljust(72, b"\0")
        spans.append((src, n, lba * 512))
        lba += n // 512
    ents = ents.ljust(128 * 128, b"\0")
    total = lba + 40
    disk = uuid.uuid4().bytes_le

    def hdr(cur, bak, elba):
        h = bytearray(struct.pack("<8sIIIIQQQQ16sQIII", b"EFI PART", 0x10000, 92, 0, 0, cur, bak, 40, total - 34,
                                  disk, elba, 128, 128, zlib.crc32(ents)))
        struct.pack_into("<I", h, 16, zlib.crc32(h))
        return bytes(h).ljust(512, b"\0")
    mbr = bytearray(512)
    mbr[446:462] = b"\0\0\2\0\xee\xff\xff\xff" + struct.pack("<II", 1, min(total - 1, 0xFFFFFFFF))
    mbr[510:] = b"\x55\xaa"
    fd = os.open(out, os.O_RDWR | os.O_CREAT | os.O_EXCL, 0o644)
    os.ftruncate(fd, total * 512)
    os.pwrite(fd, bytes(mbr) + hdr(1, total - 1, 2) + ents, 0)
    os.pwrite(fd, ents + hdr(total - 1, 1, total - 33), (total - 33) * 512)
    for src, n, dst in spans:
        s = os.open(src, os.O_RDONLY)
        done = 0
        while done < n:
            c = os.copy_file_range(s, fd, n - done, done, dst + done)
            if not c:
                raise IOError(f"{src}: short copy")
            done += c
        os.close(s)
    os.fsync(fd)
    print(f"{out}: {total} sectors", [(s[0], s[2] // 512) for s in spans])


if __name__ == "__main__":
    main()
