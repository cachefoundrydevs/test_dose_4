#!/usr/bin/perl
# ======================================================================================================================
# overlay.pl - way 12: put the measurement monitor into a WORK COPY of OpenPiton's manycore testbench
# ======================================================================================================================
# IN SIMPLE WORDS  Small edits (1-3 in <work tree>/piton/verif/env/manycore/, 4 in tools/src/sims; never in the pinned checkout):
#                    1. copy config/sb_monitor.v there as sb_monitor.v
#                    2. manycore_top.v.pyv: insert "sb_monitor sb_monitor ();" before the line "endmodule // cmp_top"
#                       (must occur exactly once)
#                    3. manycore.flist: append the line "sb_monitor.v" (after manycore_top.v, so the $unit DPI imports
#                       of manycore_top.v.pyv come first)
#                    4. piton/tools/src/sims/sims,2.0: remove the line that adds "-CFLAGS -lstdc++" (breaks the Verilator 5 precompiled header)
#                  Every edit must match exactly once, else the script stops (exit 1) and changes nothing more.
#                  Running it twice on the same copy is refused (the marker is already there).
# INPUTS   overlay.pl <work_tree_root> <sb_monitor.v>
# OUTPUTS  the edited files; stdout: one line per edit
# EXAMPLE  perl config/overlay.pl work/build_vlt/tree config/sb_monitor.v
# NOT RUN on a real OpenPiton tree yet (the verif folder is not in src/); checked offline against copies of the two files.
# ======================================================================================================================
use strict;
use warnings;
use File::Copy qw(copy);

my ($root, $monitor) = @ARGV;
die "usage: perl overlay.pl <work_tree_root> <sb_monitor.v>\n" unless defined $monitor && -d $root && -f $monitor;
my $dir = "$root/piton/verif/env/manycore";
my $top = "$dir/manycore_top.v.pyv";
my $flist = "$dir/manycore.flist";
-f $_ or die "ERROR: $_ not found (is this a full OpenPiton checkout with piton/verif?)\n" for ($top, $flist);

sub slurp { open(my $f, '<', $_[0]) or die "ERROR: cannot read $_[0]: $!\n"; local $/; my $t = <$f>; close $f; return $t; }
sub spit  { open(my $f, '>', $_[0]) or die "ERROR: cannot write $_[0]: $!\n"; binmode $f; print $f $_[1]; close $f; }

# ---- 1. monitor file ----
copy($monitor, "$dir/sb_monitor.v") or die "ERROR: copy $monitor -> $dir/sb_monitor.v: $!\n";
print "copied sb_monitor.v -> $dir/sb_monitor.v\n";

# ---- 2. instance in cmp_top ----
my $t = slurp($top);
die "ERROR: $top already has sb_monitor (overlay applied twice?)\n" if $t =~ /\bsb_monitor\b/;
my $n = () = $t =~ m{^endmodule\s*//\s*cmp_top\s*$}mg;
die "ERROR: \"endmodule // cmp_top\" found $n times in $top (expected 1)\n" unless $n == 1;
$t =~ s{^(endmodule\s*//\s*cmp_top\s*)$}{    // same_binary_compare way 12: measurement monitor (reads only)\n    sb_monitor sb_monitor ();\n\n$1}m;
spit($top, $t);
print "patched $top: sb_monitor instance before endmodule // cmp_top (1 edit)\n";

# ---- 3. file list ----
my $f = slurp($flist);
die "ERROR: $flist already lists sb_monitor.v\n" if $f =~ /^\s*sb_monitor\.v\s*$/m;
my $m = () = $f =~ /^manycore_top\.v\s*$/mg;
die "ERROR: manycore_top.v found $m times in $flist (expected 1)\n" unless $m == 1;
$f .= "\n" unless $f =~ /\n\z/;
$f .= "sb_monitor.v\n";
spit($flist, $f);
print "patched $flist: sb_monitor.v appended (1 edit)\n";

# ---- 4. sims: no "-CFLAGS -lstdc++" (Verilator 5 builds a precompiled header with the CFLAGS; a -l option there makes g++ link it) ----
# WHY  piton/tools/src/sims/sims,2.0 line 1534 adds "-CFLAGS -lstdc++" (written for Verilator 4.014, which has no precompiled header).
#      With Verilator 5 the make rule "g++ <CFLAGS> -x c++-header Vcmp_top__pch.h -o ....gch" then carries a linker input, g++ runs
#      the linker and stops with "undefined reference to `main'" (run 50728865934, Vcmp_top__pch.h.fast.gch). The final link is done
#      by g++ already, so the option is not needed. The edit must match exactly once.
my $sims = "$root/piton/tools/src/sims/sims,2.0";
-f $sims or die "ERROR: $sims not found\n";
my $s = slurp($sims);
my $k = () = $s =~ m{^[ \t]*\$build_cmd \.= "-CFLAGS -lstdc\+\+ " ;[ \t]*\r?\n}mg;
die "ERROR: '-CFLAGS -lstdc++' line found $k times in $sims (expected 1)\n" unless $k == 1;
$s =~ s{^([ \t]*)\$build_cmd \.= "-CFLAGS -lstdc\+\+ " ;[ \t]*(\r?\n)}{$1# same_binary_compare way 12: "-CFLAGS -lstdc++" removed (breaks the Verilator 5 precompiled header, see overlay.pl)$2}m;
spit($sims, $s);
print "patched $sims: -CFLAGS -lstdc++ removed (1 edit)\n";
