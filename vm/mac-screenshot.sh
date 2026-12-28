#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# vm/mac-screenshot.sh OUT.png: the hosted system's display
set -euo pipefail
. "$(dirname "$0")/../scripts/common.sh"
T=$(mktemp); trap 'rm -f "$T"' EXIT
# copied inside the guest first, which takes less than the time between two frames; a copy with an odd counter is retaken
"$ROOT/vm/ssh.sh" '. /etc/xnulinux.conf; f=${FB_DUMP:-/var/tmp/xnu-fb.raw}; c=/dev/shm/xnu-shot.$$
  n() { sudo tail -c 16 "$1" | od -An -tu8 -N8 | tr -d " "; }
  for i in $(seq 50); do a=$(n "$f"); sudo cp "$f" $c; [ "$a" = "$(n "$f")" ] && [ $((a % 2)) = 0 ] && break; done
  sudo cat $c; sudo rm $c' > "$T"
python3 "$XNULINUX/tools/hosted/fb2png.py" "$T" "$1"
