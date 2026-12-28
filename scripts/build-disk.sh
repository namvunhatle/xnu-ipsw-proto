#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Assemble the hosted system's disk from what fetch.py downloaded, without root and without a Mac:
#   scripts/build-disk.sh [OUT_DIR]       (default work/disk: mac.img, mac.conf, trustcache.bin)
# Adapted from xnulinux's scripts/mk-macvm-disk.sh, 2026-12. The layout is the first two partitions of the one Apple's installer makes: p1 iBootSystemContainer (iSCPreboot, xART, Hardware, Recovery), p2 the
# main container (System, Data, Preboot, VM, Update). Data is filled from the system's own /System/Library/Templates/Data.
#   SIZE_GB=32   the main container       APPS=dir   its *.app go to /Applications      GPU=XnuCpuMetal.bundle (xnulinux's)
#   LEAVE_OUT_BIG=1   for tests: without the dyld shared cache and the cryptex image; such a disk does not boot
set -euo pipefail
umask 022	# directories made here are the hosted system's
. "$(dirname "$0")/common.sh"
if [ -z "${IN_NS:-}" ]; then	# a user namespace with all of the user's subordinate ids, so that files keep their owners
  IN_NS=1 exec unshare --user --map-root-user --map-auto --mount "$0" "$@"
