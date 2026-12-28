#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Fetch and build the tools the other scripts use, into work/deps. Needs git, cargo (Rust 1.90+), cc and python3 with venv.
set -euo pipefail
. "$(dirname "$0")/common.sh"
AURORA_REV=551a2ddf4f6c8ada4fa4bf96f4332839b4480e57
mkdir -p "$DEPS"
[ -d "$DEPS/aurora-apfs" ] || git clone https://github.com/aurora-silicon/apfs.git "$DEPS/aurora-apfs"
git -C "$DEPS/aurora-apfs" checkout -q "$AURORA_REV"
(cd "$DEPS/aurora-apfs" && cargo build --release --bin apfuse --bin apfuse-mount)
[ -d "$DEPS/venv" ] || python3 -m venv "$DEPS/venv"
"$DEPS/venv/bin/pip" install -q -r "$ROOT/requirements.txt"
cc -O2 -Wall -I "$ROOT/third_party/libzbitmap" -o "$DEPS/zbm_helper" "$ROOT/scripts/zbm_helper.c" "$ROOT/third_party/libzbitmap/libzbitmap.c"
echo "tools are in $DEPS"
