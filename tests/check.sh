#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# tests/check.sh: what can be checked without macOS: syntax, warnings, SPDX lines, and that nothing large or of Apple's is committed
set -euo pipefail
cd "$(dirname "$0")/.."
fail=0; bad() { echo "FAIL $*"; fail=1; }
mapfile -t files < <(git ls-files --cached --others --exclude-standard)
for f in "${files[@]}"; do
  [ -f "$f" ] || continue
  case $f in
    *.sh) sh=bash; [[ "$(head -1 "$f")" != */sh ]] || sh=sh; "$sh" -n "$f" || bad "$f: syntax";;
    *.py) python3 -c 'import ast, sys; ast.parse(open(sys.argv[1]).read(), sys.argv[1])' "$f" || bad "$f: syntax";;
  esac
  case $f in
    third_party/*) ;;
    *.sh|*.py|*.c|*.h|*.pl|*.yml) head -5 "$f" | grep -q SPDX-License-Identifier || bad "$f: no SPDX line";;
  esac
  case $f in *.img|*.dmg|*.aea|*.ipsw|*.im4p|*.img4|*.bin|*.qcow2|*.pem|*.dylib|*.kext/*|*.bundle/*) bad "$f: must not be committed";; esac
  [ "$(stat -c %s "$f")" -le 2000000 ] || bad "$f: larger than 2 MB"
done
if command -v shellcheck > /dev/null; then
  shellcheck -S error $(printf '%s\n' "${files[@]}" | grep '\.sh$') || bad shellcheck
else echo "shellcheck: not installed, skipped"; fi
T=$(mktemp -d); trap 'rm -r "$T"' EXIT
cc -Wall -Wextra -Werror -O2 -o "$T/zbm" scripts/zbm_helper.c third_party/libzbitmap/libzbitmap.c -Ithird_party/libzbitmap || bad zbm_helper
cc -Wall -Wextra -Werror -O2 -o "$T/agent" viewer/xnu-view-agent.c -llz4 || bad xnu-view-agent
if pkg-config --exists sdl3; then
  cc -Wall -Wextra -Werror -O2 -o "$T/view" viewer/xnu-view.c $(pkg-config --cflags --libs sdl3 liblz4) || bad xnu-view
else echo "SDL3: not installed, viewer skipped"; fi
[ $fail = 0 ] && echo "all checks passed"; exit $fail
