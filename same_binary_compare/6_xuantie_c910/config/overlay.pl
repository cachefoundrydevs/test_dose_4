#!/usr/bin/perl
# ======================================================================================================================
# overlay.pl - way 6: memory-map patch of a WORK copy of smart_run/logical + the Verilator file list
# ======================================================================================================================
# PURPOSE  patch <work_logical_dir> <boot_addr_hex> <ram_base_hex> <ram_end_hex>
#            Edits two files of the work copy (src/ is never touched); every edit must match EXACTLY the expected
#            number of times, else exit 1 (so a different openc910 commit cannot be patched silently):
#            1. common/cpu_sub_system_axi.v:226  .pad_core0_rvba (40'b0) -> (40'h<boot_addr>): reset vector = boot stub
#               (rvba -> biu_cp0_rvba -> mrvbr, ct_biu_other_io_sync.v:206, ct_cp0_regs.v:3060)
#            2. axi/axi_interconnect128.v:358-376, 498-501, 598-601: a second SRAM window SRAM2 = [ram_base, ram_end]
#               decoded to slave 0 (the SRAM) and removed from the error slave ERR2 (0x2000_0000 .. 0xff_ffff_ffff,
#               which would answer 0x8000_0000 with a bus error). The slave uses mem_addr[24:4] (axi_slave128.v:497),
#               so the window aliases SRAM offset 0.
#          filelist <rtl_fl> <code_base> <sysmap_h> <work_logical_dir> <tb_v> <sim_main_cpp> <out_f>
#            Verilator command file = smart_run's sim_verilator.fl (ip.fl + smart.fl + tb_verilator.fl) with absolute
#            paths: C910_asic_rtl.fl with ${CODE_BASE_PATH} expanded and gen_rtl/mmu/rtl/sysmap.h replaced by
#            <sysmap_h> (exactly one line), the -y library folders of smart.fl pointing into the work copy, then the
#            testbench and the C++ main (Verilator: smart_run/logical/tb/sim_main1.cpp, unchanged; "-" = none, for
#            Icarus). cpu_cfig.h ALSO defines every SYSMAP_* macro; the replacement header must come after it in the
#            list (later `define wins; Verilator warns REDEFMACRO), which is checked here.
# INPUTS   see PURPOSE.   OUTPUTS   patched files (marker comment on line 1), the command file; summary on stdout.
# EXAMPLE  perl overlay.pl patch /w/logical 0x00fff000 0x80000000 0x81ffffff
# ======================================================================================================================
use strict;
use warnings;
no warnings 'portable';

my $cmd = shift @ARGV // die "usage: overlay.pl patch|filelist ...\n";
my $marker = '// same_binary_compare way 6: memory-map overlay applied by config/overlay.pl (work copy only)';

