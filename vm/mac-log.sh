#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# vm/mac-log.sh [PATTERN]: the hosted system's log without its periodic lines, from the first line matching PATTERN
"$(dirname "$0")/ssh.sh" sudo dmesg | grep -avE "monitor idle|XNU idle|adhoc signed|already in stitched" |
  sed -n "/${1:-load .sbin.launchd}/,\$p" | cut -c1-"${W:-260}"
