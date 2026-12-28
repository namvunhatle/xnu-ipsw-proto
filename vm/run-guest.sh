#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Start the Linux guest (arm64, 4 KiB pages) that runs xnulinux, under QEMU/KVM: vm/README.md. Extra arguments go to QEMU.
# Its command line keeps the RAM above 7 GB for the hosted kernel (xnulinux's scripts/vm-install-fki-service.sh).
set -euo pipefail
. "$(dirname "$0")/../scripts/common.sh"
VM=${VM:-$WORK/vm}; MAC_IMG=${MAC_IMG:-$WORK/disk/mac.img}
KERNEL=${KERNEL:-$VM/vmlinuz}; INITRD=${INITRD:-$VM/initrd.img}
for f in "$KERNEL" "$INITRD" "$VM/root.qcow2" "$VM/seed.img" "$MAC_IMG"; do [ -r "$f" ] || die "no $f (vm/README.md)"; done
exec "${QEMU:-qemu-system-aarch64}" \
  -machine virt,accel=kvm -cpu host -m 16G -smp "${GUEST_CPUS:-6}" \
  -kernel "$KERNEL" -initrd "$INITRD" \
  -append "console=ttyAMA0 root=LABEL=cloudimg-rootfs rw mem=7G nokaslr log_buf_len=128M" \
  -drive file="$VM/root.qcow2",if=virtio,format=qcow2 \
  -drive file="$VM/seed.img",if=virtio,format=raw,readonly=on \
  -drive file="$MAC_IMG",if=virtio,format=raw \
  -netdev user,id=net0,hostfwd=tcp:127.0.0.1:"${SSH_PORT:-2222}"-:22 -device virtio-net-pci,netdev=net0 \
  -serial "file:$VM/console.log" -display none -monitor none -daemonize -pidfile "$VM/qemu.pid" "$@"
