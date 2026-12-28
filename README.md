# xnu-ipsw-proto

Build the system disk for a hosted macOS on Linux, straight from Apple's IPSW: no Mac and no root needed.

[xnulinux](https://github.com/AFK-surf/xnulinux) runs Apple's XNU kernel as a module inside an arm64 Linux kernel, with
macOS's own userland on top. Its documented way to get a system disk is to install macOS in a VM on a Mac and convert that
disk. The scripts here make an equivalent disk on Linux from the public IPSW, and start a 4 KiB-page Linux guest to run it
in, for hosts whose own kernel cannot run xnulinux (Asahi Linux uses 16 KiB pages).

![TextEdit and Calculator in the hosted macOS 27.3](docs/images/textedit-calculator.png)

## Status: experimental, not stable

A proof of concept, tested on one machine (MacBook Pro, M1 Pro, Arch Linux ARM) with one release, macOS 27.3 (26C62).

| | |
|---|---|
| Works | Boots to the desktop and logs in by itself; Finder, Calculator, TextEdit and Dia (a third-party Chromium browser) open windows; network (DHCP, DNS, HTTPS) |
| In a window | [viewer/](viewer/README.md): the hosted display in a window of the Linux desktop with keyboard and pointer, one command to start an application; no sound and no shared clipboard |
| GPU | Metal on the host's GPU through virtio-gpu Venus (`GUEST_GPU=yes`, [vm/README.md](vm/README.md)): the desktop draws right but for thin stripes in small icons; games and heavy Metal use not tried |
| Slow | After a boot, macOS's background work keeps its CPUs busy for minutes, unless it is switched off: `vm/mac-lean.sh on` left 202 of 479 processes |
| Seen to fail | With a 6.8 guest kernel the guest's clock jumped and everything in it stopped ([findings](docs/findings.md)); use the 7.0 HWE kernel |
| Not tested | Runs of more than a few minutes on the 7.0 kernel, sound, USB, other macOS releases |

The disk in the screenshot was put together step by step with the commands that `build-disk.sh` now runs. The script itself
has been run without the dyld shared cache (`LEAVE_OUT_BIG=1`) and its result checked; a disk it made in full has not been
booted yet.

### Speed

`scripts/bench.pl` on an M1 Pro, six hosted CPUs bound to performance cores, GPU on. Single runs, with macOS still busy after
its boot and a different build of perl, so the comparison is rough:

| | Host | Hosted macOS |
|---|---|---|
| Integer loop, one process, M iterations/s | 20-21 | 17-18 |
| The same, six processes | 86 | 88-95 |
| Memory copy, GB/s | 20-23 | 28 |
| `stat`, k/s | 3000 | 590-630 |
| fork + wait, /s | 2200 | 750-830 |
| Pipe round trip, us | 2.9 | 4.4-4.8 |

Computation runs at about the host's speed; system calls, process creation and wakeups cost more. How long the display waits
for a frame's pixels fell from about 20 ms (CPU rendering) to 6-8 ms (GPU), over few frames each.

SIP and code-signing checks are relaxed by xnulinux's boot arguments, and the hosted system logs in automatically with a
well-known password (`xnu` / `xnulinux`). Do not put anything private in it.

## Requirements

- An arm64 Linux host with KVM. The CPU must have pointer authentication. 24 GB of RAM or more (the guest takes 11 GB, and macOS's GPU memory comes on top).
- Free disk space: about 45 GB on a filesystem with reflinks (btrfs, XFS), about 80 GB without. (Estimates.)
- git, Rust 1.90+, a C compiler, python3 (3.10+, with venv), `/dev/fuse`, a util-linux whose `unshare` has `--map-auto`,
  unprivileged user namespaces, and subordinate ids for your user (`/etc/subuid`, `/etc/subgid`).
- For the guest: QEMU, `qemu-img` and `cloud-localds` (cloud-image-utils).
- [`ipsw`](https://github.com/blacktop/ipsw) (tested: 3.1.764), to decrypt Apple's `.aea` images: on the path, or `export IPSW=`.
- A checkout of xnulinux next to this one (or `XNULINUX=path`; tested: `e1aacf6`).

## Use

```sh
scripts/setup.sh                                  # aurora-apfs, dissect.apfs and the LZBITMAP helper, into work/deps
python3 scripts/fetch.py ../xnulinux work/ipsw    # ~14 GB from Apple's CDN, decrypted
GPU=XnuCpuMetal.bundle scripts/build-disk.sh      # work/disk: mac.img, mac.conf, trustcache.bin
```

`XnuCpuMetal.bundle` is in xnulinux's releases (`XnuCpuMetal.bundle.tar.gz`, unpacked; `GPU=` is a path); without it the hosted system has no Metal device. Then set up the guest:
[vm/README.md](vm/README.md). What went wrong on the way, and why, is in [docs/findings.md](docs/findings.md).

Paths can be set in the environment or in a `local.env` file (`scripts/common.sh`; `fetch.py` does not read it). If a build is killed, its `.build-disk.*`
directory has files of your subordinate ids: `unshare --map-root-user --map-auto rm -rf work/.build-disk.*` removes it.

## Apple's software

This repository contains no Apple binaries, keys or disk images, and you must not commit any (`.gitignore` covers `work/`).
The scripts download macOS from Apple to your machine. Whether you may run it there is between you and Apple's
[software license agreement](https://www.apple.com/legal/sla/), which allows macOS on Apple-branded computers only. The
screenshot shows Apple's software for identification. macOS, Finder and Mac are trademarks of Apple Inc.; this project is not
affiliated with or endorsed by Apple.

## Sources and licenses

Each script says its license in an SPDX line; the texts are in [LICENSES](LICENSES), an overview in [LICENSE](LICENSE).

| Project | Used for | License | How |
|---|---|---|---|
| [xnulinux](https://github.com/AFK-surf/xnulinux) | The hosted kernel, `gui-user.py`, `im4p.py`, `extract-trustcache.py`, `fb2png.py`; `data_plists.py` and the build steps are adapted from its `mk-macvm-disk.sh` | GPL-2.0-only (those parts) | your checkout |
| [aurora-apfs](https://github.com/aurora-silicon/apfs) | Writing APFS | MIT OR GPL-2.0-only | built by `setup.sh` |
| [dissect.apfs](https://github.com/fox-it/dissect.apfs) | Reading Apple's images; `apfs_fixed.py` has a corrected version of one of its functions | AGPL-3.0-or-later | installed by `setup.sh` |
| [libzbitmap](https://github.com/eafer/libzbitmap) | LZBITMAP decompression | MIT, Corellium LLC | copied, `third_party/libzbitmap` (`2fcb080`) |
| [ipsw](https://github.com/blacktop/ipsw) | AEA decryption | MIT | you install it |
