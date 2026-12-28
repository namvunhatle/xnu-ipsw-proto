# The Linux guest

xnulinux needs a host kernel with 4 KiB pages and 48-bit addresses. This guest is Ubuntu 24.04 arm64 with the HWE
kernel (tested: `7.0.0-56-generic`) under QEMU/KVM; the 6.8 kernel of the plain image stops after a while
([findings](../docs/findings.md)). The steps below were done by hand once; there is no script for them yet.

1. In `work/vm/`: the Ubuntu 24.04 arm64 cloud image as `root.qcow2` (`qemu-img resize root.qcow2 20G`), and the kernel and
   initrd of the image as `vmlinuz` and `initrd.img` (Ubuntu publishes them beside it, in `unpacked/`). QEMU loads these
   copies, so they must follow the guest's kernel package: step 3.
2. An SSH key and a cloud-init seed:

   ```sh
   ssh-keygen -t ed25519 -N '' -f work/vm/id_ed25519
   sed "s|__SSH_PUBKEY__|$(cat work/vm/id_ed25519.pub)|" vm/templates/user-data > work/vm/user-data
   printf 'instance-id: xnulinux-1\nlocal-hostname: xnulinux-vm\n' > work/vm/meta-data
   cloud-localds -N vm/templates/network-config work/vm/seed.img work/vm/user-data work/vm/meta-data
   ```

3. `vm/run-guest.sh`, then the HWE kernel, and its copies for QEMU:

   ```sh
   vm/ssh.sh 'sudo apt-get update && sudo apt-get install -y linux-image-generic-hwe-24.04 linux-headers-generic-hwe-24.04 gcc make lzfse dnsmasq-base'
   vm/ssh.sh 'sudo cat /boot/vmlinuz' > work/vm/vmlinuz.new
   vm/ssh.sh 'sudo cat /boot/initrd.img' > work/vm/initrd.new
   vm/ssh.sh 'sudo apt-mark hold linux-image-generic-hwe-24.04 linux-headers-generic-hwe-24.04; sudo poweroff'
   mv work/vm/vmlinuz.new work/vm/vmlinuz; mv work/vm/initrd.new work/vm/initrd.img
   ```

   After `vm/run-guest.sh` again: a checkout of xnulinux in the guest's `~/xnulinux`, and its
   `LINUX_MEM=3G CARVE_BASE=0x100000000 scripts/vm-install-fki-service.sh`. Run that once more whenever the guest's kernel changes, and reboot the guest.
4. The kernel collection: `scripts/apple-kc/link.sh KIT` of xnulinux, with `KIT` the unpacked `apple-kc-kit.tar.gz` of its release for
   this macOS, makes `KIT/kc-apple.bin`. `scripts/patch-kc.py KIT/kc-apple.bin OUT` corrects how it maps the
   memory of Metal's drawables ([findings](../docs/findings.md)). Copy `OUT` to the guest as `/lib/firmware/xnu/kc-apple.bin`, `work/disk/trustcache.bin` as
   `/lib/firmware/xnu/trustcache-mac.bin`, and `work/disk/mac.conf` as `/var/tmp/mac.conf`.
5. `/etc/xnulinux.conf` in the guest, then `scripts/install-service.sh` and
   `sudo systemctl start xnulinux`. `vm/mac-log.sh` shows it boot:

   ```sh
   IMAGE=xnu/kc-apple.bin
   DISK=/dev/vdc
   GPU=off
   CPUS=6
   RAM_MB=7900
   FB_DUMP=/dev/shm/xnu-fb.raw
   XNU_ARGS="fb_dump_ms=16 fb_max_width=3024 fb_max_height=1964"
   ```

For the GPU, start the guest with `GUEST_GPU=yes vm/run-guest.sh` and set `GPU=auto`. The host needs QEMU's
`virtio-gpu-gl` and `egl-headless` modules, virglrenderer built with Venus (tested: 1.3.0) and a Vulkan driver.
`vm/mac-sh.sh 'system_profiler SPDisplaysDataType'` and the log say which device Metal uses.

The last two lines are for [viewer/](../viewer/README.md): the display 60 times a second, in memory, with room for modes up to
that size (your screen's). Keep the guest from deleting it when you log out:
`printf '[Login]\nRemoveIPC=no\n' | sudo tee /etc/systemd/logind.conf.d/xnulinux.conf` (make the directory first).

`vm/mac-lean.sh on` switches off what applications do not need (`mac-lean.txt`); `off` brings it back.

From the host, `vm/ssh.sh` runs a command in the guest, `vm/mac-sh.sh` one in macOS, `vm/mac-log.sh` shows the hosted
kernel's log and `vm/mac-screenshot.sh` takes a picture of its display.

Shut the guest down with `vm/ssh.sh sudo poweroff`, never by killing QEMU, and do not open `mac.img` on the host while it runs.
