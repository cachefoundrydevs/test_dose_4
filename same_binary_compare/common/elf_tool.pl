#!/usr/bin/perl
# ======================================================================================================================
# elf_tool.pl - the binary checks and conversions shared by all four ways (pure perl, no RISC-V tools needed)
# ======================================================================================================================
# PURPOSE
#   check   <elf> [--ram-base HEX] [--ram-bytes N] [--allow-rvc]
#           Is this ELF runnable the same way on all four ways? It must be: ELF64, little endian, RISC-V (e_machine 243),
#           entry = RAM base (0x8000_0000, the reset target of CVA6's bootrom and XiangShan's flash jump), every PT_LOAD
#           inside [ram-base, ram-base + ram-bytes), a symbol "tohost" (CVA6's harness and Spike stop on it), and NO
#           compressed instructions (EF_RISCV_RVC flag): the Spike-trace tool decodes 32-bit encodings only, so a
#           compressed load / store would silently be missing from the replay (--allow-rvc turns this into a warning).
#           Prints key=value lines (entry, tohost, segments, flags); exit 0 = OK, exit 1 = not usable (reason printed).
#   image   <elf> <out.bin> [--ram-base HEX]
#           Flat loadable image: every PT_LOAD with file bytes copied to (paddr - ram-base), gaps filled with zero.
#           For a normally linked program this is byte-identical to `objcopy -O binary` (checked on the default CVA6
#           CoreMark ELF: sha256 12b31438...5335 both ways). Used for XiangShan (-i image) and for the L2 line model.
#   symbol  <elf> <name>   prints the symbol's value in hex without 0x (what CVA6's +tohost_addr= wants), exit 1 if absent
# INPUTS   the ELF file.   OUTPUTS   stdout (key=value lines) / the image file.
# EXAMPLE  perl elf_tool.pl check coremark.elf && perl elf_tool.pl image coremark.elf image.bin
# ======================================================================================================================
use strict;
use warnings;

my $usage = "usage: perl elf_tool.pl check <elf> [--ram-base HEX] [--ram-bytes N] [--allow-rvc]\n" .
            "       perl elf_tool.pl image <elf> <out.bin> [--ram-base HEX]\n" .
            "       perl elf_tool.pl symbol <elf> <name>\n";
