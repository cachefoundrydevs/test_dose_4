#!/usr/bin/perl
# ======================================================================================================================
# make_image.pl - way 12: the flat ELF image -> "mem.image", the file OpenPiton's memory model reads at start
# ======================================================================================================================
# IN SIMPLE WORDS  OpenPiton's simulated DRAM is a C++ model (piton/tools/pli/iop/bw_lib.c read_mem, called through
#                  init_jbus_model_call("mem.image") by piton/tools/verilator/my_top.cpp). It reads a text file: a line
#                  "@<hex address>" and then lines of hex bytes in memory order. This script writes that file from the
#                  flat image (common/elf_tool.pl image: PT_LOAD bytes from 0x8000_0000), exactly like OpenPiton's own
#                  piton/tools/bin/rv64_img does from an ELF:
#                    objcopy -O binary diag.exe diag.o            -> here: the image from elf_tool.pl (same bytes)
#                    truncate diag.o -s +(128 - size % 128)       -> zero padding to the next 128-byte boundary
#                    printf "\n@0000000080000000\t// Section ..." -> the same header line
#                    xxd -g 8 -c 32 | awk '{print $2,$3,$4,$5}'   -> 32 bytes per line, 4 groups of 16 hex digits,
#                                                                    bytes in FILE order (xxd does not swap)
#                  No byte swapping here: the memory model is big-endian by address (bw_lib.c get_eight_byte), and the
#                  CVA6 wrapper swaps (ariane_verilog_wrap.sv SwapEndianess = 1). rv64_img does the same.
#                  NOTE rv64_img pads with 128 - size % 128 bytes, i.e. a FULL 128 bytes when the size is already a
#                  multiple of 128. This script does the same, so the padded size equals rv64_img's.
#                  Why the padding matters: read_mem only stores full 64-byte chunks (a trailing partial chunk is
#                  dropped unless another "@" line follows); a multiple of 128 is always a multiple of 64.
#                  Bytes not in the file (bss, stack) read as 0 (iob_main.cc read_64b_call: line not found -> 0).
#                  Also prints the load checksum that config/sb_monitor.v recomputes from the memory model itself through
#                  read_64b_call (load check; same definition as way 6):
#                    sum over every padded image byte of byte * ((offset mod 65521) + 1), mod 2^32 (offset from the base)
#                  and reads its own output back with the parsing rules of bw_lib.c read_mem (readback check).
# INPUTS   make_image.pl <image.bin> <out mem.image> [--base HEX] [--pad N]
#            --base  address of the first byte (default 80000000 = the DRAM base of OpenPiton+Ariane)
#            --pad   padding granule in bytes (default 128, as rv64_img)
# OUTPUTS  <out mem.image>; stdout key=value: image_bytes, padded_bytes, image_lines, base, load_checksum, readback
#          (exit 1 if the readback differs)
# EXAMPLE  perl config/make_image.pl out/image.bin out/mem.image --base 80000000
# NOT RUN in a simulation yet (offline only: perl -c and a synthetic image).
# ======================================================================================================================
use strict;
use warnings;
no warnings 'portable';                                     # 40-bit addresses in hex()

my ($in, $out, @opt) = @ARGV;
die "usage: perl make_image.pl <image.bin> <out mem.image> [--base HEX] [--pad N]\n" unless defined $out;
my ($base, $pad) = (0x80000000, 128);
while (@opt) {
    my $o = shift @opt;
    if    ($o eq '--base') { my $v = shift @opt; $v =~ s/^0x//i; $base = hex($v); }
    elsif ($o eq '--pad')  { $pad = shift @opt; die "ERROR: --pad must be a positive multiple of 64\n" unless $pad =~ /^\d+$/ && $pad > 0 && $pad % 64 == 0; }
    else { die "ERROR: unknown option $o\n"; }
}
die sprintf("ERROR: base 0x%x is not 64-byte aligned (the memory model keys 64-byte lines)\n", $base) if $base % 64;

# ---- 1. read and pad (rv64_img: truncate +(pad - size % pad), so always at least 1 byte, up to a full granule) ----
open(my $ih, '<:raw', $in) or die "ERROR: cannot read $in: $!\n";
my $img = do { local $/; <$ih> };
close $ih;
$img = '' unless defined $img;
my $image_bytes = length $img;
die "ERROR: empty image $in\n" if $image_bytes == 0;
$img .= "\0" x ($pad - $image_bytes % $pad);
my $padded = length $img;

# ---- 2. write: header line as rv64_img, then 32 bytes per line as 4 x 16 hex digits (memory order) ----
open(my $oh, '>', $out) or die "ERROR: cannot write $out: $!\n";
binmode $oh;                                                # LF line endings on every system
printf $oh "\n\@%016x\t// Section '.RED_SEC', segment 'text'\n", $base;
my $lines = 0;
for (my $off = 0; $off < $padded; $off += 32) {
    my @group = map { unpack('H*', substr($img, $off + 8 * $_, 8)) } 0 .. 3;
    print $oh join(' ', @group), "\n";
    $lines++;
}
close $oh;

# ---- 3. load checksum (sb_monitor.v computes the same from read_64b_call over padded_bytes) ----
my $checksum = 0;
for my $i (0 .. $padded - 1) {
    my $b = ord(substr($img, $i, 1));
    next unless $b;
    $checksum = ($checksum + $b * (($i % 65521) + 1)) % 4294967296;
}

# ---- 4. readback with the rules of bw_lib.c read_mem: "@" sets the address (low 6 bits = start inside the chunk),
#         hex pairs accumulate, every full 64 bytes become one line keyed by (address >> 6) ----
my %mem;                                                    # 64-byte line number -> 64 bytes
open(my $rh, '<', $out) or die "ERROR: cannot reread $out: $!\n";
my ($addr, $acc) = (0, '');
while (my $l = <$rh>) {
    $l =~ s/\r?\n$//;
    $l =~ s{//.*$}{};                                       # comment part (read_mem cuts the line at "/")
    next if $l =~ /^\s*$/;
    if ($l =~ /\@([0-9a-fA-F]+)/) {
        die "ERROR: readback: data left over before a new address line\n" if length $acc;
        $addr = hex($1);
        $acc = "\0" x ($addr & 0x3f);                       # cidx = addr & 0x3f, as read_mem
        $addr &= ~0x3f;
        next;
    }
    (my $hex = $l) =~ s/\s+//g;
    $acc .= pack('H*', $hex);
    while (length($acc) >= 64) {
        $mem{$addr >> 6} = substr($acc, 0, 64, '');
        $addr += 64;
    }
}
close $rh;
my $readback = 'ok';
for (my $off = 0; $off < $padded; $off += 64) {
    my $line = $mem{($base + $off) >> 6};
    if (!defined $line || $line ne substr($img, $off, 64)) { $readback = sprintf('MISMATCH at 0x%x', $base + $off); last; }
}
$readback = 'MISMATCH (bytes left over after the last full 64-byte line)' if $readback eq 'ok' && length $acc;

printf "image_bytes=%d\npadded_bytes=%d\nimage_lines=%d\nbase=0x%x\nload_checksum=%u\nreadback=%s\n",
       $image_bytes, $padded, $lines, $base, $checksum, $readback;
exit($readback eq 'ok' ? 0 : 1);
