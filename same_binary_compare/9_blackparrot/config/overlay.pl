#!/usr/bin/perl
# ======================================================================================================================
# overlay.pl - way 9: patch a WORK copy of the BlackParrot tree for the same-binary run (src/ is never changed)
# ======================================================================================================================
# IN SIMPLE WORDS
#   BlackParrot's tethered testbench almost runs the CVA6 CoreMark ELF as it is. Three things are missing:
#     1. a UART: CoreMark prints through a 16550 at 0x1000_0000 and waits until the line status register (LSR, +0x14)
#        says "transmitter empty" (bit 5). In BlackParrot that address is a "local" address of tile 16, which the
#        unicore routes to its I/O port, i.e. to the testbench's bp_nonsynth_host. The host only looks at addr[19:0], so
#        every UART register lands in its "getchar" window (0x0_0???), which reads 0: the program would poll forever.
#        Patch: the getchar window reads 0x60 in every byte (THR empty + transmitter empty), and a byte written at
#        window offset 0 (THR) is printed and counted ("SB uart_chars=" at the end).
#     2. the counters: config/sb_monitor.sv is copied in and bound to bp_be_top from testbench.sv.
#     3. a file list without BlackParrot's make: bp_top/flist.vcs + the testbench's flist.vcs, comments removed,
#        sb_monitor.sv added before testbench.sv, $BP_DIR replaced by the absolute work-copy path; every file and
#        include folder in it must exist (a missing submodule shows up here, not after a long compile).
#   Every patch looks for an exact anchor text that must occur exactly once; otherwise the script stops (exit 1).
# INPUTS   overlay.pl <work tree> <sb_monitor.sv> <flist out>
# OUTPUTS  patched files in the work tree; <flist out>; report lines on stdout (key=value); exit 0 = all applied
# EXAMPLE  perl config/overlay.pl $HOME/sbc_blackparrot/build/SameBinaryBP32K8W/bp config/sb_monitor.sv \
#               $HOME/sbc_blackparrot/build/SameBinaryBP32K8W/flist.vcs
# NOT RUN  written offline 2026-12-18; the anchors were checked against src/ (black-parrot 4a2cef1) with grep.
# ======================================================================================================================
use strict;
use warnings;
use File::Copy qw(copy);

die "usage: perl overlay.pl <work tree> <sb_monitor.sv> <flist out>\n" unless @ARGV == 3;
my ($tree, $monitor, $flist_out) = @ARGV;
die "ERROR: $tree is not a BlackParrot tree (no bp_top/flist.vcs)\n" unless -f "$tree/bp_top/flist.vcs";
die "ERROR: monitor $monitor not found\n" unless -f $monitor;

sub slurp { my $f = shift; open(my $h, '<', $f) or die "ERROR: cannot read $f: $!\n"; local $/; my $t = <$h>; close $h; return $t; }
sub spew  { my ($f, $t) = @_; open(my $h, '>', $f) or die "ERROR: cannot write $f: $!\n"; print $h $t; close $h; }
# replace_once(text ref, anchor, replacement, what): the anchor must occur exactly once
sub replace_once {
    my ($ref, $anchor, $new, $what) = @_;
    my $n = () = $$ref =~ /\Q$anchor\E/g;
    die "ERROR: anchor for '$what' found $n times (expected 1): is the tree at the pinned commit?\n" unless $n == 1;
    $$ref =~ s/\Q$anchor\E/$new/;
    print "patch_$what=applied\n";
}

