# SPDX-License-Identifier: GPL-2.0-only
# bench.pl: the same small measurements on the host, in the guest and in the hosted macOS (each has perl).
use strict; use Time::HiRes qw(time); $| = 1;
sub best { my ($n, $f) = @_; my $b; for (1 .. 3) { my $t = time; $f->(); $t = time - $t; $b = $t if !defined $b || $t < $b } $n / $b }
printf "cpu   %8.2f M loop iterations/s\n", best(3e6, sub { my $x = 1; for my $i (1 .. 3e6) { $x = ($x * 1103515245 + 12345) & 0x7fffffff } }) / 1e6;
printf "mem   %8.2f GB/s copy\n", best(1, sub { my $a = "x" x (64 << 20); my $b; $b = $a . "y" for 1 .. 8 }) * 8 * (64 << 20) / 1e9;
printf "sys   %8.0f k stat/s\n", best(2e5, sub { stat "/" for 1 .. 2e5 }) / 1e3;
printf "fork  %8.0f fork+wait/s\n", best(300, sub { for (1 .. 300) { my $p = fork; exit 0 unless $p; waitpid $p, 0 } });
pipe(my $r1, my $w1); pipe(my $r2, my $w2); my $p = fork;
if (!$p) { close $w1; close $r2; my $c; while (sysread $r1, $c, 1) { syswrite $w2, $c } exit 0 }
close $r1; close $w2;
printf "pipe  %8.1f us round trip\n", 1e6 / best(2e4, sub { my $c; for (1 .. 2e4) { syswrite $w1, "x"; sysread $r2, $c, 1 } });
close $w1; waitpid $p, 0;
