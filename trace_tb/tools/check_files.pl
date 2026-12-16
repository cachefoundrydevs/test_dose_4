#!/usr/bin/perl
# ======================================================================================================================
# check_files.pl - checks an ACCESS file + MEM file pair BEFORE a (long) simulation of tb_trace_axi.v
# ======================================================================================================================
# IN SIMPLE WORDS
#   The testbench needs two text files: the ACCESS file (the loads and stores in program order) and the MEM file (what
#   memory holds at the start). This tool reads both, checks every line's format, and then REPLAYS the accesses on a
#   simple byte memory in perl (the same rules the testbench's AXI memory uses):
#     - memory starts as the MEM file; bytes not in it read as 0 (the testbench does the same)
#     - a store writes its bytes; a load reads its bytes
#     - every load with check = 1 must read exactly the value written in the ACCESS file
#   If this replay fails, the files do not belong together (wrong MEM file, wrong byte order, missing data) and the
#   simulation would fail too, without the cache being wrong. If it passes, any data error in the simulation is the
#   cache's (or the testbench's) fault.
#   It also lists "gaps": loads of bytes that are neither in the MEM file nor written by an earlier store. They read 0
#   (as in Spike, whose memory starts at zero); usually stack or heap. They are a warning, not an error.
#
# FORMATS (see README.md)
#   ACCESS: <L|S> <addr hex> <size 0..3> <data hex> <pc hex> <cacheable 0/1> <check 0/1>    ('#' lines = comments)
#   MEM   : <line address hex, 64-byte aligned> <line data hex, up to 128 digits, byte 63 first ... byte 0 last>
#
# USAGE    perl check_files.pl <access.txt> <mem.txt> [--max-report N] [--strict] [--line-bytes 64]
#            --max-report N   print at most N examples of each problem (default 10)
#            --strict         gaps count as errors (exit 1)
# OUTPUT   key=value summary lines and examples; exit 0 = usable pair, 1 = errors found, 2 = usage / file problem
# EXAMPLE  perl check_files.pl access.txt mem.txt
#            -> mem_lines=618 ... loads_checked=110361 value_mismatches=0 ... status=OK
# ======================================================================================================================
use strict;
use warnings;
no warnings "portable";                                 # 64-bit hex addresses are fine on 64-bit perl

