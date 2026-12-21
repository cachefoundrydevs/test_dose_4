#!/usr/bin/perl
# ======================================================================================================================
# check_shape.pl - after `make sim-verilog`: is the generated NutShell the way-11 build with the wanted D-cache shape?
# ======================================================================================================================
# PURPOSE  The analogue of common/chipyard/check_dts.pl for NutShell (no DTS here). Three checks:
#            1. HARD  the generator log has "SB_SHAPE dcache totalKB=<KB> ways=<W> lineBytes=64 sets=<S>" (printed by
#                     samebinary.SameBinaryShape when NutCore elaborates the dcache with that CacheConfig)
#            2. HARD  the generated RTL contains the overlay modules SameBinaryMonitor and SameBinaryUart16550Stub
#                     (a file <Module>.sv in the RTL folder, or a "module <Module>" line in any .sv / .v file)
#            3. SOFT  memory arrays in the generated RTL ("reg [W-1:0] name [0:D-1]"): the dcache data array has
#                     D = sets x 8 (8 beats of 64 bits per 64-byte line), e.g. 2048 for 64 KB / 4 ways; the meta array
#                     has D = sets. Found -> data_array_check=found; not found -> data_array_check=not_found (a WARNING
#                     only: firtool may name / split memories differently). The full list goes to the report.
# INPUTS   check_shape.pl <rtl dir> <generator log> <KB> <ways>
# OUTPUTS  stdout key=value report (shape_check.txt); exit 0 = hard checks pass, 1 = fail
# EXAMPLE  perl config/check_shape.pl NutShell/build/rtl out/build_verilog.log 64 4 > out/shape_check.txt
# ======================================================================================================================
use strict;
use warnings;

die "usage: perl check_shape.pl <rtl dir> <generator log> <KB> <ways>\n" unless @ARGV == 4;
my ($rtl, $log, $kb, $ways) = @ARGV;
my $sets = $kb * 1024 / 64 / $ways;
my $ok = 1;
print "expected_dcache=$kb KB / $ways ways / 64 B lines, $sets sets, data array depth " . ($sets * 8) . "\n";

# ---- 1. elaboration line ----
my $shape_line = '';
if (open(my $l, '<', $log)) { while (<$l>) { if (/(SB_SHAPE dcache .*)$/) { $shape_line = $1; $shape_line =~ s/\r//g; } } close $l; }
print "elaboration_line=" . ($shape_line || 'MISSING') . "\n";
if ($shape_line =~ /totalKB=(\d+) ways=(\d+) lineBytes=(\d+) sets=(\d+)/ && $1 == $kb && $2 == $ways && $3 == 64 && $4 == $sets) {
    print "elaboration_check=ok\n";
} else { print "elaboration_check=FAIL\n"; $ok = 0; }

# ---- 2. overlay modules present ----
opendir(my $d, $rtl) or do { print "rtl_dir=MISSING ($rtl)\nresult=FAIL\n"; exit 1; };
my @files = sort grep { /\.s?v$/ } readdir $d;
closedir $d;
print "rtl_files=" . scalar(@files) . "\n";
my %mod;      # module name -> 1
my @mems;     # "depth x width name (file)"
for my $f (@files) {
    open(my $h, '<', "$rtl/$f") or next;
    while (<$h>) {
        $mod{$1} = 1 if /^\s*module\s+(\w+)/;
        push @mems, [$3 + 1, $1 + 1, $2, $f] if /^\s*reg\s*\[(\d+):0\]\s*(\w+)\s*\[0:(\d+)\]/;
    }
    close $h;
}
for my $m (qw(SameBinaryMonitor SameBinaryUart16550Stub)) {
    my $have = $mod{$m} ? 'present' : 'MISSING';
    print "module_$m=$have\n";
    $ok = 0 unless $mod{$m};
}

# ---- 3. memory arrays (informational) ----
my @data = grep { $_->[0] == $sets * 8 } @mems;
my @meta = grep { $_->[0] == $sets } @mems;
print "data_array_check=" . (@data ? 'found (' . join(', ', map { "$_->[0] x $_->[1] $_->[2] in $_->[3]" } @data) . ')' : 'not_found (WARNING only)') . "\n";
print "meta_array_check=" . (@meta ? 'found (' . join(', ', map { "$_->[0] x $_->[1] $_->[2] in $_->[3]" } @meta) . ')' : 'not_found (WARNING only)') . "\n";
print "memories=" . scalar(@mems) . "\n";
print "memory=$_->[0] x $_->[1] $_->[2] ($_->[3])\n" for sort { $b->[0] <=> $a->[0] } @mems;
print "result=" . ($ok ? 'ok' : 'FAIL') . "\n";
exit($ok ? 0 : 1);