fi
IN=${IN:-$WORK/ipsw}; OUT=$(realpath -m -- "${1:-$WORK/disk}"); SIZE_GB=${SIZE_GB:-32}; APPS=${APPS:-}; GPU=${GPU:-}
for f in os.img cryptex-os.img cryptex-app.img trustcache.bin; do [ -r "$IN/$f" ] || die "no $IN/$f (scripts/fetch.py)"; done
[ -d "$XNULINUX/tools/hosted" ] || die "XNULINUX=$XNULINUX: not a checkout of xnulinux"
[ -z "$GPU" ] || [ -d "$GPU" ] || die "GPU=$GPU: no such bundle"
[ -z "$APPS" ] || [ -d "$APPS" ] || die "APPS=$APPS: no such directory"
[ ! -e "$OUT" ] || die "$OUT: already exists"
mkdir -p "$(dirname "$OUT")"
T=$(mktemp -d "$(dirname "$OUT")/.build-disk.XXXXXX"); MP=$T/mnt; MAIN=$T/main.img
mkdir "$MP"
MOUNT_PID=
finish() {
  if [ -n "$MOUNT_PID" ]; then umount "$MP" || true; wait "$MOUNT_PID" || true; fi
  rm -f "$T"/*.img "$T/mac.conf" "$T/trustcache.bin" "$T/verify.log"; rm -rf "$T/tpl" "$T/sys"
  rmdir "$MP" "$T" || true
}
trap finish EXIT
mnt() {	# mount volume $1 of the main container
  "$APFUSE_MOUNT" "$MAIN" "$MP" -o "volume=$1" & MOUNT_PID=$!
  local i; for i in $(seq 200); do mountpoint -q "$MP" && return; sleep .1; done; die "volume $1 did not mount"
}
unmnt() { sync; umount "$MP"; wait "$MOUNT_PID"; MOUNT_PID=; }	# (the wait: it has written everything)
tree() { "$PYTHON" "$ROOT/scripts/copy_tree.py" "$@"; }
skip=(); [ -z "${LEAVE_OUT_BIG:-}" ] || skip=(--skip System/Library/dyld)

echo "== containers"
cp --reflink=auto "$IN/os.img" "$MAIN"; chmod u+w "$MAIN"
truncate -s "${SIZE_GB}G" "$MAIN"
"$APFUSE" resize $((SIZE_GB * 262144)) "$MAIN"
SYS=$("$APFUSE" scan "$MAIN" | sed -n 's/^ *volume=0 *uuid=\([0-9a-f-]*\) .*/\1/p')
[ ${#SYS} = 36 ] || die "no system volume in $IN/os.img"
"$APFUSE" volume create Data --role=data --group-with=0 "$MAIN"
"$APFUSE" volume create Preboot --role=preboot --group="$SYS" "$MAIN"
"$APFUSE" volume create VM --role=vm --group="$SYS" "$MAIN"
"$APFUSE" volume create Update --role=update "$MAIN"
truncate -s 524288000 "$T/isc.img"
"$APFUSE" format --max-volumes=100 --name=iSCPreboot --role=preboot "$T/isc.img"
for v in xART:xart Hardware:hardware Recovery:recovery; do "$APFUSE" volume create "${v%:*}" --role="${v#*:}" "$T/isc.img"; done

# dyld looks for libraries outside the shared cache at their install names, and in the cryptex only when it is grafted
# (a hosted boot has no graft): the OS cryptex is merged into the system volume, nothing of whose own is replaced.
echo "== System"
mnt 0
tree copy --keep --only usr --only System/iOSSupport --only System/Library --skip System/Library/dyld "$IN/cryptex-os.img" "$MP"
echo "== the Data template, read from System"
mkdir -p "$T/tpl" "$T/sys/System/Library/CoreServices"
cp -a "$MP/System/Library/Templates/Data/." "$T/tpl/"
cp "$MP/System/Library/CoreServices/SystemVersion.plist" "$T/sys/System/Library/CoreServices/"
# beside Apple's GPU drivers and only there: sandboxes that let a program use the GPU do not all let it read /Library/GPUBundles
if [ -n "$GPU" ]; then
  B=$MP/System/Library/Extensions/XnuCpuMetal.bundle; cp -a "$GPU" "$B"; chown -R 0:0 "$B"
  # talagentd's sandbox has no GPU, and the plugin ends a process that may not open it: that one must not find the plugin
  printf '\n;; xnulinux\n(deny file-read-data (subpath "/System/Library/Extensions/XnuCpuMetal.bundle"))\n' >> "$MP/System/Library/Sandbox/Profiles/talagentd.sb"
fi
unmnt

echo "== Data"
mnt 1
cp -a "$T/tpl/." "$MP/"
ln -s "$MP/Library/User Template" "$T/sys/System/Library/User Template"
[ -d "$T/sys/System/Library/User Template/English.lproj" ] || die "no user template on Data"
python3 "$XNULINUX/tools/hosted/gui-user.py" "$MP" "$T/sys/System/Library/User Template"
python3 "$ROOT/scripts/data_plists.py" "$MP"
if [ -n "$APPS" ]; then
  for a in "$APPS"/*.app; do [ -d "$a" ] || continue; cp -a "$a" "$MP/Applications/"; chown -R 0:80 "$MP/Applications/${a##*/}"; done
fi
unmnt

echo "== Preboot"
mnt 2
G=${SYS^^}	# upper case, here and in mac.conf: IOKit compares the UUIDs as strings, and APFS publishes them so
mkdir -p "$MP/Cryptexes/OS" "$MP/Cryptexes/App" "$MP/$G/cryptex1/current"
tree copy ${skip[@]+"${skip[@]}"} "$IN/cryptex-os.img" "$MP/Cryptexes/OS"
tree copy "$IN/cryptex-app.img" "$MP/Cryptexes/App"
[ -n "${LEAVE_OUT_BIG:-}" ] || cp "$IN/cryptex-os.img" "$MP/$G/cryptex1/current/os.dmg"
cp "$IN/cryptex-app.img" "$MP/$G/cryptex1/current/app.dmg"
unmnt

echo "== check"
mnt 2
tree verify ${skip[@]+"${skip[@]}"} "$IN/cryptex-os.img" "$MP/Cryptexes/OS"
tree verify "$IN/cryptex-app.img" "$MP/Cryptexes/App"
[ -n "${LEAVE_OUT_BIG:-}" ] || cmp "$IN/cryptex-os.img" "$MP/$G/cryptex1/current/os.dmg"
cmp "$IN/cryptex-app.img" "$MP/$G/cryptex1/current/app.dmg"
unmnt
"$APFUSE" verify "$MAIN" > "$T/verify.log" || { cat "$T/verify.log" >&2; die "the main container does not verify"; }
rm "$T/verify.log"
"$APFUSE" verify "$T/isc.img" > /dev/null
python3 "$ROOT/scripts/gpt.py" "$T/isc.img" "$MAIN" "$T/mac.img"
version=$(python3 -c 'import plistlib,sys; print(plistlib.load(open(sys.argv[1],"rb"))["ProductVersion"])' "$T/sys/System/Library/CoreServices/SystemVersion.plist")
printf 'ROOT_UUID=%s\nBOOT_UUID=%s\nMACOS=%s\n' "$G" "$G" "$version" > "$T/mac.conf"
cp "$IN/trustcache.bin" "$T/trustcache.bin"
mkdir "$OUT"; mv "$T/mac.img" "$T/mac.conf" "$T/trustcache.bin" "$OUT/"
echo "made $OUT: $(tr '\n' ' ' < "$OUT/mac.conf")"