my $usage = "usage: perl check_files.pl <access.txt> <mem.txt> [--max-report N] [--strict] [--line-bytes 64]\n";
my @positional;                                          # ACCESS file, MEM file
my $max_report = 10;                                     # examples printed per problem kind
my $strict     = 0;                                      # 1 = gaps are errors
my $line_bytes = 64;                                     # bytes per memory line
while (@ARGV) {
    my $argument = shift @ARGV;
    if    ($argument eq '--max-report') { $max_report = shift(@ARGV) // die $usage; }
    elsif ($argument eq '--strict')     { $strict = 1; }
    elsif ($argument eq '--line-bytes') { $line_bytes = shift(@ARGV) // die $usage; }
    else                                { push @positional, $argument; }
}
my ($access_file, $mem_file) = @positional;
unless (defined $mem_file) { print STDERR $usage; exit 2; }
my $line_digits = $line_bytes * 2;                       # hex digits of a full line

my %problem_count;                                       # problem kind -> count
sub report {                                             # count a problem, print the first examples
    my ($kind, $text) = @_;
    $problem_count{$kind}++;
    print "$kind: $text\n" if $problem_count{$kind} <= $max_report;
}

# ---- 1. MEM file -> byte memory (line number -> string of line_bytes bytes, byte 0 first) ----
my %memory_line;                                         # the replay memory, one entry per line
my %line_from_file;                                      # 1 = line given by the MEM file (for the gap check)
my ($mem_lines, $mem_lowest, $mem_highest) = (0, undef, undef);
open(my $mem_handle, '<', $mem_file) or do { print STDERR "ERROR: cannot read $mem_file: $!\n"; exit 2; };
while (my $text = <$mem_handle>) {
    $text =~ s/\r?\n$//;
    next if $text =~ /^\s*(#|$)/;
    my ($address_text, $data_text, $extra) = split ' ', $text;
    if (!defined $data_text || $address_text !~ /^(0x)?[0-9a-fA-F]+$/ || $data_text !~ /^[0-9a-fA-F]+$/
        || length($data_text) > $line_digits || (defined $extra && $extra !~ /^#/)) {
        report('mem_format', "$mem_file line $.: '$text'");
        next;
    }
    my $address = hex $address_text;
    if ($address % $line_bytes) { report('mem_unaligned', sprintf("%s line %d: address 0x%x is not %d-byte aligned", $mem_file, $., $address, $line_bytes)); next; }
    my $line_number = $address / $line_bytes;
    report('mem_duplicate', sprintf("%s line %d: line 0x%x given again (the later one wins)", $mem_file, $., $address))
        if $line_from_file{$line_number};
    # the data is a little-endian number written most significant digit first: pad, pack, reverse -> byte 0 first
    $memory_line{$line_number}    = scalar reverse pack('H*', ('0' x ($line_digits - length $data_text)) . $data_text);
    $line_from_file{$line_number} = 1;
    $mem_lines++;
    $mem_lowest  = $address if !defined $mem_lowest  || $address < $mem_lowest;
    $mem_highest = $address if !defined $mem_highest || $address > $mem_highest;
}
close $mem_handle;
printf "mem_lines=%d\nmem_range=0x%x..0x%x\n", $mem_lines, $mem_lowest // 0, defined $mem_highest ? $mem_highest + $line_bytes - 1 : 0;

# contiguous address ranges of the MEM file (a short picture of what it covers)
my @sorted_lines = sort { $a <=> $b } keys %line_from_file;
my @ranges;                                              # [first line, last line]
for my $line_number (@sorted_lines) {
    if (@ranges && $ranges[-1][1] + 1 == $line_number) { $ranges[-1][1] = $line_number; }
    else { push @ranges, [$line_number, $line_number]; }
}
printf "mem_ranges=%d\n", scalar @ranges;
for my $range_idx (0 .. $#ranges) {
    last if $range_idx >= $max_report;
    printf "  mem_range %d: 0x%x..0x%x (%d lines)\n", $range_idx, $ranges[$range_idx][0] * $line_bytes,
           ($ranges[$range_idx][1] + 1) * $line_bytes - 1, $ranges[$range_idx][1] - $ranges[$range_idx][0] + 1;
}

# ---- 2. ACCESS file replay ----
my %byte_written;                                        # "address" -> 1: byte written by a store of the trace
my ($accesses, $loads, $stores, $noncacheable, $loads_checked, $loads_unchecked) = (0, 0, 0, 0, 0, 0);
my ($gap_loads, $mismatches, $lowest_access, $highest_access) = (0, 0, undef, undef);
my %gap_lines;                                           # line number -> 1: line read with gap bytes
my $end_markers = 0;                                     # stores with data 3 (hit monitor END marker shape)
open(my $access_handle, '<', $access_file) or do { print STDERR "ERROR: cannot read $access_file: $!\n"; exit 2; };
while (my $text = <$access_handle>) {
    $text =~ s/\r?\n$//;
    next if $text =~ /^\s*(#|$)/;
    my @fields = split ' ', $text;
    if (@fields < 7 || $fields[0] !~ /^[LSls]$/ || $fields[1] !~ /^(0x)?[0-9a-fA-F]+$/ || $fields[2] !~ /^[0-3]$/
        || $fields[3] !~ /^(0x)?[0-9a-fA-F]{1,16}$/ || $fields[4] !~ /^(0x)?[0-9a-fA-F]+$/
        || $fields[5] !~ /^[01]$/ || $fields[6] !~ /^[01]$/ || (@fields > 7 && $fields[7] !~ /^#/)) {
        report('access_format', "$access_file line $.: '$text'");
        next;
    }
    my ($kind, $address, $size, $data, $cacheable, $check) =
        (uc $fields[0], hex $fields[1], $fields[2], hex $fields[3], $fields[5], $fields[6]);
    my $bytes = 1 << $size;                              # access size in bytes
    $accesses++;
    $noncacheable++ unless $cacheable;
    $lowest_access  = $address if !defined $lowest_access  || $address < $lowest_access;
    $highest_access = $address if !defined $highest_access || $address > $highest_access;
    report('access_unaligned', sprintf("%s line %d: %s 0x%x size %d is not aligned to its size", $access_file, $., $kind, $address, $bytes))
        if $address % $bytes;
    my $line_number = int($address / $line_bytes);
    report('access_crosses_line', sprintf("%s line %d: %s 0x%x size %d crosses a %d-byte line", $access_file, $., $kind, $address, $bytes, $line_bytes))
        if int(($address + $bytes - 1) / $line_bytes) != $line_number;
    my $value_mask = ($bytes == 8) ? 0xFFFFFFFFFFFFFFFF : ((1 << (8 * $bytes)) - 1);
    if ($kind eq 'S') {
        $stores++;
        $end_markers++ if $data == 3 && $size == 3;
        for my $byte_idx (0 .. $bytes - 1) {
            my $byte_address = $address + $byte_idx;
            my $byte_line    = int($byte_address / $line_bytes);
            $memory_line{$byte_line} = "\0" x $line_bytes unless exists $memory_line{$byte_line};
            substr($memory_line{$byte_line}, $byte_address % $line_bytes, 1) = chr(($data >> (8 * $byte_idx)) & 0xFF);
            $byte_written{$byte_address} = 1;
        }
    } else {
        $loads++;
        my ($value, $gap) = (0, 0);                      # value read from the replay memory; 1 = a byte from nowhere
        for my $byte_idx (0 .. $bytes - 1) {
            my $byte_address = $address + $byte_idx;
            my $byte_line    = int($byte_address / $line_bytes);
            my $byte_value   = exists $memory_line{$byte_line} ? ord(substr($memory_line{$byte_line}, $byte_address % $line_bytes, 1)) : 0;
            $value |= $byte_value << (8 * $byte_idx);
            $gap = 1 unless $line_from_file{$byte_line} || $byte_written{$byte_address};
        }
        if ($gap) {
            $gap_loads++;
            $gap_lines{$line_number} = 1;
            report('gap', sprintf("%s line %d: load 0x%x size %d pc %s reads bytes not in MEM and not stored before (read as 0)",
                                  $access_file, $., $address, $bytes, $fields[4]));
        }
        if ($check) {
            $loads_checked++;
            if (($value & $value_mask) != ($data & $value_mask)) {
                $mismatches++;
                report('value_mismatch', sprintf("%s line %d: load 0x%x size %d pc %s: ACCESS file says 0x%x, MEM + earlier stores give 0x%x",
                                                 $access_file, $., $address, $bytes, $fields[4], $data & $value_mask, $value & $value_mask));
            }
        } else {
            $loads_unchecked++;
        }
    }
}
close $access_handle;

# ---- 3. summary ----
printf "accesses=%d\nloads=%d\nstores=%d\nnoncacheable=%d\n", $accesses, $loads, $stores, $noncacheable;
printf "access_range=0x%x..0x%x\n", $lowest_access // 0, $highest_access // 0;
printf "loads_checked=%d\nloads_unchecked=%d\nvalue_mismatches=%d\n", $loads_checked, $loads_unchecked, $mismatches;
printf "gap_loads=%d\ngap_lines=%d\n", $gap_loads, scalar keys %gap_lines;
printf "end_marker_shaped_stores=%d\n", $end_markers;
my @error_kinds = grep { $problem_count{$_} } qw(mem_format mem_unaligned access_format access_crosses_line value_mismatch);
push @error_kinds, 'gap' if $strict && $problem_count{gap};
for my $kind (sort keys %problem_count) { printf "problem_%s=%d\n", $kind, $problem_count{$kind}; }
if ($accesses == 0) { print "status=FAIL (no access in $access_file)\n"; exit 1; }
if (@error_kinds) { print "status=FAIL (" . join(', ', @error_kinds) . ")\n"; exit 1; }
print "status=OK" . (($problem_count{gap} // 0) ? " (with gaps: they read 0, as in Spike)" : "") . "\n";
exit 0;
