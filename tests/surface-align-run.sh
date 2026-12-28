#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# tests/surface-align-run.sh: run surface-align.sh in the hosted macOS, which must be up
set -euo pipefail
H=$(cd "$(dirname "$0")" && pwd)
gzip -9c "$H/surface-align.sh" | base64 -w 600 | {
  "$H/../vm/mac-sh.sh" 'rm -f /tmp/sa.b64' < /dev/null > /dev/null
  "$H/../vm/ssh.sh" 'while IFS= read -r l; do printf "printf %%s %s >> /tmp/sa.b64\n" "$l" | sudo tee -a /dev/xnu-chan0 > /dev/null; sleep 0.15; done'
}
"$H/../vm/mac-sh.sh" 'base64 -D -i /tmp/sa.b64 | gunzip | sh' 50 | grep -aE '(mode|layer) [0-9n]'
