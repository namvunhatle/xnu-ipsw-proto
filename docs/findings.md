# Findings

What stood between an IPSW and a desktop, on macOS 27.3 (26C62). The symptom was rarely where the fault was.

## Root volume never found: UUIDs are compared as text

The boot stopped after `nx_get_volume_group(...) failed with error 2`. That line is harmless: a disk that has never booted on
a Mac has no volume group tree yet. The kernel was waiting (60 seconds) for a root volume whose UUID it had been given in lower
case. IOKit compares `IOMedia`'s `UUID` as a string, and APFS publishes it in upper case. `mac.conf` must have it in upper case.

## A "corrupt" LZBITMAP file: silent data loss in dissect.apfs 1.1

One 1.7 GB dyld cache file failed to decompress at one chunk. The compressed data had 8192 bytes missing. In
`FileStream._read`, a read that starts inside an extent and runs past its end gets fewer bytes than asked for, but the offset
moves on by `min(extent_length, length)`:

```python
offset += min(extent_length, length)    # should be the number of bytes this extent gave
```

The rest is skipped without an error. An uncompressed file just comes out wrong: one of 9,353 files here had. The corrected
function is in `scripts/apfs_fixed.py`, and `build-disk.sh` reads back the cryptex files it copied to Preboot. Not reported upstream yet.

## `apfs_boot_util` aborts: the iBootSystemContainer

launchd's first mount phase wants a partition of type `69646961-6700-11AA-AA11-00306543ECAC` with an xART volume, as well as
the main container. The IPSW has neither it nor the Data, Preboot, VM and Update volumes: Apple's installer makes them. Empty
volumes with the right roles are enough. Apple puts four in 500 MB, more than the usual one per 512 MB (`--max-volumes`).

## `tzinit` panics: Data comes from a template

Data is not in the IPSW as an image, but the installer's skeleton for it is on the system volume, in
`/System/Library/Templates/Data`: some 19,500 entries, with the system's users and groups (`dslocal`), `/etc` and the user
template. Copy it with owners and modes before making a user; a user made in an empty directory tree leaves the system without
`_windowserver` and the rest.

## The guest stops after a while: its clock wraps

After 16 minutes ssh timed out and no timer fired, while the serial console still answered. The date was in the year 2122:
uptime had grown by 2^56 ticks of the 24 MHz counter. The arm64 counter is read as 56 bits, so a reading slightly *older*
than the last one becomes a step of nearly 2^56. Linux 6.8 on arm64 does not check for that; since commit `c163e40af9b2`
("timekeeping: Always check for negative motion") it does. Ubuntu's HWE kernel (7.0) has it, and is what xnulinux's CI builds
for. Where the older reading comes from is not known: a test of the counters across the host's cores found none in 150
million reads. The 7.0 kernel has not run long enough here to show that this was all of it.

## Slow: efficiency cores and too few CPUs

