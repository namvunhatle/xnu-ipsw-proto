#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Copy the volume of an APFS image into a mounted tree, or check such a copy. Standard output: a line for each problem.

    copy_tree.py copy   [--keep] [--skip PREFIX]... [--only PREFIX]... IMAGE DEST
    copy_tree.py verify          [--skip PREFIX]... [--only PREFIX]... IMAGE DEST

--keep leaves what DEST already has. Contents, owner, mode, modification time, symbolic and hard links are copied;
extended attributes are not.
"""
import argparse
import multiprocessing
import os
import sys

from apfs_fixed import APFS

B = 4 << 20
args = None
_vol = None


def volume():
    global _vol
    if _vol is None:
        _vol = APFS(open(args.image, "rb")).volumes[0]
    return _vol


def pieces(rel, size):
    n = 0
    with volume().get(rel).open() as s:
        while n < size:
            c = s.read(min(B, size - n))
            if not c:
                raise IOError(f"{n} bytes of {size}")
            yield c
            n += len(c)


def one(job):
    rel, size, uid, gid, mode, mtime = job
    dst = os.path.join(args.dest, rel)
    try:
        if args.what == "verify":
            if not os.path.isfile(dst):
                return rel, "missing"
            if os.path.getsize(dst) != size:
                return rel, "another size"
            with open(dst, "rb") as d:
                if any(c != d.read(len(c)) for c in pieces(rel, size)):
                    return rel, "other contents"
            return rel, None
        with open(dst, "wb") as d:
            for c in pieces(rel, size):
                d.write(c)
        os.chown(dst, uid, gid)
        os.chmod(dst, mode)
        os.utime(dst, ns=(mtime, mtime))
        return rel, None
    except Exception as e:      # one bad file does not stop the others; the exit status says there was one
        return rel, f"{type(e).__name__}: {e}"


def main():
    global args, _vol
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("what", choices=("copy", "verify"))
    p.add_argument("--keep", action="store_true")
    p.add_argument("--skip", action="append", default=[])
    p.add_argument("--only", action="append", default=[])
    p.add_argument("image")
    p.add_argument("dest")
    args = p.parse_args()
    under = lambda r, ps: any(r == x or r.startswith(x + "/") for x in ps)
    files, dirs, links, first, bad = [], [], [], {}, 0
    copy = args.what == "copy"

    def walk(node, rel):
        nonlocal bad
        for e in node.iterdir():
            r = os.path.join(rel, e.name.decode() if isinstance(e.name, bytes) else e.name)
            i, dst = e.inode, os.path.join(args.dest, r)
            if under(r, args.skip):
                continue
            wanted = not args.only or under(r, args.only)
            if not wanted and not any(x.startswith(r + "/") for x in args.only):
                continue
            if i.is_dir():
                if args.keep and os.path.lexists(dst) and (os.path.islink(dst) or not os.path.isdir(dst)):
                    continue    # DEST has something else of that name (a symbolic link): it is kept, as cp -an does
                if copy and not os.path.isdir(dst):
                    os.makedirs(dst)
                    dirs.append((dst, int(i.uid), int(i.gid), int(i.mode) & 0o7777, int(i.mtime.timestamp()) * 10**9))
                walk(i, r)
            elif not wanted or (args.keep and os.path.lexists(dst)):
                continue
            elif i.is_symlink():
                to = i.readlink()
                if copy:
                    if os.path.lexists(dst):
                        os.unlink(dst)
                    os.symlink(to, dst)
                    os.lchown(dst, int(i.uid), int(i.gid))
                elif not os.path.islink(dst) or os.readlink(dst) != os.fspath(to):
                    print(f"{r}: symbolic link")
                    bad += 1
            elif i.is_file():
                if copy and int(i.oid) in first:
                    links.append((first[int(i.oid)], dst))
                    continue
                first[int(i.oid)] = dst
                files.append((r, int(i.size), int(i.uid), int(i.gid), int(i.mode) & 0o7777, int(i.mtime.timestamp()) * 10**9))
    walk(volume().root, "")
    _vol = None                 # each worker opens the image itself
    files.sort(key=lambda f: -f[1])
    with multiprocessing.get_context("fork").Pool(min(8, os.cpu_count())) as pool:
        for rel, why in pool.imap_unordered(one, files):
            if why:
                print(f"{rel}: {why}")
                bad += 1
    for a, b in links:
        if os.path.lexists(b):
            os.unlink(b)
        os.link(a, b)
    for d, uid, gid, mode, mtime in reversed(dirs):     # last: a file made in a directory changes its time
        os.chown(d, uid, gid)
        os.chmod(d, mode)
        os.utime(d, ns=(mtime, mtime))
    print(f"{args.what}: {len(files)} files, {sum(f[1] for f in files) / 1e9:.2f} GB, {bad} problems", file=sys.stderr)
    sys.exit(bad != 0)


if __name__ == "__main__":
    main()
