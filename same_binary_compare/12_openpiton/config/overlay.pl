#!/usr/bin/perl
# ======================================================================================================================
# overlay.pl - way 12: put the measurement monitor into a WORK COPY of OpenPiton's manycore testbench
# ======================================================================================================================
# IN SIMPLE WORDS  Two small edits, both in <work tree>/piton/verif/env/manycore/ (never in the pinned checkout):
#                    1. copy config/sb_monitor.v there as sb_monitor.v
#                    2. manycore_top.v.pyv: insert "sb_monitor sb_monitor ();" before the line "endmodule // cmp_top"
#                       (must occur exactly once)
#                    3. manycore.flist: append the line "sb_monitor.v" (after manycore_top.v, so the $unit DPI imports
#                       of manycore_top.v.pyv come first)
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
