#!/usr/bin/perl
# ======================================================================================================================
# bin2mem.pl - way 9: flat image (from 0x8000_0000) -> the $readmemh file BlackParrot's DRAM model loads (+init_mem=)
# ======================================================================================================================
# IN SIMPLE WORDS
#   BlackParrot's own flow makes prog.mem with two objcopy calls (mk/Makefile.collateral):
#       objcopy -I elf64-little prog.riscv -O binary prog.bin ;  objcopy -I binary prog.bin -O verilog prog.mem
#   i.e. "@00000000" and then the bytes as hex, 16 per line, byte 0 = address 0x8000_0000 (bp_nonsynth_dram keeps
#   `logic [7:0] mem [int]` and cuts the DMA address to 26 bits, so offset 0 is the DRAM base). This script writes the
#   same format from the flat image of common/elf_tool.pl, so no RISC-V or host objcopy is needed.
#   It also prints the byte count and a simple checksum (sum of all bytes, mod 2^32) for the log.
# INPUTS   bin2mem.pl <image.bin> <prog.mem> [--max-bytes N]   (N default 0x4000000 = the 64 MB of bp_nonsynth_dram)
# OUTPUTS  <prog.mem>; stdout: image_bytes=..., image_byte_sum=..., mem_lines=...; exit 1 if the image is too big
# EXAMPLE  perl config/bin2mem.pl out/image.bin out/prog.mem
# ======================================================================================================================
use strict;
use warnings;

my @pos;
my $max = 0x4000000;
while (@ARGV) {
    my $a = shift @ARGV;
    if ($a eq '--max-bytes') { $max = shift @ARGV; $max = oct($max) if $max =~ /^0/; }
    else { push @pos, $a; }
}
die "usage: perl bin2mem.pl <image.bin> <prog.mem> [--max-bytes N]\n" unless @pos == 2;
my ($in, $out) = @pos;
open(my $f, '<:raw', $in) or die "ERROR: cannot read $in: $!\n";
local $/;
my $bytes = <$f>;
close $f;
$bytes = '' unless defined $bytes;
my $n = length $bytes;
die "ERROR: image is empty\n" unless $n;
die sprintf("ERROR: image %d bytes > DRAM model %d bytes\n", $n, $max) if $n > $max;
open(my $o, '>', $out) or die "ERROR: cannot write $out: $!\n";
print $o "\@00000000\n";
my ($sum, $lines) = (0, 0);
for (my $i = 0; $i < $n; $i += 16) {
    my @b = unpack('C*', substr($bytes, $i, 16));
    $sum = ($sum + $_) % 4294967296 for @b;
    print $o join(' ', map { sprintf('%02X', $_) } @b), "\n";
    $lines++;
}
close $o;
print "image_bytes=$n\nimage_byte_sum=$sum\nmem_lines=$lines\n";
