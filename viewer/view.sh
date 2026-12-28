#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# viewer/view.sh [xnu-view's options]: build the viewer here and its agent in the guest (when they changed), and open the
# window. The hosted system keeps running when it is closed.
set -euo pipefail
. "$(dirname "$0")/../scripts/common.sh"
V=$ROOT/viewer; B=$WORK/viewer; mkdir -p "$B"
if [ ! -x "$B/xnu-view" ] || [ -n "$(find "$V" -newer "$B/xnu-view" -name '*.[ch]')" ]; then
  cc -O2 -Wall -Wextra -o "$B/xnu-view" "$V/xnu-view.c" $(pkg-config --cflags --libs sdl3 liblz4)
fi
sum=$(cat "$V/proto.h" "$V/xnu-view-agent.c" | sha256sum | cut -c1-12)
"$ROOT/vm/ssh.sh" "[ -x xnu-view-agent-$sum ]" || {
  tar -C "$V" -c proto.h xnu-view-agent.c | "$ROOT/vm/ssh.sh" "set -e; d=\$(mktemp -d); tar -C \$d -x
    [ -f /usr/include/lz4.h ] || sudo apt-get install -y -q liblz4-dev >&2
    gcc -O2 -Wall -Wextra -o xnu-view-agent-$sum \$d/xnu-view-agent.c -llz4; rm -r \$d"
}
cid=$("$ROOT/vm/ssh.sh" "sudo modprobe vmw_vsock_virtio_transport 2>/dev/null; python3 -c 'import fcntl; print(int.from_bytes(fcntl.ioctl(open(\"/dev/vsock\"), 0x7b9, bytes(4)), \"little\"))' 2>/dev/null" || true)
vsock=(); [ ! -w /dev/vhost-vsock ] || [ -z "$cid" ] || [ "$cid" -lt 3 ] || [ "$cid" = 4294967295 ] || vsock=(--vsock "$cid")
exec "$B/xnu-view" "$@" ${vsock[@]+"${vsock[@]}"} -- "$ROOT/vm/ssh.sh" -T "exec sudo ./xnu-view-agent-$sum PORT ${FB_DUMP:-/dev/shm/xnu-fb.raw}"
