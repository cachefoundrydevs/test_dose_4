#!/usr/bin/perl
# ======================================================================================================================
# elf2mem.pl - RISC-V ELF (RV64 / RV32, little endian) -> MEM file of the trace testbench (tb_trace_axi.v)
# ======================================================================================================================
# IN SIMPLE WORDS
#   The testbench plays the main memory behind the cache. It must know what is in memory before the program starts:
#   the program's code and data. This tool takes them from the ELF file and writes one text line per 64-byte line:
#        <line address hex> <line data, 128 hex digits>
#   The line data is the 64 bytes as one little-endian number written most significant digit first: byte 63 of the
#   line is the first two digits, byte 0 (the byte AT the line address) is the last two digits. This is the same
#   order as an AXI data bus (byte k = bits [8k+7:8k]) and as bin2linehex.pl.
#
# WHAT IS WRITTEN
#   Every PT_LOAD segment of the ELF: its file bytes, then zeros up to its memory size (BSS). Lines are 64-byte
#   aligned; a line only partly covered by a segment gets zeros in the rest. Lines are sorted by address. Lines no
#   segment touches are NOT written (the testbench answers them with zeros and counts them as "unknown").
#   --fill BASE:BYTES also writes zero lines for every line of that window that no segment touches (for example the
#   stack), so the testbench sees no "unknown" reads there. Both numbers hex or decimal (0x prefix = hex).
#
# USAGE    perl elf2mem.pl <program.elf> <mem.txt> [--fill 0x80000000:0x100000] [--line-bytes 64]
# OUTPUT   the MEM file; a short report on stdout (segments, lines, address range)
# EXAMPLE  perl elf2mem.pl coremark.elf mem.txt
#          -> mem.txt: 618 lines of 64 bytes, 0x80000000 .. 0x8000a83f (2 segments)
# NEEDS    perl 5 with 64-bit integers (unpack "Q<"); no RISC-V tools.
# ======================================================================================================================
use strict;
use warnings;
no warnings "portable";                                 # 64-bit hex addresses are fine on 64-bit perl

