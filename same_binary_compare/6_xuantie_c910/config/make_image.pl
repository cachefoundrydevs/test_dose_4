#!/usr/bin/perl
# ======================================================================================================================
# make_image.pl - way 6: the flat ELF image + a small boot stub -> one hex file for the smart_run SRAM model
# ======================================================================================================================
# PURPOSE  The smart_run SRAM (f_spsram_large) is 16 byte-wide RAMs ram0..ram15 of 2^21 rows (32 MB); row r holds bytes
#          16r .. 16r+15, ram k = byte k (AXI little endian: rdata[8k+7:8k], f_spsram_large.v:176-191). The testbench
#          (tb_same_binary.v) reads this file with $readmemh into a 128-bit array (bit 8k+7:8k = byte k) and copies it.
#            program  image.bin (common/elf_tool.pl image: PT_LOAD bytes from 0x8000_0000) at SRAM offset 0; the bus
#                     address 0x8000_0000 reaches SRAM offset 0 through the interconnect overlay (mem_addr[24:4])
#            stub     at --stub-offset (default 0xfff000 = BOOT_ADDR, the reset vector): the T-Head CSR setup of
#                     smart_run's own crt0.s (tests/lib/crt0.s) that a CVA6-style ELF never does, then a jump to
#                     0x8000_0000. Like CVA6's boot ROM it is NOT part of the program image (the image hash is unchanged).
#                     --boot reset: mxstatus |= 0x638000 (MM misaligned, UCME, CLINTEE, MAEE, THEADISAEE: as crt0),
#                                   msmpr |= 1, mcor |= 0x70013 (invalidate I/D cache, BHT, BTB, IBP), mhcr |= 0x11ff
#                                   (I/D cache on, write allocate, write back, branch predictors on); mhint and mccr2 are
#                                   NOT written = L1D / L2 prefetchers off (reset values, ct_cp0_regs.v:2975-2992)
#                     --boot crt0:  the same + mhint |= 0x6e30c (L1D prefetch on, distance 3, AMR, I prefetch, L2
#                                   prefetch) and mccr2 |= 0xe0000009 (L2 TLB / instruction prefetch): crt0.s exactly
#                     a0 = a1 = 0 (hart 0), t0 = 1 << 31, jr t0 (lui 0x80000 would sign-extend on RV64)
#          Also prints the checksum the testbench recomputes from the SRAM after loading (load check):
#            sum over every image byte of byte * ((offset mod 65521) + 1), mod 2^32 (offset = SRAM byte offset)
# INPUTS   make_image.pl <image.bin> <out.hex> [--boot reset|crt0] [--stub-offset HEX] [--program-limit-bytes N]
#          make_image.pl --selftest      (encoder checked against known RV64 encodings; exit 1 on a mismatch)
# OUTPUTS  <out.hex> ("@row" + one 32-hex-digit line per 16-byte row), stdout key=value: image_bytes, image_rows,
#          stub_offset, stub_words, stub_<i>=<hex word> <text>, load_checksum
# EXAMPLE  perl make_image.pl image.bin image.hex --boot reset
# ======================================================================================================================
use strict;
use warnings;
no warnings 'portable';                                     # 64-bit constants in the self test

# ---- RV64 encoders (base ISA formats) ----
my %reg_number = (zero => 0, t0 => 5, a0 => 10, a1 => 11);
sub encode_lui   { my ($rd, $upper20) = @_; return (($upper20 & 0xfffff) << 12) | ($rd << 7) | 0x37; }
sub encode_itype { my ($funct3, $rd, $rs1, $imm12) = @_; return (($imm12 & 0xfff) << 20) | ($rs1 << 15) | ($funct3 << 12) | ($rd << 7) | 0x13; }
sub encode_addi  { my ($rd, $rs1, $imm12) = @_; return encode_itype(0, $rd, $rs1, $imm12); }
sub encode_slli  { my ($rd, $rs1, $shift) = @_; return encode_itype(1, $rd, $rs1, $shift & 0x3f); }
sub encode_srli  { my ($rd, $rs1, $shift) = @_; return encode_itype(5, $rd, $rs1, $shift & 0x3f); }
sub encode_csrrs { my ($csr, $rs1) = @_; return ($csr << 20) | ($rs1 << 15) | (2 << 12) | 0x73; }        # csrs csr, rs1
sub encode_csrrsi{ my ($csr, $uimm) = @_; return ($csr << 20) | (($uimm & 0x1f) << 15) | (6 << 12) | 0x73; } # csrsi
sub encode_jalr  { my ($rd, $rs1, $imm12) = @_; return (($imm12 & 0xfff) << 20) | ($rs1 << 15) | ($rd << 7) | 0x67; }