sub hex40 { my $v = hex($_[0] =~ s/^0x//ir); return sprintf("40'h%02x_%04x_%04x", ($v >> 32) & 0xff, ($v >> 16) & 0xffff, $v & 0xffff); }
sub slurp { open(my $f, '<', $_[0]) or die "ERROR: cannot read $_[0]: $!\n"; local $/; my $t = <$f>; close $f; return $t; }
sub spew  { open(my $f, '>', $_[0]) or die "ERROR: cannot write $_[0]: $!\n"; print $f $_[1]; close $f; }

if ($cmd eq 'patch') {
    my ($logical, $boot, $ram_base, $ram_end) = @ARGV;
    die "usage: overlay.pl patch <work_logical_dir> <boot_addr> <ram_base> <ram_end>\n" unless defined $ram_end;
    my ($boot40, $base40, $end40) = map { hex40($_) } $boot, $ram_base, $ram_end;

    # ---- 1. reset vector ----
    my $f1 = "$logical/common/cpu_sub_system_axi.v";
    my $t1 = slurp($f1);
    if (index($t1, $marker) == 0) { print "cpu_sub_system_axi.v: already patched\n"; }
    else {
        my $n = ($t1 =~ s/(\.pad_core0_rvba\s*\(\s*)40'b0(\s*\))/${1}$boot40$2/g);
        die "ERROR: $f1: expected 1 '.pad_core0_rvba (40'b0)', found " . ($n || 0) . "\n" unless $n && $n == 1;
        spew($f1, "$marker\n$t1");
        print "cpu_sub_system_axi.v: pad_core0_rvba = $boot40\n";
    }

    # ---- 2. interconnect decode ----
    my $f2 = "$logical/axi/axi_interconnect128.v";
    my $t2 = slurp($f2);
    if (index($t2, $marker) == 0) { print "axi_interconnect128.v: already patched\n"; }
    else {
        my $n0 = ($t2 =~ s/(\n\s*parameter SRAM_END\s*=\s*40'h01ff_ffff;)/$1\n  parameter SRAM2_START = $base40; \/\/ same_binary_compare: program RAM window\n  parameter SRAM2_END   = $end40;/g);
        die "ERROR: $f2: expected 1 'parameter SRAM_END = 40'h01ff_ffff;', found " . ($n0 || 0) . "\n" unless $n0 && $n0 == 1;
        my $in2 = sub { "(($_[0]>=SRAM2_START) && ($_[0]<=SRAM2_END))" };
        my $n1 = ($t2 =~ s/assign (\w+)sel0 = \((\w+)>=SRAM_START\) && \(\2<=SRAM_END\);/"assign ${1}sel0 = (($2>=SRAM_START) && ($2<=SRAM_END)) || " . $in2->($2) . ";"/ge);
        my $n3 = ($t2 =~ s/assign (\w+)sel3 = \((\w+)>=ERR2_START\) && \(\2<=ERR2_END\);/"assign ${1}sel3 = ($2>=ERR2_START) && ($2<=ERR2_END) && !" . $in2->($2) . ";"/ge);
        die "ERROR: $f2: expected 3 sel0 and 3 sel3 decodes (aw, w, ar), found " . ($n1 || 0) . " / " . ($n3 || 0) . "\n"
            unless ($n1 // 0) == 3 && ($n3 // 0) == 3;
        spew($f2, "$marker\n$t2");
        print "axi_interconnect128.v: SRAM2 = $base40 .. $end40 -> SRAM (3 sel0 + 3 sel3 decodes changed)\n";
    }
    exit 0;
}

if ($cmd eq 'filelist') {
    my ($rtl_fl, $code_base, $sysmap, $logical, $tb, $main, $out) = @ARGV;
    die "usage: overlay.pl filelist <rtl_fl> <code_base> <sysmap_h> <work_logical_dir> <tb_v> <sim_main_cpp> <out_f>\n" unless defined $out;
    my @lines;
    my ($files, $replaced, $cfig_seen) = (0, 0, 0);
    for my $l (split /\r?\n/, slurp($rtl_fl)) {
        next if $l =~ /^\s*$/ || $l =~ m{^\s*(//|#)};
        $l =~ s/\$\{CODE_BASE_PATH\}/$code_base/g;
        $l =~ s/\$CODE_BASE_PATH\b/$code_base/g;
        $cfig_seen = 1 if $l =~ m{/gen_rtl/cpu/rtl/cpu_cfig\.h\s*$};
        if ($l =~ m{/gen_rtl/mmu/rtl/sysmap\.h\s*$}) {
            die "ERROR: $rtl_fl: sysmap.h comes before cpu_cfig.h: the replacement macros would be overwritten\n" unless $cfig_seen;
            $l = $sysmap; $replaced++;
        }
        die "ERROR: $rtl_fl: unexpanded variable in '$l'\n" if $l =~ /\$/;
        if ($l !~ /^[-+]/) { die "ERROR: file list entry not found: $l\n" unless -f $l; $files++; }
        push @lines, $l;
    }
    die "ERROR: $rtl_fl: expected exactly 1 sysmap.h line, found $replaced\n" unless $replaced == 1;
    my @y = map { "-y $logical/$_" } qw(ahb apb axi common gpio mem uart pmu);   # = smart_run/logical/filelists/smart.fl
    for my $d (map { (split ' ', $_)[1] } @y) { die "ERROR: missing library folder $d\n" unless -d $d; }
    my @tail = ($tb, $main eq '-' ? () : ($main));
    for my $f (@tail) { die "ERROR: missing $f\n" unless -f $f; }
    spew($out, join("\n", '+libext+.v+.h+.V+.sv+', @lines, @y, @tail) . "\n");
    print "file list $out: $files RTL files (sysmap.h -> $sysmap), " . scalar(@y) . " library folders, testbench" . ($main eq "-" ? "" : ", main") . "\n";
    exit 0;
}
die "unknown command $cmd\n";
