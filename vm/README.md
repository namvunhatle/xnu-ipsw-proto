# The Linux guest

xnulinux needs a host kernel with 4 KiB pages and 48-bit addresses. This guest is Ubuntu 24.04 arm64 (tested kernel:
`6.8.0-155-generic`) under QEMU/KVM. The steps below were done by hand once; there is no script for them yet.

1. In `work/vm/`: the Ubuntu 24.04 arm64 cloud image as `root.qcow2` (`qemu-img resize root.qcow2 20G`), and the kernel and
   initrd from its `/boot` as `vmlinuz` and `initrd.img`. Keep the guest's kernel package at that version (`apt-mark hold`):
   QEMU loads these copies.
2. An SSH key and a cloud-init seed:

   ```sh
   ssh-keygen -t ed25519 -N '' -f work/vm/id_ed25519
   sed "s|__SSH_PUBKEY__|$(cat work/vm/id_ed25519.pub)|" vm/templates/user-data > work/vm/user-data
   printf 'instance-id: xnulinux-1\nlocal-hostname: xnulinux-vm\n' > work/vm/meta-data
   cloud-localds -N vm/templates/network-config work/vm/seed.img work/vm/user-data work/vm/meta-data
   ```

3. `vm/run-guest.sh`. In the guest: `gcc`, `make`, `dnsmasq-base` and the kernel's headers; a checkout of xnulinux in
   `~/xnulinux`; `scripts/vm-install-fki-service.sh`.
4. The kernel collection: on the host, `scripts/apple-kc/link.sh` of xnulinux with the kit from its release for this macOS.
   Copy it to the guest as `/lib/firmware/xnu/kc-apple.bin`, `work/disk/trustcache.bin` as
   `/lib/firmware/xnu/trustcache-mac.bin`, and `work/disk/mac.conf` as `/var/tmp/mac.conf`.
5. `/etc/xnulinux.conf` in the guest, then `scripts/install-service.sh`:

   ```sh
   IMAGE=xnu/kc-apple.bin
   DISK=/dev/vdc
   GPU=off
   CPUS=2
   RAM_MB=7900
   ```

From the host, `vm/ssh.sh` runs a command in the guest, `vm/mac-sh.sh` one in macOS, `vm/mac-log.sh` shows the hosted
kernel's log and `vm/mac-screenshot.sh` takes a picture of its display.

Shut the guest down with `vm/ssh.sh sudo poweroff`, never by killing QEMU, and do not open `mac.img` on the host while it runs.