my $usage = "usage: perl elf2mem.pl <program.elf> <mem.txt> [--fill BASE:BYTES] [--line-bytes 64]\n";
my @positional;                                          # ELF file name, MEM file name
my @fill_windows;                                        # [base, bytes] pairs of --fill
my $line_bytes = 64;                                     # bytes per memory line (the cache line)
while (@ARGV) {
    my $argument = shift @ARGV;
    if ($argument eq '--fill') {
        my $window = shift @ARGV // die $usage;
        my ($base_text, $size_text) = split /:/, $window;
        die "ERROR: --fill wants BASE:BYTES, got '$window'\n" unless defined $size_text;
        push @fill_windows, [to_number($base_text), to_number($size_text)];
    } elsif ($argument eq '--line-bytes') {
        $line_bytes = to_number(shift @ARGV // die $usage);
    } else {
        push @positional, $argument;
    }
}
my ($elf_file, $mem_file) = @positional;
die $usage unless defined $mem_file;
die "ERROR: --line-bytes must be a power of two >= 8\n" if $line_bytes < 8 || ($line_bytes & ($line_bytes - 1));

# ---- number from text: 0x... = hex, else decimal ----
sub to_number {
    my ($text) = @_;
    return ($text =~ /^0x/i) ? hex($text) : $text + 0;
}

# ---- read the whole ELF ----
open(my $elf_handle, '<:raw', $elf_file) or die "ERROR: cannot read $elf_file: $!\n";
my $elf_bytes = do { local $/; <$elf_handle> };
close $elf_handle;
die "ERROR: $elf_file is not an ELF file\n" unless length($elf_bytes) >= 52 && substr($elf_bytes, 0, 4) eq "\x7fELF";
my $elf_class = ord(substr($elf_bytes, 4, 1));          # 1 = ELF32, 2 = ELF64
die "ERROR: $elf_file is not little endian\n" unless ord(substr($elf_bytes, 5, 1)) == 1;

# ---- ELF header: program header table place and size ----
my ($machine, $phoff, $phentsize, $phnum);
if ($elf_class == 2) {
    ($machine) = unpack('v', substr($elf_bytes, 18, 2));
    ($phoff) = unpack('Q<', substr($elf_bytes, 32, 8));
    ($phentsize, $phnum) = unpack('v v', substr($elf_bytes, 54, 4));
} elsif ($elf_class == 1) {
    ($machine) = unpack('v', substr($elf_bytes, 18, 2));
    ($phoff) = unpack('V', substr($elf_bytes, 28, 4));
    ($phentsize, $phnum) = unpack('v v', substr($elf_bytes, 42, 4));
} else {
    die "ERROR: unknown ELF class $elf_class\n";
}
print "warning: e_machine $machine is not RISC-V (243)\n" unless $machine == 243;

# ---- PT_LOAD segments ----
my @segments;                                            # {paddr, offset, filesz, memsz}
for my $header_idx (0 .. $phnum - 1) {
    my $at = $phoff + $header_idx * $phentsize;
    my ($p_type, $p_offset, $p_paddr, $p_filesz, $p_memsz);
    if ($elf_class == 2) {
        ($p_type, undef, $p_offset, undef, $p_paddr, $p_filesz, $p_memsz) =
            unpack('V V Q< Q< Q< Q< Q<', substr($elf_bytes, $at, 48));
    } else {
        ($p_type, $p_offset, undef, $p_paddr, $p_filesz, $p_memsz) = unpack('V V V V V V', substr($elf_bytes, $at, 24));
    }
    next unless $p_type == 1;                            # PT_LOAD only
    next if $p_memsz == 0;
    die "ERROR: segment at 0x" . sprintf('%x', $p_paddr) . " has file bytes beyond the end of the ELF\n"
        if $p_offset + $p_filesz > length $elf_bytes;
    push @segments, { paddr => $p_paddr, offset => $p_offset, filesz => $p_filesz, memsz => $p_memsz };
}
die "ERROR: no PT_LOAD segment in $elf_file\n" unless @segments;

# ---- lines: line number -> string of $line_bytes bytes (byte 0 first) ----
my %line_content;                                        # key: address / line_bytes
my $zero_line = "\0" x $line_bytes;
for my $segment (sort { $a->{paddr} <=> $b->{paddr} } @segments) {
    # the segment's bytes in memory: file bytes then BSS zeros
    my $image = substr($elf_bytes, $segment->{offset}, $segment->{filesz}) . ("\0" x ($segment->{memsz} - $segment->{filesz}));
    for (my $byte_idx = 0; $byte_idx < $segment->{memsz}; ) {
        my $address     = $segment->{paddr} + $byte_idx;
        my $line_number = int($address / $line_bytes);
        my $line_offset = $address % $line_bytes;
        my $chunk       = $line_bytes - $line_offset;    # bytes of this segment that fit in this line
        $chunk = $segment->{memsz} - $byte_idx if $chunk > $segment->{memsz} - $byte_idx;
        $line_content{$line_number} = $zero_line unless exists $line_content{$line_number};
        substr($line_content{$line_number}, $line_offset, $chunk) = substr($image, $byte_idx, $chunk);
        $byte_idx += $chunk;
    }
}
my $segment_lines = scalar keys %line_content;
my $filled_lines  = 0;
for my $window (@fill_windows) {
    my ($base, $bytes) = @$window;
    for (my $line_number = int($base / $line_bytes); $line_number * $line_bytes < $base + $bytes; $line_number++) {
        next if exists $line_content{$line_number};
        $line_content{$line_number} = $zero_line;
        $filled_lines++;
    }
}

# ---- write the MEM file ----
open(my $mem_handle, '>', $mem_file) or die "ERROR: cannot write $mem_file: $!\n";
my $elf_name = $elf_file;
$elf_name =~ s{.*[/\\]}{};
print $mem_handle "# MEM file for tb_trace_axi, made by elf2mem.pl from $elf_name\n";
print $mem_handle "# one $line_bytes-byte line per text line: <line address hex> <line data hex, byte " . ($line_bytes - 1) .
                  " first ... byte 0 last>\n";
for my $segment (@segments) {
    printf $mem_handle "# PT_LOAD paddr 0x%x filesz 0x%x memsz 0x%x\n", $segment->{paddr}, $segment->{filesz}, $segment->{memsz};
}
my @line_numbers = sort { $a <=> $b } keys %line_content;
for my $line_number (@line_numbers) {
    printf $mem_handle "%08x %s\n", $line_number * $line_bytes, unpack('H*', scalar reverse $line_content{$line_number});
}
close $mem_handle;
printf "%s: %d lines of %d bytes (%d from %d segment(s), %d zero lines from --fill), 0x%x .. 0x%x\n",
       $mem_file, scalar @line_numbers, $line_bytes, $segment_lines, scalar @segments, $filled_lines,
       $line_numbers[0] * $line_bytes, ($line_numbers[-1] + 1) * $line_bytes - 1;
