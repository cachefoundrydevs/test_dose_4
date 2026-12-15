#!/usr/bin/perl
# spike2trace.pl - Spike commit log (--log-commits) -> data access trace for tb_coremark_trace.v
#
# Input lines of interest (Spike commit log, one retired instruction per line):
#   core   0: 3 0x<pc> (0x<insn>) x<rd> 0x<value> ... mem 0x<addr>                 load  (rd value = loaded value)
#   core   0: 3 0x<pc> (0x<insn>) mem 0x<addr> 0x<data>                           store
# The access size and sign come from the instruction (opcode 0x03 load / 0x23 store, funct3). Only 32-bit encodings are
# expected (built without the C extension).
#
# Output, one access per line, all fields hexadecimal except the first:
#   <L|S> <addr> <size 0..3> <data> <pc> <cacheable 0/1> <check 0/1>
#   data  = store data (low bytes of the access) or the value the load must return (zero-extended to its size)
#   check = 1 if the load value is known (rd != x0)
#   cacheable = 0 for 0x1000_0000 .. 0x1FFF_FFFF (the peripheral range of the SoC), else 1
# Only accesses from the start address on are kept (the ISA simulator's own boot ROM at 0x1000 is skipped).
# Usage: perl spike2trace.pl spike.log trace.txt
use strict;
use warnings;
my ($in, $out) = @ARGV;
die "usage: perl spike2trace.pl <spike.log> <trace.txt>\n" unless defined $out;
open(my $fh, '<', $in) or die "cannot read $in: $!\n";
open(my $oh, '>', $out) or die "cannot write $out: $!\n";
my ($loads, $stores, $nc, $unchecked) = (0, 0, 0, 0);
while (my $line = <$fh>) {
    next unless $line =~ /^core\s+\d+:\s+\d+\s+0x([0-9a-f]+)\s+\(0x([0-9a-f]+)\)(.*)$/;
    my ($pc_hex, $insn_hex, $rest) = ($1, $2, $3);
    next unless $rest =~ /\bmem 0x([0-9a-f]+)(?:\s+0x([0-9a-f]+))?/;
    my ($addr_hex, $store_hex) = ($1, $2);
    my $pc = hex $pc_hex;
    next if $pc < 0x10000;                                   # the ISA simulator's boot ROM
    my $insn   = hex $insn_hex;
    my $opcode = $insn & 0x7f;
    my $funct3 = ($insn >> 12) & 7;
    my $size   = $funct3 & 3;
    my $bytes  = 1 << $size;
    my $addr   = hex $addr_hex;
    my $cacheable = ($addr >= 0x10000000 && $addr <= 0x1FFFFFFF) ? 0 : 1;
    $nc++ unless $cacheable;
    my $data_hex;
    my $check = 1;
    if ($opcode == 0x23) {                                   # store
        next unless defined $store_hex;
        $data_hex = substr(('0' x 16) . $store_hex, -16);
        $data_hex = ('0' x (16 - 2 * $bytes)) . substr($data_hex, 16 - 2 * $bytes);
        print $oh sprintf("S %x %d %s %x %d %d\n", $addr, $size, $data_hex, $pc, $cacheable, 1);
        $stores++;
    } elsif ($opcode == 0x03) {                              # load
        if ($rest =~ /\bx(\d+)\s+0x([0-9a-f]+)/ && $1 != 0) {
            $data_hex = substr(('0' x 16) . $2, -16);
            $data_hex = ('0' x (16 - 2 * $bytes)) . substr($data_hex, 16 - 2 * $bytes);
        } else {
            $data_hex = '0' x 16; $check = 0; $unchecked++;
        }
        print $oh sprintf("L %x %d %s %x %d %d\n", $addr, $size, $data_hex, $pc, $cacheable, $check);
        $loads++;
    }
}
close $oh;
print "trace: $loads loads ($unchecked not checked), $stores stores, $nc non-cacheable\n";
