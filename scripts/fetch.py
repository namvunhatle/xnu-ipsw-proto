#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Download the parts of a macOS IPSW a virtual Mac is installed from, from Apple's CDN, and decrypt them.

    fetch.py XNULINUX OUT [PART...]      PART: os cryptex-os cryptex-app trustcache (default: all)

The IPSW is the one xnulinux's Apple kernel collection is made for (scripts/apple-kc/macos.json). Only the members needed
are read, with HTTP range requests, and each is checked against the zip's CRC-32. Encrypted members (.aea) are decrypted by
`ipsw` (github.com/blacktop/ipsw; $IPSW, default on the path), which gets the key Apple publishes for the release.
Writes OUT/os.img, OUT/cryptex-os.img, OUT/cryptex-app.img (raw APFS containers) and OUT/trustcache.bin.
"""
import concurrent.futures
import json
import os
import plistlib
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile
import zlib

PARTS = {"os": "OS", "cryptex-os": "Cryptex1,SystemOS", "cryptex-app": "Cryptex1,AppOS", "trustcache": "StaticTrustCache"}
PIECE, WORKERS = 32 << 20, 8


def download(Remote, url, z, member, dst):
    info = z.getinfo(member)
    if info.compress_type != zipfile.ZIP_STORED:
        with z.open(info) as s, open(dst, "wb") as d:    # zipfile checks the CRC
            shutil.copyfileobj(s, d, 1 << 20)
        return
    r = Remote(url)
    r.seek(info.header_offset)
    nlen, elen = struct.unpack("<HH", r.read(30)[26:])
    base, size, crc, done = info.header_offset + 30 + nlen + elen, info.file_size, 0, 0
    starts = range(0, size, PIECE)
    with open(dst, "wb") as d, concurrent.futures.ThreadPoolExecutor(WORKERS) as ex:
        for i in range(0, len(starts), WORKERS):         # a window at a time: memory stays bounded
            for data in ex.map(lambda s: r.fetch(base + s, base + min(s + PIECE, size) - 1), starts[i:i + WORKERS]):
                d.write(data)
                crc = zlib.crc32(data, crc)
                done += len(data)
            print(f"\r{member}: {done / 1e9:.2f} of {size / 1e9:.2f} GB", end="", flush=True)
    print()
    if crc != info.CRC:
        sys.exit(f"{member}: CRC-32 {crc:08x}, the IPSW says {info.CRC:08x}")


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    xnulinux, out, want = sys.argv[1], sys.argv[2], sys.argv[3:] or list(PARTS)
    sys.path.insert(0, xnulinux + "/scripts/apple-kc")
    from im4p import Remote
    ipsw = shutil.which(os.environ.get("IPSW", "ipsw"))
    if not ipsw:
        sys.exit("no `ipsw` (github.com/blacktop/ipsw): put it on the path or export IPSW=")
    url = json.load(open(xnulinux + "/scripts/apple-kc/macos.json"))["ipsw"]
    kept = out + "/.download"                            # finished downloads, until their part is made
    os.makedirs(kept, exist_ok=True)
    if not os.path.exists(out + "/ipsw.url"):
        if any(os.path.exists(f"{out}/{n}") for n in ("os.img", "cryptex-os.img", "cryptex-app.img", "trustcache.bin")):
            sys.exit(f"{out}: has parts of an unknown IPSW (no ipsw.url)")
        with open(out + "/ipsw.url", "w") as h:
            h.write(url + "\n")
    if open(out + "/ipsw.url").read().strip() != url:    # parts of two releases must not mix
        sys.exit(f"{out}: is of another IPSW (ipsw.url); use a new directory")
    z = zipfile.ZipFile(Remote(url))
    ident = next(i for i in plistlib.loads(z.read("BuildManifest.plist"))["BuildIdentities"]
                 if i["Info"]["DeviceClass"] == "vma2macosap" and "Erase" in i["Info"]["RestoreBehavior"])
    for part in want:
        member = ident["Manifest"][PARTS[part]]["Info"]["Path"]
        dst = f"{out}/trustcache.bin" if part == "trustcache" else f"{out}/{part}.img"
        if os.path.exists(dst):
            print(f"{dst}: there already")
            continue
        with tempfile.TemporaryDirectory(dir=out) as t:
            f = f"{kept}/{os.path.basename(member)}"
            if not os.path.exists(f):
                download(Remote, url, z, member, t + "/part")
                os.rename(t + "/part", f)
            if part == "trustcache":                     # xnulinux's extractor wants it where a Preboot volume has it
                p = f"{t}/p/x/boot/x/usr/standalone/firmware/FUD"
                os.makedirs(p)
                os.rename(f, p + "/StaticTrustCache.img4")
                f = f"{t}/trustcache.bin"
                subprocess.run([sys.executable, xnulinux + "/scripts/extract-trustcache.py", f, t + "/p"], check=True)
            elif f.endswith(".aea"):
                subprocess.run([ipsw, "fw", "aea", "-o", t, f], check=True)
                f = f"{t}/{os.path.basename(f)[:-4]}"
            if part != "trustcache":
                with open(f, "rb") as h:
                    if h.read(36)[32:] != b"NXSB":
                        sys.exit(f"{member}: not a raw APFS container")
            os.rename(f, dst)
            if os.path.exists(f"{kept}/{os.path.basename(member)}"):
                os.unlink(f"{kept}/{os.path.basename(member)}")
        print(f"{dst}: {os.path.getsize(dst)} bytes")


if __name__ == "__main__":
    main()
