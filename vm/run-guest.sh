#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Start the Linux guest (arm64, 4 KiB pages) that runs xnulinux, under QEMU/KVM: vm/README.md. Extra arguments go to QEMU.
#   GUEST_CPUS=n   virtual CPUs (default: one for each of the host's fastest cores, 6 at least)
#   PIN=no         do not bind them; else CPU n of the guest stays on the n-th fastest core (an Apple M1's efficiency cores
#                  are less than half as fast, and a hosted CPU that lands on one slows everything that waits for it)
#   GUEST_GPU=yes  the host's GPU for the guest: virtio-gpu with Venus (QEMU's virtio-gpu-gl and egl-headless modules,
#                  virglrenderer with Venus and a Vulkan driver on the host)
#   GUEST_MEM=11G, LINUX_MEM=3G   all of the guest's memory, and Linux's part of it: the 8 GB above are the hosted kernel's.
#                  In the guest, once: LINUX_MEM=3G CARVE_BASE=0x100000000 scripts/vm-install-fki-service.sh (xnulinux's).
#                  The GPU memory of macOS's programs is the host's, on top of this: leave it some GB
set -euo pipefail
. "$(dirname "$0")/../scripts/common.sh"
VM=${VM:-$WORK/vm}; MAC_IMG=${MAC_IMG:-$WORK/disk/mac.img}
KERNEL=${KERNEL:-$VM/vmlinuz}; INITRD=${INITRD:-$VM/initrd.img}
for f in "$KERNEL" "$INITRD" "$VM/root.qcow2" "$VM/seed.img" "$MAC_IMG"; do [ -r "$f" ] || die "no $f (vm/README.md)"; done
fast=($(for c in /sys/devices/system/cpu/cpu[0-9]*; do echo "$(cat "$c/cpu_capacity" 2>/dev/null || echo 1024) ${c##*cpu}"; done |
  sort -k1,1nr -k2,2n | awk 'NR == 1 { m = $1 } $1 == m { print $2 }'))
GUEST_CPUS=${GUEST_CPUS:-$((${#fast[@]} > 6 ? ${#fast[@]} : 6))}
pin=(); [ "${PIN:-yes}" = no ] || pin=(taskset -c "$(IFS=,; echo "${fast[*]}")")	# from the start: -cpu host takes the core it is on
gpu=(-display none)
if [ "${GUEST_GPU:-no}" = yes ]; then
  gpu=(-display "egl-headless,rendernode=${RENDER_NODE:-/dev/dri/renderD128}" -vga none -device virtio-gpu-gl-pci,blob=true,venus=true,hostmem=8G)
  ulimit -c 0	# QEMU 11.1 crashes in its EGL cleanup, after the guest is off: no core of 16 GB for that
fi
vsock=(); [ ! -w /dev/vhost-vsock ] || vsock=(-device "vhost-vsock-pci,guest-cid=${GUEST_CID:-77}")	# viewer/'s way to the host
${pin[@]+"${pin[@]}"} "${QEMU:-qemu-system-aarch64}" \
  -machine virt,accel=kvm -cpu host -m "${GUEST_MEM:-11G}" -smp "$GUEST_CPUS" \
  -kernel "$KERNEL" -initrd "$INITRD" \
  -append "console=ttyAMA0 root=LABEL=cloudimg-rootfs rw mem=${LINUX_MEM:-3G} nokaslr log_buf_len=128M" \
  -drive file="$VM/root.qcow2",if=virtio,format=qcow2,discard=unmap \
  -drive file="$VM/seed.img",if=virtio,format=raw,readonly=on \
  -drive file="$MAC_IMG",if=virtio,format=raw \
  -netdev user,id=net0,hostfwd=tcp:127.0.0.1:"${SSH_PORT:-2222}"-:22 -device virtio-net-pci,netdev=net0 \
  -serial "file:$VM/console.log" "${gpu[@]}" ${vsock[@]+"${vsock[@]}"} -monitor "unix:$VM/monitor.sock,server=on,wait=off" -daemonize -pidfile "$VM/qemu.pid" "$@"
[ "${PIN:-yes}" != no ] && [ "$GUEST_CPUS" -le ${#fast[@]} ] || exit 0
for t in /proc/"$(cat "$VM/qemu.pid")"/task/*; do
  read -r name n < <(tr / ' ' < "$t/comm") || continue
  [ "$name" != CPU ] || taskset -pc "${fast[${n%% *}]}" "${t##*/}" > /dev/null
done
