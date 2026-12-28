# Contributing

Thank you for helping. Bug reports, results from other hardware and small fixes are as welcome as features.

## Reports

Open an issue with your Mac model, distribution, host and guest kernel (`uname -r`), macOS release, xnulinux commit, and the log
(`vm/mac-log.sh`, `work/vm/console.log`). Say what you saw and what you expected. "It works on an M2" is a useful report too.
Look through a log before you post it: it can have names and addresses of yours.

## Changes

1. Fork, and make a branch from `main`.
2. Keep a pull request to one subject. For something large, open an issue first.
3. Check it: `tests/check.sh` (needs no macOS; CI runs it too). If you changed what runs in macOS, start it and say what you tried;
   `tests/surface-align-run.sh` tests the memory of Metal surfaces in a running system.
4. Write down what you found in `docs/findings.md` when the cause was not where the symptom was.
5. Say in the pull request what was tested, on what, and what was not.

Style: Bash with `set -euo pipefail`, Python 3.10+ standard library where possible, C as in `viewer/`. An SPDX line in every new file.

## Rules

- **Nothing of Apple's**: no binaries, disk images, kernel collections, keys, or decompiled code, in commits, issues or attachments.
- Your contribution is under the license of the file you change (new files: GPL-2.0-only, unless you say otherwise). Name the source and
  license of code you bring from elsewhere, in the file and in the README's credits.
- Changes to the hosted kernel, its drivers or the Metal plugin belong in [xnulinux](https://github.com/AFK-surf/xnulinux).
- Be kind, and discuss the work rather than the person.