# load a 32-bit unsigned constant into t0 (zero-extended to 64 bits) -> list of [word, text]
sub load_constant_t0 {
    my ($value) = @_;
    my $t0 = $reg_number{t0};
    my $upper = (($value + 0x800) >> 12) & 0xfffff;
    my $lower = $value - ((($value + 0x800) >> 12) << 12);          # -2048 .. 2047
    my @code = ([encode_lui($t0, $upper), sprintf('lui t0, 0x%x', $upper)]);
    if ($value >= 0x80000000) {                                     # lui sign-extends bit 31 on RV64: clear bits 63:32
        push @code, [encode_slli($t0, $t0, 32), 'slli t0, t0, 32'], [encode_srli($t0, $t0, 32), 'srli t0, t0, 32'];
    }
    push @code, [encode_addi($t0, $t0, $lower), "addi t0, t0, $lower"] if $lower != 0;
    return @code;
}

# ---- T-Head CSR numbers (ct_cp0_regs.v:1314-1328) ----
my %csr = (mxstatus => 0x7c0, mhcr => 0x7c1, mcor => 0x7c2, mccr2 => 0x7c3, mhint => 0x7c5, msmpr => 0x7f3);

sub boot_stub {
    my ($boot) = @_;
    my $t0 = $reg_number{t0};
    my @code;
    my $set = sub { my ($name, $value) = @_; push @code, load_constant_t0($value), [encode_csrrs($csr{$name}, $t0), "csrs $name, t0"]; };
    $set->(mxstatus => 0x638000);                                   # crt0.s: mxstatus |= 0x400000, 0x8000, 0x638000
    push @code, [encode_csrrsi($csr{msmpr}, 1), 'csrsi msmpr, 1'];
    $set->(mcor  => 0x70013);                                       # invalidate I + D caches, BHT, BTB, IBP
    $set->(mhcr  => 0x11ff);                                        # IE DE WA WB RS BPE BTB IBPE WBR L0BTB
    if ($boot eq 'crt0') {
        $set->(mhint => 0x6e30c);                                   # L1D prefetch on (bit 2), AMR, L2 prefetch (bit 15)
        $set->(mccr2 => 0xe0000009);                                # L2: TLB / instruction prefetch
    }
    push @code, [encode_addi($reg_number{a0}, 0, 0), 'li a0, 0 (hart 0)'], [encode_addi($reg_number{a1}, 0, 0), 'li a1, 0'];
    push @code, [encode_addi($t0, 0, 1), 'li t0, 1'], [encode_slli($t0, $t0, 31), 'slli t0, t0, 31 (0x8000_0000)'];
    push @code, [encode_jalr(0, $t0, 0), 'jr t0 (program entry)'];
    return @code;
}

# ---- self test: encodings checked against the GNU assembler's output for the same instructions ----
if (@ARGV && $ARGV[0] eq '--selftest') {
    my @known = (
        [encode_lui(5, 0x1),            0x000012b7, 'lui t0,0x1'],
        [encode_addi(5, 5, 0x1ff),      0x1ff28293, 'addi t0,t0,511'],
        [encode_csrrs(0x7c0, 5),        0x7c02a073, 'csrs mxstatus,t0'],
        [encode_csrrsi(0x7f3, 1),       0x7f30e073, 'csrsi msmpr,1'],
        [encode_slli(5, 5, 31),         0x01f29293, 'slli t0,t0,0x1f'],
        [encode_srli(5, 5, 32),         0x0202d293, 'srli t0,t0,0x20'],
        [encode_addi(10, 0, 0),         0x00000513, 'li a0,0'],
        [encode_addi(5, 0, 1),          0x00100293, 'li t0,1'],
        [encode_jalr(0, 5, 0),          0x00028067, 'jr t0'],
        [encode_lui(5, 0x638),          0x006382b7, 'lui t0,0x638'],
    );
    my $bad = 0;
    for (@known) { my ($got, $want, $txt) = @$_; my $ok = $got == $want; $bad++ unless $ok; printf "%-18s %08x %s\n", $txt, $got, $ok ? 'ok' : sprintf('MISMATCH want %08x', $want); }
    # constant loader: simulate lui / addi / slli / srli on 64 bits and compare
    for my $v (0x638000, 0x70013, 0x11ff, 0x6e30c, 0xe0000009) {
        my $x = 0;
        for my $ins (load_constant_t0($v)) {
            my $w = $ins->[0]; my $op = $w & 0x7f; my $f3 = ($w >> 12) & 7; my $imm = ($w >> 20) & 0xfff; $imm -= 0x1000 if $imm & 0x800;
            if ($op == 0x37) { $x = ($w & 0xfffff000); $x |= 0xffffffff00000000 if $x & 0x80000000; }
            elsif ($f3 == 0) { $x = ($x + $imm) & 0xffffffffffffffff; }
            elsif ($f3 == 1) { $x = ($x << ($imm & 0x3f)) & 0xffffffffffffffff; }
            elsif ($f3 == 5) { $x = $x >> ($imm & 0x3f); }
        }
        my $ok = $x == $v; $bad++ unless $ok;
        printf "li t0,0x%-9x -> 0x%016x %s\n", $v, $x, $ok ? 'ok' : 'MISMATCH';
    }
    print $bad ? "selftest=FAIL ($bad)\n" : "selftest=OK\n";
    exit($bad ? 1 : 0);
}