# ---- 1. host: UART stub in the getchar window ----
my $host_file = "$tree/bp_top/test/common/bp_nonsynth_host.sv";
my $host = slurp($host_file);
# Which data_li[] entry is the getchar window? base_addr_p is a packed concatenation {el[N-1], ..., el[0]}: count the
# position of getchar_match_addr_gp from the RIGHT. At 4a2cef1: {putint, signature, paramrom, bootrom, finish, getchar,
# putchar, putch_core} -> getchar = 2 (cross-check: the file assigns paramrom_final_lo to data_li[5]).
my ($base_list) = $host =~ /\.base_addr_p\(\{([^}]*)\}\)/ or die "ERROR: no base_addr_p({...}) in bp_nonsynth_host.sv\n";
my @regs = map { s/^\s+|\s+$//gr } split /,/, $base_list;
my %index_of; $index_of{$regs[$_]} = $#regs - $_ for 0 .. $#regs;
my $getchar_index = $index_of{getchar_match_addr_gp};
die "ERROR: getchar_match_addr_gp not in base_addr_p\n" unless defined $getchar_index;
die "ERROR: register order check failed (paramrom expected at data_li[$index_of{paramrom_match_addr_gp}])\n"
    unless defined $index_of{paramrom_match_addr_gp} && $host =~ /assign data_li\[$index_of{paramrom_match_addr_gp}\] = paramrom_final_lo;/;
print "host_getchar_index=$getchar_index\n";
replace_once(\$host, "  assign data_li[$getchar_index] = '0;\n",
    "  // same_binary_compare way 9 (config/overlay.pl): getchar window = 16550 stub of CVA6 CoreMark (0x1000_0000 lands\n" .
    "  //   here, addr[19:0] = 0x0_0???). Every byte reads 0x60: LSR bit 5 (THR empty) and bit 6 (transmitter empty).\n" .
    "  assign data_li[$getchar_index] = {8{8'h60}};\n", 'host_uart_lsr');
replace_once(\$host, "  final\n    begin\n      \$fclose(signature);\n",
    "  // same_binary_compare way 9 (config/overlay.pl): a byte written at window offset 0 (16550 THR) is printed\n" .
    "  int sb_uart_chars = 0;\n" .
    "  always_ff \@(negedge clk_i)\n" .
    "    if (getchar_w_v_li && (addr_lo[11:0] == 12'h000))\n" .
    "      begin\n" .
    "        \$write(\"%c\", data_lo[0+:byte_width_gp]);\n" .
    "        \$fwrite(stdout_global, \"%c\", data_lo[0+:byte_width_gp]);\n" .
    "        sb_uart_chars <= sb_uart_chars + 1;\n" .
    "      end\n" .
    "  final \$display(\"SB uart_chars=%0d\", sb_uart_chars);\n\n" .
    "  final\n    begin\n      \$fclose(signature);\n", 'host_uart_thr');
spew($host_file, $host);

# ---- 2. testbench: bind the monitor into bp_be_top ----
my $tb_file = "$tree/bp_top/test/tb/bp_tethered/testbench.sv";
my $tb = slurp($tb_file);
replace_once(\$tb, "\nendmodule\n",
    "\n  // same_binary_compare way 9 (config/overlay.pl): commit and L1 D-cache counters, end on the tohost store\n" .
    "  bind bp_be_top\n" .
    "    sb_monitor\n" .
    "     #(.bp_params_p(bp_params_p))\n" .
    "     sb_mon\n" .
    "      (.clk_i(clk_i)\n" .
    "       ,.reset_i(reset_i)\n" .
    "       );\n" .
    "\nendmodule\n", 'testbench_bind');
spew($tb_file, $tb);
copy($monitor, "$tree/bp_top/test/common/sb_monitor.sv") or die "ERROR: copy $monitor: $!\n";
print "monitor_copied=bp_top/test/common/sb_monitor.sv\n";

# ---- 3. file list ----
my @lines;
for my $f ("$tree/bp_top/flist.vcs", "$tree/bp_top/test/tb/" . ($ENV{SB_TB} // "bp_tethered") . "/flist.vcs") {
    my $t = slurp($f);
    $t =~ s/\r//g;
    push @lines, grep { /\S/ && !/^\s*#/ } split /\n/, $t;
}
my (@out, $inserted, $missing);
$inserted = 0; $missing = 0;
for my $l (@lines) {
    $l =~ s/^\s+|\s+$//g;
    if (!$inserted && $l =~ m{/bp_top/test/tb/[^/]+/testbench\.sv$}) {
        push @out, '$BP_DIR/bp_top/test/common/sb_monitor.sv';
        $inserted = 1;
    }
    push @out, $l;
}
die "ERROR: no testbench.sv line in the file lists\n" unless $inserted;
for my $l (@out) {
    $l =~ s/\$\{?BP_DIR\}?/$tree/g;                       # absolute paths: no environment needed at build time
    my $path = $l =~ /^\+incdir\+(.*)$/ ? $1 : $l;
    next if $path =~ /^[-+]/;                               # other options (none at 4a2cef1)
    if (!-e $path) { print "MISSING $path\n"; $missing++; }
}
spew($flist_out, join("\n", @out) . "\n");
printf "flist_lines=%d\nflist_missing=%d\n", scalar @out, $missing;
die "ERROR: $missing file list entries do not exist (submodules missing? see blackparrot.conf SUBMODULES_NEEDED)\n" if $missing;
print "overlay=ok\n";
