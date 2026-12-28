#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# vm/mac-screenshot.sh OUT.png: the hosted system's display
set -euo pipefail
. "$(dirname "$0")/../scripts/common.sh"
T=$(mktemp); trap 'rm -f "$T"' EXIT
"$ROOT/vm/ssh.sh" 'sudo cat /var/tmp/xnu-fb.raw' > "$T"
python3 "$XNULINUX/tools/hosted/fb2png.py" "$T" "$1"
