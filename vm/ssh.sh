#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# vm/ssh.sh CMD: run a command in the Linux guest
. "$(dirname "$0")/../scripts/common.sh"
known=${VM:-$WORK/vm}/known_hosts
exec ssh -i "${SSH_KEY:-${VM:-$WORK/vm}/id_ed25519}" -p "${SSH_PORT:-2222}" -o ConnectTimeout=3 -o BatchMode=yes \
  -o StrictHostKeyChecking=accept-new -o "UserKnownHostsFile=\"$known\"" ubuntu@127.0.0.1 "$@"
