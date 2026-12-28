# shellcheck shell=bash
# SPDX-License-Identifier: GPL-2.0-only
# Paths shared by the scripts (sourced). Everything can be set in the environment or in local.env (not in git).
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
[ -f "$ROOT/local.env" ] && . "$ROOT/local.env"
WORK=${WORK:-$ROOT/work}                          # downloads, images, the disk
XNULINUX=${XNULINUX:-$ROOT/../xnulinux}           # a checkout of AFK-surf/xnulinux
DEPS=${DEPS:-$WORK/deps}                          # what setup.sh builds
APFUSE=${APFUSE:-$DEPS/aurora-apfs/target/release/apfuse}
APFUSE_MOUNT=${APFUSE_MOUNT:-$DEPS/aurora-apfs/target/release/apfuse-mount}
PYTHON=${PYTHON:-$DEPS/venv/bin/python}           # has dissect.apfs
export ZBM_HELPER=${ZBM_HELPER:-$DEPS/zbm_helper}
die() { echo "$*" >&2; exit 1; }
