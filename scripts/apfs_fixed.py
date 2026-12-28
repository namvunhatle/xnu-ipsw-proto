# SPDX-License-Identifier: AGPL-3.0-or-later
# _read is a changed version of dissect.apfs 1.1's FileStream._read (Fox-IT, part of NCC Group; AGPL-3.0-or-later;
# https://github.com/fox-it/dissect.apfs), modified 2026-12.
"""dissect.apfs with FileStream._read fixed, and LZBITMAP through zbm_helper ($ZBM_HELPER).

Upstream advances by min(extent_length, length) even when a read starts inside an extent and runs past its end: the
bytes returned are fewer than that, so data is silently dropped. Import this instead of dissect.apfs.
"""
import os
import struct
import subprocess

from dissect.apfs import APFS  # noqa: F401
from dissect.apfs import stream as _stream
from dissect.apfs.exception import Error
import dissect.util.compression.lzbitmap as _lzb


def _read(self, offset, length):
    if self.volume.is_encrypted:
        raise Error("encrypted volumes are not handled here")
    bs = self.align
    out = []
    while length > 0:
        logical, phys, elen, _ = self._lookup(offset)
        skip = offset - logical
        if skip >= elen:
            raise Error(f"no extent covers offset {offset} of {self.oid}")
        n = min(elen - skip, length)
        first, last = skip // bs, (skip + n + bs - 1) // bs
        # phys 0 is a hole
        blk = bytes((last - first) * bs) if phys == 0 else self.volume.container._read_block(phys + first, last - first)
        piece = blk[skip - first * bs:][:n]
        if len(piece) != n:
            raise Error(f"short read at {offset} of {self.oid}")
        out.append(piece)
        offset += n
        length -= n
    return b"".join(out)


_stream.FileStream._read = _read


class _Zbm:
    def __init__(self):
        self.p, self.pid = None, None

    def decompress(self, chunk):
        if self.pid != os.getpid():     # one helper per process (fork)
            self.p = subprocess.Popen([os.environ["ZBM_HELPER"]], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
            self.pid = os.getpid()
        if not hasattr(chunk, "__len__"):
            chunk = chunk.read()
        self.p.stdin.write(struct.pack("<I", len(chunk)) + chunk)
        self.p.stdin.flush()
        n, = struct.unpack("<I", self.p.stdout.read(4))
        if n == 0xFFFFFFFF:
            raise ValueError("zbm_helper: decompression failed")
        return self.p.stdout.read(n)


_lzb.decompress = _Zbm().decompress