my $cmd = shift @ARGV or die $usage;
my @pos;
my %opt = ('ram-base' => '80000000', 'ram-bytes' => 0x10000000, 'allow-rvc' => 0);
while (@ARGV) {
    my $a = shift @ARGV;
    if ($a eq '--allow-rvc') { $opt{'allow-rvc'} = 1; }
    elsif ($a =~ /^--(ram-base|ram-bytes)$/) { defined($opt{$1} = shift @ARGV) or die $usage; }
    else { push @pos, $a; }
}
my $ram_base  = hex($opt{'ram-base'} =~ s/^0x//ir);
my $ram_bytes = $opt{'ram-bytes'} =~ /^0x/i ? hex($opt{'ram-bytes'}) : $opt{'ram-bytes'};

my $elf_file = $pos[0] // die $usage;
open(my $fh, '<:raw', $elf_file) or die "ERROR: cannot read $elf_file: $!\n";
my $d = do { local $/; <$fh> };
close $fh;

# ---- ELF header ----
sub fail { print "status=FAIL\nreason=$_[0]\n"; exit 1; }
fail("not an ELF file") unless length($d) >= 64 && substr($d, 0, 4) eq "\x7fELF";
fail("not ELF64 (EI_CLASS " . ord(substr($d, 4, 1)) . "): build for RV64") unless ord(substr($d, 4, 1)) == 2;
fail("not little endian") unless ord(substr($d, 5, 1)) == 1;
my ($e_type, $e_machine, $e_version, $e_entry, $e_phoff, $e_shoff, $e_flags, $e_ehsize, $e_phentsize, $e_phnum,
    $e_shentsize, $e_shnum, $e_shstrndx) = unpack('v v V Q< Q< Q< V v v v v v v', substr($d, 16, 48));
fail("e_machine $e_machine is not RISC-V (243)") unless $e_machine == 243;

# ---- program headers ----
my @loads;
for my $i (0 .. $e_phnum - 1) {
    my ($p_type, $p_flags, $p_offset, $p_vaddr, $p_paddr, $p_filesz, $p_memsz, $p_align) =
        unpack('V V Q< Q< Q< Q< Q< Q<', substr($d, $e_phoff + $i * $e_phentsize, 56));
    next unless $p_type == 1;                                          # PT_LOAD
    push @loads, { off => $p_offset, paddr => $p_paddr, filesz => $p_filesz, memsz => $p_memsz };
}

# ---- symbols (SHT_SYMTAB + its string table) ----
sub find_symbol {
    my ($want) = @_;
    for my $i (0 .. $e_shnum - 1) {
        my ($sh_name, $sh_type, $sh_flags, $sh_addr, $sh_offset, $sh_size, $sh_link, $sh_info, $sh_addralign, $sh_entsize) =
            unpack('V V Q< Q< Q< Q< V V Q< Q<', substr($d, $e_shoff + $i * $e_shentsize, 64));
        next unless $sh_type == 2;                                     # SHT_SYMTAB
        my (undef, undef, undef, undef, $str_off, $str_size) =
            unpack('V V Q< Q< Q< Q<', substr($d, $e_shoff + $sh_link * $e_shentsize, 64));
        for (my $at = $sh_offset; $at + 24 <= $sh_offset + $sh_size; $at += 24) {
            my ($st_name, $st_info, $st_other, $st_shndx, $st_value, $st_size) = unpack('V C C v Q< Q<', substr($d, $at, 24));
            my $end = index($d, "\0", $str_off + $st_name);
            return $st_value if substr($d, $str_off + $st_name, $end - $str_off - $st_name) eq $want;
        }
    }
    return undef;
}

if ($cmd eq 'symbol') {
    my $name = $pos[1] // die $usage;
    my $v = find_symbol($name);
    defined $v or do { print STDERR "ERROR: symbol $name not found in $elf_file\n"; exit 1; };
    printf "%x\n", $v;
    exit 0;
}

if ($cmd eq 'check') {
    my @warn;
    fail(sprintf("entry 0x%x is not the RAM base 0x%x (CVA6 and XiangShan start there)", $e_entry, $ram_base)) unless $e_entry == $ram_base;
    fail("no PT_LOAD segment") unless @loads;
    for my $s (@loads) {
        next if $s->{memsz} == 0;
        fail(sprintf("segment at 0x%x (+0x%x) is outside the RAM window 0x%x .. 0x%x", $s->{paddr}, $s->{memsz}, $ram_base, $ram_base + $ram_bytes))
            if $s->{paddr} < $ram_base || $s->{paddr} + $s->{memsz} > $ram_base + $ram_bytes;
    }
    my $tohost = find_symbol('tohost');
    fail("no symbol 'tohost' (link like CVA6's env: verif/tests/custom/env, section .tohost)") unless defined $tohost;
    my $fromhost = find_symbol('fromhost');
    if ($e_flags & 1) {
        if ($opt{'allow-rvc'}) { push @warn, "compressed instructions (RVC): the Spike trace of ways 1/2 would miss compressed loads/stores"; }
        else { fail("built with compressed instructions (EF_RISCV_RVC): ways 1/2 cannot trace them; build with -march=rv64im... (no c)"); }
    }
    my $float_abi = ('soft', 'single', 'double', 'quad')[($e_flags >> 1) & 3];
    print "status=OK\n";
    printf "entry=0x%x\ntohost=0x%x\n", $e_entry, $tohost;
    printf "fromhost=%s\n", defined $fromhost ? sprintf('0x%x', $fromhost) : 'none';
    printf "e_flags=0x%x rvc=%d float_abi=%s\n", $e_flags, $e_flags & 1, $float_abi;
    my ($lo, $hi);
    for my $s (@loads) {
        printf "pt_load paddr=0x%x filesz=0x%x memsz=0x%x\n", $s->{paddr}, $s->{filesz}, $s->{memsz};
        $lo = $s->{paddr} if !defined $lo || $s->{paddr} < $lo;
        $hi = $s->{paddr} + $s->{memsz} if !defined $hi || $s->{paddr} + $s->{memsz} > $hi;
    }
    printf "memory=0x%x..0x%x (%d bytes incl. bss)\n", $lo, $hi, $hi - $lo;
    print "warning=$_\n" for @warn;
    exit 0;
}

if ($cmd eq 'image') {
    my $out = $pos[1] // die $usage;
    my $img = '';
    for my $s (sort { $a->{paddr} <=> $b->{paddr} } @loads) {
        next if $s->{filesz} == 0;
        die sprintf("ERROR: segment 0x%x below the RAM base 0x%x\n", $s->{paddr}, $ram_base) if $s->{paddr} < $ram_base;
        my $o = $s->{paddr} - $ram_base;
        $img .= "\0" x ($o + $s->{filesz} - length $img) if length $img < $o + $s->{filesz};
        substr($img, $o, $s->{filesz}) = substr($d, $s->{off}, $s->{filesz});
    }
    open(my $oh, '>:raw', $out) or die "ERROR: cannot write $out: $!\n";
    print $oh $img;
    close $oh;
    printf "image=%s bytes=%d base=0x%x\n", $out, length $img, $ram_base;
    exit 0;
}
die $usage;