An M1 Pro's efficiency cores did 8.9 M iterations/s of a loop that its performance cores do at 21.8 M. Unbound virtual CPUs
move between them. `run-guest.sh` now binds one to each performance core. With that, six hosted CPUs instead of two, and the
new kernel, the Dock was up about 20 s after the start; before, the first boot took minutes to become usable (it was also the
disk's first boot, so not all of the difference is from these changes).

## No network, and browsers without a window

The hosted system gets its address from `dnsmasq` in the guest. Without the `dnsmasq-base` package it has only a
link-local address, and Dia started but opened no window. With it, both work.

## The GPU works, with 16 KiB pages under 4 KiB ones

QEMU's `virtio-gpu-gl-pci` with `blob=true,venus=true,hostmem=8G` and `egl-headless` gives the guest a Venus node, and
xnulinux's `xnudrmd` serves that to macOS. Its release's `XnuCpuMetal.bundle` has the Venus driver as well as the CPU one. The
host's 16 KiB pages need every mapped blob to be a multiple of 16 KiB: xnulinux's driver is patched for that. Stock Mesa in the
guest is not: it fails (`error 0x1200` in QEMU's log), and one odd-sized blob makes later ones of other clients fail too. So
do not run Vulkan programs with the guest's own Mesa beside macOS.

QEMU 11.1.3 crashes in `egl_cleanup` when it ends with `egl-headless`, after the guest is off. No damage seen.

## Every program that uses the GPU aborts at once: the host is out of memory

WindowServer, iconservicesagent and others aborted within seconds of each other in Venus's `vn_ring_submit_locked`, and macOS
fell back to its login window. The host's renderer had logged `failed to look up object N of type 8` on `vkFreeMemory`: an
earlier `vkAllocateMemory` had failed, which Venus does not tell the client, and the first use of that object ends the
connection. The host had about 1 GB of its 32 GB available. The hosted system's GPU memory is the host's, not the guest's. The guest's
own Linux had 7 GB and used 0.6, so it now gets 3 GB (`GUEST_MEM`, `LINUX_MEM`); the same steps then ran without an error.
That memory was the cause is inferred from this, not seen directly.

## The display dump disappears

`FB_DUMP` in `/dev/shm` belongs to the guest's user, and systemd-logind deletes such files when that user's last session ends.
`RemoveIPC=no` in the guest's `logind.conf` stops that.

## Dia dies with a bus error: real-time memory is device memory

`EXC_ARM_DA_ALIGN` in `_platform_memmove`, called by `-[XcmTexture syncFromIOSurfaceIfNeeded]` for a new `CAMetalLayer`
drawable. The address was always the surface's base + a row's bytes - 32: memmove reads a row's last 32 bytes with one load,
which is not 16-byte aligned when the width (at 4 bytes a pixel) is not a multiple of 4 pixels (2634 and 1085 here). Normal
memory allows that; device memory faults.

Surfaces with the cache mode `kIOMapRealTimeCache` are `VM_WIMG_RT` in XNU, whose `wimg_to_pte` gives that memory attribute
index 7. XNU runs with Linux's `MAIR_EL1` here, which has nothing (0: Device-nGnRnE) at 7. Write-combined memory gets index 1,
normal memory in Linux too. Apple's kernel for virtual machines has the two the same (`CACHE_ATTRINDX_RT` in `proc_reg.h`),
xnulinux's is not built that way. `scripts/patch-kc.py` changes that one branch in the linked kernel collection; the right
place is a patch in xnulinux (not reported there yet).

`tests/surface-align-run.sh` shows it: before, a surface of mode 1792 and a default (`framebufferOnly`) Metal layer 1085 pixels
wide ended with a bus error (138), 1088 pixels were fine; now all of them work. Modes 256 (inhibit) and 1536 (posted) still
fail: they ask for device memory. Whether a program copies from such surfaces was not looked into.

In the run where Dia first died, the hosted display then showed no new frame although swaps were still submitted; why is not
known. macOS itself still answered. `Failed to open swap file 30` is in the log of every boot and means nothing.

## A sandboxed program finds no GPU: where the Metal plugin lies

Dia's AI service (`ai.mojom.AIService`, MLX in `libAIInfra`) ended again and again with `index 0 beyond bounds for empty array`:
`MTLCopyAllDevices` was empty in it. Its sandbox allows the GPU and reading `/System/Library/Extensions`, where Apple's drivers
are, but not `/Library/GPUBundles`, where xnulinux puts `XnuCpuMetal.bundle`. The denial is not logged (`no-log`). Metal looks in
`/System/Library/Extensions` only when `/Library/GPUBundles` has no such bundle, so it must be moved, not copied. On a disk that
exists, in macOS: `mount -uw /`, `ditto` it there, remove the old one, restart.

Then `talagentd` ended every 10 seconds and the desktop stayed black: its sandbox lets it read the plugin there, but not open the
GPU, and the plugin aborts the process in that case (`initWithAcceleratorPort:`) where Apple's driver gives no device. A rule at
the end of `/System/Library/Sandbox/Profiles/talagentd.sb` keeps the plugin from it. Another program with such a sandbox would need
the same; the right place is the plugin. `build-disk.sh` does both now; that part of it has not been run.

## "Keychain Not Found" when an application is started from the root shell

`sudo -u xnu open -a ...` keeps root's `HOME`, and `open` hands it to the application, which then looks for its keychain in
`/var/root`. `sudo -H -u xnu` it must be.

## Formats

- `OS` and the cryptexes in the IPSW are raw APFS containers once decrypted, with no partition table and no UDIF trailer.
- The key for the `.aea` files of a release is published by Apple; its URL is in each file's authentication data.
- The dyld shared cache is only in the OS cryptex. A hosted boot has no cryptex graft, so the cryptex's files are copied to
  Preboot (`Cryptexes/OS`), and its other libraries are merged into the system volume, as xnulinux does.
