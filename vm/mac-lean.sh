#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# vm/mac-lean.sh on|off: only what applications need. on disables the services of mac-lean.txt (Spotlight, iCloud, Siri,
# Photos analysis, widgets, wallpaper, Finder and its desktop, software update, ...), Spotlight's index and the reopening of
# windows at login, and hides the Dock; off enables them again. Both count from the hosted system's next start.
set -euo pipefail
. "$(dirname "$0")/../scripts/common.sh"
case ${1:-} in on) verb=disable; index=off; saves=false; hide=true;; off) verb=enable; index=on; saves=true; hide=false;; *) sed -n '3,6s/^# //p' "$0"; exit 2;; esac
u=${HOSTED_USER:-xnu}
{
  echo "uid=\$(id -u $u)"
  sed -n "s|^system \(.*\)|launchctl $verb system/\1|p; s|^user \(.*\)|launchctl $verb gui/\$uid/\1; launchctl $verb user/\$uid/\1|p" "$ROOT/vm/mac-lean.txt"
  echo "mdutil -a -i $index"
  echo "sudo -H -u $u defaults write com.apple.loginwindow TALLogoutSavesState -bool $saves"
  echo "launchctl asuser \$uid sudo -H -u $u defaults write com.apple.dock autohide -bool $hide"
  [ "$1" = off ] || echo "rm -f /Users/$u/Library/Preferences/ByHost/com.apple.loginwindow.*.plist"
  echo "sync; echo lean-$1-done"
} | gzip -9 | base64 -w 700 | {	# the console takes short lines
  "$ROOT/vm/mac-sh.sh" 'rm -f /tmp/lean.b64' < /dev/null > /dev/null
  "$ROOT/vm/ssh.sh" 'while IFS= read -r l; do printf "printf %%s %s >> /tmp/lean.b64\n" "$l" | sudo tee -a /dev/xnu-chan0 > /dev/null; sleep 0.15; done'
}
"$ROOT/vm/mac-sh.sh" 'base64 -D -i /tmp/lean.b64 | gunzip > /tmp/lean.sh && sh /tmp/lean.sh 2>&1 | tail -3' 60 | grep -a "lean-$1-done"
