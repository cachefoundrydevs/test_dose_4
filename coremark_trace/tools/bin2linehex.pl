#!/usr/bin/perl
# bin2linehex.pl - program image (.bin, first byte = ROM address 0x10000) -> hex file of 512-bit lines for the dummy L2
# line memory ($readmemh, one 64-byte line per text line, 128 hex digits, byte 63 first = the line as a little-endian
# number written most significant digit first). Padded with zero bytes to a whole line.
# Usage: perl bin2linehex.pl coremark.bin rom_image.hex
use strict;
use warnings;
my ($in, $out) = @ARGV;
die "usage: perl bin2linehex.pl <in.bin> <out.hex>\n" unless defined $out;
open(my $fh, '<:raw', $in) or die "cannot read $in: $!\n";
local $/;
my $bytes = <$fh>;
close $fh;
$bytes .= "\0" x ((64 - length($bytes) % 64) % 64);
open(my $oh, '>', $out) or die "cannot write $out: $!\n";
for (my $at = 0; $at < length $bytes; $at += 64) {
    print $oh unpack('H*', scalar reverse substr($bytes, $at, 64)), "\n";
}
close $oh;
printf "%s: %d lines of 64 bytes\n", $out, length($bytes) / 64;
