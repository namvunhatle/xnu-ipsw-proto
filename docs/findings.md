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
function is in `scripts/apfs_fixed.py`, and `build-disk.sh` reads back every cryptex file it wrote. Not reported upstream yet.

## `apfs_boot_util` aborts: the iBootSystemContainer

launchd's first mount phase wants a partition of type `69646961-6700-11AA-AA11-00306543ECAC` with an xART volume, as well as
the main container. The IPSW has neither it nor the Data, Preboot, VM and Update volumes: Apple's installer makes them. Empty
volumes with the right roles are enough. Apple puts four in 500 MB, more than the usual one per 512 MB (`--max-volumes`).

## `tzinit` panics: Data comes from a template

Data is not in the IPSW as an image, but the installer's skeleton for it is on the system volume, in
`/System/Library/Templates/Data`: some 19,500 entries, with the system's users and groups (`dslocal`), `/etc` and the user
template. Copy it with owners and modes before making a user; a user made in an empty directory tree leaves the system without
`_windowserver` and the rest.

## Formats

- `OS` and the cryptexes in the IPSW are raw APFS containers once decrypted, with no partition table and no UDIF trailer.
- The key for the `.aea` files of a release is published by Apple; its URL is in each file's authentication data.
- The dyld shared cache is only in the OS cryptex. A hosted boot has no cryptex graft, so the cryptex's files are copied to
  Preboot (`Cryptexes/OS`), and its other libraries are merged into the system volume, as xnulinux does.