# ---- arguments ----
my ($image_file, $hex_file) = grep { !/^--/ } @ARGV[0 .. 1];
die "usage: perl make_image.pl <image.bin> <out.hex> [--boot reset|crt0] [--stub-offset HEX] [--program-limit-bytes N]\n"
    unless defined $hex_file;
my %opt = (boot => 'reset', 'stub-offset' => '0xfff000', 'program-limit-bytes' => 0xf00000);
for (my $i = 2; $i < @ARGV; $i += 2) {
    my ($k) = $ARGV[$i] =~ /^--(boot|stub-offset|program-limit-bytes)$/ or die "unknown option $ARGV[$i]\n";
    $opt{$k} = $ARGV[$i + 1] // die "missing value for $ARGV[$i]\n";
}
die "--boot must be reset or crt0\n" unless $opt{boot} =~ /^(reset|crt0)$/;
my $stub_offset = hex($opt{'stub-offset'} =~ s/^0x//ir);
my $limit = $opt{'program-limit-bytes'} =~ /^0x/i ? hex($opt{'program-limit-bytes'}) : $opt{'program-limit-bytes'};
die "stub offset must be 16-byte aligned\n" if $stub_offset % 16;

open(my $ih, '<:raw', $image_file) or die "ERROR: cannot read $image_file: $!\n";
my $image = do { local $/; <$ih> };
close $ih;
die sprintf("ERROR: image of %d bytes reaches past the program limit 0x%x (stub at 0x%x)\n", length $image, $limit, $stub_offset)
    if length($image) > $limit || $limit > $stub_offset;

my @stub = boot_stub($opt{boot});
my $stub_bytes = join('', map { pack('V', $_->[0]) } @stub);

# ---- hex file: rows of 16 bytes, byte 0 in the lowest bits (rightmost hex digits) ----
sub rows_hex {
    my ($bytes) = @_;
    $bytes .= "\0" x ((16 - length($bytes) % 16) % 16);
    my @out;
    for (my $at = 0; $at < length $bytes; $at += 16) { push @out, unpack('H*', scalar reverse substr($bytes, $at, 16)); }
    return @out;
}
my @program_rows = rows_hex($image);
my @stub_rows = rows_hex($stub_bytes);
open(my $oh, '>', $hex_file) or die "ERROR: cannot write $hex_file: $!\n";
print $oh "\@0\n", map { "$_\n" } @program_rows;
printf $oh "\@%x\n", $stub_offset / 16;
print $oh map { "$_\n" } @stub_rows;
close $oh;

# ---- load checksum (the testbench computes the same over the whole SRAM; all other bytes are zero) ----
my $checksum = 0;
my $add = sub { my ($bytes, $base) = @_; my @b = unpack('C*', $bytes);
                for my $i (0 .. $#b) { $checksum = ($checksum + $b[$i] * ((($base + $i) % 65521) + 1)) % 4294967296; } };
$add->($image, 0);
$add->($stub_bytes, $stub_offset);

printf "image_bytes=%d\nimage_rows=%d\nboot=%s\nstub_offset=0x%x\nstub_words=%d\n", length $image, scalar @program_rows, $opt{boot}, $stub_offset, scalar @stub;
printf "stub_%02d=%08x %s\n", $_, $stub[$_][0], $stub[$_][1] for 0 .. $#stub;
printf "load_checksum=%u\n", $checksum;
exit 0;
