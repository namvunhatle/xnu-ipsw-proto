#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# viewer/macos.sh [APP]        open the hosted macOS's window, with APP (its name, as `open -a` takes it) started in it;
#                              the guest and the hosted system are started first when they do not run
# viewer/macos.sh stop         shut both down
# viewer/macos.sh install APP...   entries for the desktop's launcher: "macOS", and one for each APP
set -euo pipefail
. "$(dirname "$0")/../scripts/common.sh"
VM=${VM:-$WORK/vm}; HOSTED_USER=${HOSTED_USER:-xnu}
say() { echo "$*"; command -v notify-send >/dev/null && notify-send -a macOS macOS "$*" || true; }
fail() { say "$*"; exit 1; }
guest() { timeout "${T:-10}" "$ROOT/vm/ssh.sh" "$@"; }
mac() { timeout "${T:-10}" "$ROOT/vm/mac-sh.sh" "$@" 2>/dev/null; }
running() { [ -f "$VM/qemu.pid" ] && kill -0 "$(cat "$VM/qemu.pid")" 2>/dev/null; }

case ${1:-} in
stop)
  running || { say "not running"; exit; }
  T=60 guest 'sudo systemctl stop xnulinux; sync; sudo poweroff' || true
  for _ in $(seq 60); do running || { say "stopped"; exit; }; sleep 1; done
  fail "the guest did not shut down";;
install)
  D=${XDG_DATA_HOME:-$HOME/.local/share}/applications; mkdir -p "$D"; shift
  for app in "" "$@"; do
    f=$D/xnulinux-$(echo "${app:-macos}" | tr 'A-Z ' 'a-z-').desktop
    printf '[Desktop Entry]\nType=Application\nName=%s\nComment=In the hosted macOS (xnulinux)\nExec="%s" %s\nIcon=computer\nTerminal=false\nCategories=Utility;\n' \
      "${app:-macOS}" "$ROOT/viewer/macos.sh" "${app:+\"$app\"}" > "$f"
    echo "$f"
  done
  exit;;
esac

if ! running; then say "Starting the guest…"; "$ROOT/vm/run-guest.sh"; fi
for _ in $(seq 40); do T=4 guest true 2>/dev/null && break; sleep 1; done
guest true || fail "the guest does not answer"
state=$(guest 'systemctl is-active xnulinux' || true)
if [ "$state" != active ]; then say "Starting macOS…"; guest 'sudo systemctl start --no-block xnulinux'; fi
for _ in $(seq 45); do mac 'pgrep -x Dock' | grep -qE '^[0-9]+$' && break; sleep 1; done
mac 'pgrep -x Dock' | grep -qE '^[0-9]+$' || say "macOS shows no desktop yet (a login window?)"
if [ -n "${1:-}" ]; then
  id=$(mac "id -u $HOSTED_USER" | grep -E '^[0-9]+$' | head -1)
  app=${1//\'/}; mac "launchctl asuser ${id:-501} sudo -H -u $HOSTED_USER open -a '$app'" > /dev/null || true
fi
if pgrep -u "$UID" -f "^$WORK/viewer/xnu-view " > /dev/null; then
  if command -v hyprctl > /dev/null; then	# Hyprland's dispatchers are Lua now; before, they were not
    hyprctl dispatch 'hl.dsp.focus({ window = "class:xnu-view" })' | grep -qx ok || hyprctl dispatch focuswindow class:xnu-view > /dev/null || true
  fi
  exit
fi
exec "$ROOT/viewer/view.sh"
