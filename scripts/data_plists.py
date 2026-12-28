#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""What the hosted system needs on its Data volume: adapted from xnulinux's scripts/mk-macvm-disk.sh, 2026-12.
Usage: data_plists.py <Data mountpoint>"""
import os
import plistlib
import sys

D = sys.argv[1]
DISABLE = ("com.apple.watchdogd com.apple.iomfb_bics_daemon com.apple.audiomxd com.apple.audio.coreaudiod "
           "com.apple.PerfPowerServices com.apple.PerfPowerServicesExtended com.apple.oahd "
           "com.apple.oahd-root-helper com.apple.bluetoothd")


def dump(path, value, mode=0o644):
    with open(path, "wb") as f:
        plistlib.dump(value, f)
    os.chmod(path, mode)


shell = {"Label": "xnulinux.shell", "ProgramArguments": ["/bin/bash", "-i"], "RunAtLoad": True,
         "StandardInPath": "/dev/console", "StandardOutPath": "/dev/console", "StandardErrorPath": "/dev/console",
         "EnvironmentVariables": {"HOME": "/var/root", "LOGNAME": "root", "USER": "root", "SHELL": "/bin/bash",
                                  "TERM": "dumb", "PATH": "/bin:/usr/bin:/sbin:/usr/sbin", "PS1": "xnulinux# "}}
dump(D + "/Library/LaunchDaemons/xnulinux.shell.plist", shell)

awake = {"Label": "xnulinux.awake", "RunAtLoad": True,
         "ProgramArguments": ["/usr/bin/pmset", "-a", "displaysleep", "0", "sleep", "0", "disksleep", "0"]}
dump(D + "/Library/LaunchDaemons/xnulinux.awake.plist", awake)

preboot = {"Label": "xnulinux.preboot", "RunAtLoad": True,
           "ProgramArguments": ["/sbin/mount", "-u", "-o", "rw,nobrowse", "/System/Volumes/Preboot"]}
dump(D + "/Library/LaunchDaemons/xnulinux.preboot.plist", preboot)

nosaver = {"Label": "xnulinux.nosaver", "RunAtLoad": True, "LimitLoadToSessionType": "Aqua",
           "ProgramArguments": ["/usr/bin/defaults", "-currentHost", "write", "com.apple.screensaver",
                                "idleTime", "-int", "0"]}
os.makedirs(D + "/Library/LaunchAgents", exist_ok=True)
dump(D + "/Library/LaunchAgents/xnulinux.nosaver.plist", nosaver)

p = D + "/private/var/db/com.apple.xpc.launchd/disabled.plist"
disabled = plistlib.load(open(p, "rb")) if os.path.exists(p) else {}
disabled.update({label: True for label in DISABLE.split()})
dump(p, disabled)

p = D + "/Library/Preferences/com.apple.keyboardtype.plist"
os.makedirs(os.path.dirname(p), exist_ok=True)
dump(p, {"keyboardtype": {"22529-4617-0": 40}})

p = D + "/private/etc/sysctl.conf"
os.makedirs(os.path.dirname(p), exist_ok=True)
with open(p, "w") as f:
    f.write("kern.memorystatus_highwater_enabled=0\n")
os.chmod(p, 0o644)
print("data_plists: %d daemons disabled" % len(disabled))
