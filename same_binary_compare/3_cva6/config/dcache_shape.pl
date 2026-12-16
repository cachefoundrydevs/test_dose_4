#!/usr/bin/perl
# ======================================================================================================================
# dcache_shape.pl - set the HPDcache size / ways / line width in a CVA6 target's rtl_cfg_pkg.sv (way 3, shape "ours")
# ======================================================================================================================
# PURPOSE  Same edit as the sed of test_dose_4 cva6_coremark.yml ("target of this matrix entry"): the three fields
#          DcacheByteSize: unsigned'(N), DcacheSetAssoc: unsigned'(N), DcacheLineWidth: unsigned'(N). Each must be found
#          exactly once, else it stops (a changed CVA6 file must not give a silently wrong shape).
# INPUTS   <rtl_cfg_pkg.sv> <bytes> <ways> <line bits>     OUTPUTS  the file, edited in place; prints the three lines
# EXAMPLE  perl dcache_shape.pl config/target/profile_perf64_axi_ours/rtl_cfg_pkg.sv 65536 4 512
# ======================================================================================================================
use strict;
use warnings;
my ($file, $bytes, $ways, $bits) = @ARGV;
die "usage: perl dcache_shape.pl <rtl_cfg_pkg.sv> <bytes> <ways> <line bits>\n" unless defined $bits;
open(my $fh, '<', $file) or die "ERROR: cannot read $file: $!\n";
my $s = do { local $/; <$fh> };
close $fh;
my %want = (DcacheByteSize => $bytes, DcacheSetAssoc => $ways, DcacheLineWidth => $bits);
for my $k (sort keys %want) {
    my $n = ($s =~ s/(\b$k:\s*unsigned'\()\d+(\))/$1$want{$k}$2/g);
    die "ERROR: $k found $n times in $file (expected 1)\n" unless $n == 1;
}
open(my $oh, '>', $file) or die "ERROR: cannot write $file: $!\n";
print $oh $s;
close $oh;
print "$_\n" for grep { /Dcache(ByteSize|SetAssoc|LineWidth)/ } split /\n/, $s;
