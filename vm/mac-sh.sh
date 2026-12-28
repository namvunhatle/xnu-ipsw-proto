#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# vm/mac-sh.sh CMD [SECONDS]: run CMD in the hosted macOS's root shell (on /dev/console) and print its output, among which
# there can be the kernel's console messages. An app in the user's session:
#   vm/mac-sh.sh 'launchctl asuser 501 sudo -H -u xnu open -a Calculator'
#   (-H: without it the app has root's home folder and finds no keychain)
H=$(dirname "$0"); M=XQ$RANDOM$RANDOM
printf '%s\n' "echo; echo $M-b; { $1 ; } 2>&1; echo; echo $M-e" | "$H/ssh.sh" 'sudo tee -a /dev/xnu-chan0 >/dev/null' || exit 1
for _ in $(seq "${2:-15}"); do
  sleep 1; O=$("$H/ssh.sh" sudo dmesg | grep -a "darwin console:" | sed 's/^\[[^]]*\] fki: darwin console: //')
  if grep -qa "^$M-e" <<< "$O"; then sed -n "/^$M-b/,/^$M-e/p" <<< "$O" | grep -av "^$M"; exit 0; fi
done
echo "no end of the output within ${2:-15} s" >&2; exit 1
