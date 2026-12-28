# xnu-ipsw-proto

Run macOS applications on an Apple Silicon Mac that runs Linux: build the macOS disk straight from Apple's IPSW (no macOS
install, no root), start it with [xnulinux](https://github.com/AFK-surf/xnulinux), and use it in a window of your desktop.

![The Dia browser in the hosted macOS 27.3, in a window on Omarchy (Arch Linux ARM, Hyprland) on an M1 Pro](docs/images/dia-omarchy.jpg)

*The Dia browser in macOS 27.3, on [Omarchy](https://github.com/omacom/omarchy) (Arch Linux ARM) on a MacBook Pro M1 Pro.*

## How it works

xnulinux, the project that makes this possible, runs Apple's XNU kernel as a module inside an arm64 Linux kernel, with macOS's
own userland on top. This repository adds what is around it:

- **[scripts/](scripts)**: the system disk from the public IPSW, on Linux. xnulinux's own way needs a macOS installation in a VM on a Mac.
- **[vm/](vm/README.md)**: a Linux guest with 4 KiB pages under KVM to run xnulinux in, as Asahi kernels normally use 16 KiB pages, with the host's GPU.
- **[viewer/](viewer/README.md)**: the macOS display in a window, with keyboard and pointer, and one command to start an application.
- **[docs/findings.md](docs/findings.md)**: what went wrong on the way, and why.

## Status: experimental

Tested on one machine (M1 Pro, Arch Linux ARM) with one release (macOS 27.3, 26C62), for minutes at a time. Expect it to break.

| | |
|---|---|
| Works | Desktop with automatic login, Finder, TextEdit, Calculator, Dia; network; Metal on the host's GPU (Venus) |
| Rough | Thin stripes in some small icons; macOS is busy for minutes after a boot (`vm/mac-lean.sh on` helps) |
| Missing | Sound, shared clipboard, USB |
| Not tested | Long runs, games, other Macs, other macOS releases, a boot of a disk that `build-disk.sh` made in one go (its steps were run by hand) |

SIP and code-signing checks are relaxed, and the system logs in by itself with a well-known password (`xnu` / `xnulinux`).
**Do not put anything private in it.**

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
git clone https://github.com/AFK-surf/xnulinux
git clone https://github.com/namvunhatle/xnu-ipsw-proto && cd xnu-ipsw-proto
scripts/setup.sh                                  # aurora-apfs, dissect.apfs and the LZBITMAP helper, into work/deps
python3 scripts/fetch.py ../xnulinux work/ipsw    # ~14 GB from Apple's CDN, decrypted
GPU=XnuCpuMetal.bundle scripts/build-disk.sh      # work/disk: mac.img, mac.conf, trustcache.bin
```

`XnuCpuMetal.bundle` is in xnulinux's releases (`XnuCpuMetal.bundle.tar.gz`, unpacked; `GPU=` is a path); without it there is no
Metal device. `APPS=dir` puts the `.app` bundles of a directory of yours on the disk. Then set up the guest once ([vm/README.md](vm/README.md)), and:

```sh
viewer/macos.sh Dia     # starts what does not run yet, and the application in a window
viewer/macos.sh stop    # shuts macOS and the guest down
```

Paths can be set in the environment or in a `local.env` file (`scripts/common.sh`; `fetch.py` does not read it). If a build is
killed, `unshare --map-root-user --map-auto rm -rf work/.build-disk.*` removes what it left.

## Speed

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

## Contributing

Fixes, reports from other Macs and releases, and documentation are welcome: [CONTRIBUTING.md](CONTRIBUTING.md). Good places to start
are the "Missing" and "Not tested" rows above. What belongs in the kernel or the Metal plugin is best sent to
[xnulinux](https://github.com/AFK-surf/xnulinux).

## Credits

This is a small layer on other people's work, foremost [**xnulinux**](https://github.com/AFK-surf/xnulinux) by Heyang Zhou and contributors.

| Project | Used for | License | How |
|---|---|---|---|
| [xnulinux](https://github.com/AFK-surf/xnulinux) | The hosted kernel, its drivers, Metal plugin and tools; `data_plists.py` and the build steps are adapted from its `mk-macvm-disk.sh` | GPL-2.0-only (the adapted parts) | your checkout and its releases |
| [aurora-apfs](https://github.com/aurora-silicon/apfs) | Writing APFS | MIT OR GPL-2.0-only | built by `setup.sh` |
| [dissect.apfs](https://github.com/fox-it/dissect.apfs) | Reading Apple's images; `apfs_fixed.py` has a corrected version of one of its functions | AGPL-3.0-or-later | installed by `setup.sh` |
| [libzbitmap](https://github.com/eafer/libzbitmap) | LZBITMAP decompression | MIT, Corellium LLC | copied, `third_party/libzbitmap` (`2fcb080`) |
| [ipsw](https://github.com/blacktop/ipsw) | AEA decryption | MIT | you install it |

At run time it also stands on [QEMU](https://www.qemu.org), [virglrenderer](https://gitlab.freedesktop.org/virgl/virglrenderer) and
[Mesa](https://mesa3d.org)'s Venus, [metal2vulkan](https://github.com/steelbrain/metal2vulkan) (in xnulinux's Metal plugin),
[SDL](https://libsdl.org), [LZ4](https://lz4.org), [Ubuntu](https://ubuntu.com) as the guest, and the work of
[Asahi Linux](https://asahilinux.org), without which there would be no Linux on these Macs.

## License

GPL-2.0-only, but for the parts built on dissect.apfs (AGPL-3.0-or-later) and LZBITMAP (MIT). Each script has an SPDX line;
[LICENSE](LICENSE) has the overview and [LICENSES/](LICENSES) the texts.

**Apple's software is not here.** This repository has no Apple binaries, keys or disk images; the scripts download macOS from Apple to
your machine. Whether you may run it there is between you and Apple's [license agreement](https://www.apple.com/legal/sla/), which
allows macOS on Apple-branded computers only. Screenshots show the software of its owners for identification. macOS, Finder and Mac are
trademarks of Apple Inc.; Dia is The Browser Company's. This project is not affiliated with or endorsed by either.
