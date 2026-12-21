#!/usr/bin/perl
# ======================================================================================================================
# check_shape.pl - way 9: is the BlackParrot L1 D-cache shape legal (before a build), and did the run use it (after)?
# ======================================================================================================================
# IN SIMPLE WORDS
#   rules  Before a build (seconds instead of a long Verilator compile): the rules the sources state for bp_be_dcache.
#          Each rule is quoted from the source it comes from:
#            R1 page offset: VIPT cache, set index + block offset bits <= 12 (bp_be_dcache.sv: ctag_vbits_lp =
#               page_offset_width_gp - (block_offset_width_lp + sindex_width_lp) must not be negative;
#               page_offset_width_gp = 12 in bp_common_rv64_pkgdef.svh)
#            R2 ways 1..8, power of two (bp_be_dcache.sv header "1-8 way set-associative"; bsg_lru_pseudo_tree)
#            R3 block 64..512 bits (header "64-512 bit block size"), sets a power of two
#            R4 bank width = block / assoc >= 64 (header "bank_width = block_width / assoc >= dword_width")
#            R5 fill width a multiple of the bank width and <= block width (bp_nonsynth_if_verif.sv $error lines)
#          64 KB / 4 / 64 B fails R1 (256 sets: 8 + 6 = 14 bits > 12): printed as the reason.
#   log    After a run: the log must contain the monitor's "SB_SHAPE dcache sets=.. assoc=.. block_bits=.." line
#          (printed at time 0 from the elaborated parameters) with the expected values, and BlackParrot's own
#          "L1 D-Cache Total Size: N KB" line (bp_nonsynth_if_verif.sv) must agree when present.
# INPUTS   check_shape.pl rules <sets> <assoc> <block_bits> <fill_bits>
#          check_shape.pl log <log.txt> <sets> <assoc> <block_bits>
# OUTPUTS  key=value lines on stdout; last line result=ok|FAIL; exit 0 = ok, 1 = FAIL
# EXAMPLE  perl config/check_shape.pl rules 64 8 512 128      (upstream default: ok)
#          perl config/check_shape.pl rules 256 4 512 128     (64 KB / 4 / 64 B: FAIL, R1)
#          perl config/check_shape.pl log out/log.txt 64 8 512
# ======================================================================================================================
use strict;
use warnings;

my $mode = shift @ARGV // '';
sub lg2 { my $v = shift; my $l = 0; $l++ while (1 << $l) < $v; return $l; }
sub pow2 { my $v = shift; return $v > 0 && ($v & ($v - 1)) == 0; }

if ($mode eq 'rules') {
    die "usage: perl check_shape.pl rules <sets> <assoc> <block_bits> <fill_bits>\n" unless @ARGV == 4;
    my ($sets, $assoc, $block, $fill) = @ARGV;
    my @fail;
    my $bank = $assoc ? int($block / $assoc) : 0;
    # block offset bits = log2(block bytes) (bp_be_dcache: bindex + byte offset within a bank = log2(block/8))
    my $block_offset = lg2($block / 8);
    my $sindex = lg2($sets);
    printf "shape=%d KB / %d ways / %d B lines (%d sets, bank %d bits, fill %d bits)\n",
           $sets * $assoc * $block / 8192, $assoc, $block / 8, $sets, $bank, $fill;
    printf "index_bits=%d block_offset_bits=%d page_offset_bits=12\n", $sindex, $block_offset;
    push @fail, "R1 set index + block offset = " . ($sindex + $block_offset) . " bits > 12 (VIPT, ctag_vbits_lp < 0): max sets "
               . (4096 / ($block / 8)) . " for this line size" if $sindex + $block_offset > 12;
    push @fail, "R2 ways $assoc not in 1..8 or not a power of two" unless pow2($assoc) && $assoc <= 8;
    push @fail, "R3 block $block bits not in 64..512 or not a power of two" unless pow2($block) && $block >= 64 && $block <= 512;
    push @fail, "R3 sets $sets not a power of two" unless pow2($sets);
    push @fail, "R4 bank width $bank < 64" if $bank < 64;
    push @fail, "R5 fill $fill not a multiple of bank $bank or > block $block" if !$bank || $fill % $bank || $fill > $block;
    print "rule_fail=$_\n" for @fail;
    print "result=" . (@fail ? 'FAIL' : 'ok') . "\n";
    exit(@fail ? 1 : 0);
} elsif ($mode eq 'log') {
    die "usage: perl check_shape.pl log <log.txt> <sets> <assoc> <block_bits>\n" unless @ARGV == 4;
    my ($log, $sets, $assoc, $block) = @ARGV;
    my ($shape, $total) = ('', '');
    open(my $l, '<', $log) or do { print "log=MISSING ($log)\nresult=FAIL\n"; exit 1; };
    while (<$l>) {
        s/\r?\n$//;
        $shape = $1 if /(SB_SHAPE dcache .*)$/;
        $total = $1 if /L1 D-Cache Total Size:\s*(\d+)\s*KB/;
    }
    close $l;
    my $kb = $sets * $assoc * $block / 8192;
    print "expected=sets=$sets assoc=$assoc block_bits=$block ($kb KB)\n";
    print "elaboration_line=" . ($shape || 'MISSING') . "\n";
    my $ok = ($shape =~ /sets=(\d+) assoc=(\d+) block_bits=(\d+)/ && $1 == $sets && $2 == $assoc && $3 == $block) ? 1 : 0;
    print "elaboration_check=" . ($ok ? 'ok' : 'FAIL') . "\n";
    if ($total ne '') {
        my $t_ok = ($total == $kb);
        print "bp_if_verif_total_kb=$total (" . ($t_ok ? 'equal' : 'DIFFERS') . ")\n";
        $ok = 0 unless $t_ok;
    } else {
        print "bp_if_verif_total_kb=not_found (WARNING only)\n";
    }
    print "result=" . ($ok ? 'ok' : 'FAIL') . "\n";
    exit($ok ? 0 : 1);
}
die "usage: perl check_shape.pl rules <sets> <assoc> <block_bits> <fill_bits>\n" .
    "       perl check_shape.pl log <log.txt> <sets> <assoc> <block_bits>\n";
