#!/usr/bin/perl
# ======================================================================================================================
# check_dts.pl - does the GENERATED design really have the L1 D-cache shape the config asked for?
# ======================================================================================================================
# PURPOSE  A Chipyard config fragment placed on the wrong side of the core fragment silently matches nothing. The
#          device tree the generator writes (rocket-chip BaseTile: d-cache-block-size, d-cache-sets, d-cache-size for
#          every cpu node) is the ground truth: this script reads it and compares with the expected shape.
# INPUTS   check_dts.pl <file.dts> <sets> <bytes> <block_bytes>
# OUTPUTS  stdout key=value: dts_cpus, dcache_sets, dcache_bytes, dcache_block_bytes, dcache_ways, dcache_shape, result
#          exit 0 = every cpu node matches, 1 = a mismatch, 2 = no d-cache properties found
# EXAMPLE  perl check_dts.pl build/x.dts 256 65536 64
# ======================================================================================================================
use strict;
use warnings;

my ($dts, $want_sets, $want_bytes, $want_block) = @ARGV;
die "usage: perl check_dts.pl <file.dts> <sets> <bytes> <block_bytes>\n" unless defined $want_block;
open(my $fh, '<', $dts) or die "ERROR: cannot read $dts: $!\n";
my $text = do { local $/; <$fh> };
close $fh;
my $num = sub { my $v = shift; $v =~ /^0x/i ? hex($v) : $v + 0 };
my @cpus;                                                    # one hash per cpu node that has d-cache properties
while ($text =~ /\bcpu@[0-9a-fA-F]+\s*\{(.*?)\n\s*\};/sg) {
    my $body = $1;
    my %c;
    for my $k (qw(d-cache-sets d-cache-size d-cache-block-size)) {
        $c{$k} = $num->($1) if $body =~ /\b\Q$k\E\s*=\s*<\s*(0x[0-9a-fA-F]+|\d+)\s*>/;
    }
    push @cpus, \%c if keys %c;
}
print "dts_file=$dts\ndts_cpus=", scalar(@cpus), "\n";
unless (@cpus) { print "result=no d-cache properties in the DTS\n"; exit 2; }
my $bad = 0;
for my $i (0 .. $#cpus) {
    my %c = %{ $cpus[$i] };
    my ($s, $b, $l) = map { defined $c{$_} ? $c{$_} : -1 } qw(d-cache-sets d-cache-size d-cache-block-size);
    my $ways = ($s > 0 && $l > 0) ? $b / ($s * $l) : -1;
    my $pre = $i == 0 ? '' : "cpu${i}_";
    print "${pre}dcache_sets=$s\n${pre}dcache_bytes=$b\n${pre}dcache_block_bytes=$l\n${pre}dcache_ways=$ways\n";
    printf "%sdcache_shape=%d KB / %s / %d B\n", $pre, $b / 1024, $ways, $l if $b > 0 && $l > 0;
    $bad++ unless $s == $want_sets && $b == $want_bytes && $l == $want_block;
}
print "expected=$want_sets sets, $want_bytes bytes, $want_block B lines\n";
print "result=", ($bad ? "MISMATCH" : "match"), "\n";
exit($bad ? 1 : 0);
