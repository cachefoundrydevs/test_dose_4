#!/usr/bin/perl
# ======================================================================================================================
# check_hier_paths.pl - way 6: every hierarchical reference of the testbench exists in the C910 / smart_run sources
# ======================================================================================================================
# PURPOSE  tb_same_binary.v reads (and, for the SRAM, writes) signals deep inside the SoC through hierarchical paths
#          (`define CPU_TOP top.x_soc...., `LOAD_DA.lsu_hpcp_ld_cache_access, ...). A wrong instance or signal name only
#          shows up when the simulator elaborates (after a long build). This script checks them in seconds, offline:
#            1. reads the `define lines of the testbench whose value is a path (starts with "top." or another macro),
#               expands them, and collects every `MACRO.a.b.c reference of the testbench body
#            2. walks each path from module "top" (the testbench itself): every element but the last must be an
#               instance in the current module ("<module> [#(...)] <instance> ("), whose module must be defined in
#               the sources; the last element must be declared there (input / output / inout / wire / reg)
#            3. checks that every port the testbench connects on the soc instance exists in module soc
#          Plain text matching (the generated C910 Verilog has one declaration per line), no preprocessing of
#          `ifdef: a name that only exists in a disabled branch would still pass. Good enough to catch typos.
# INPUTS   check_hier_paths.pl <tb_same_binary.v> <src_dir>
#            src_dir = the openc910 tree (contains C910_RTL_FACTORY/gen_rtl and smart_run/logical)
# OUTPUTS  one line per path "OK path (module of the last element)" or "MISSING ..."; last line paths_checked=N
#          missing=M; exit 0 if nothing is missing, 1 otherwise
# EXAMPLE  perl config/check_hier_paths.pl config/tb_same_binary.v src
# ======================================================================================================================
use strict;
use warnings;
use File::Find;

my ($tb_file, $src) = @ARGV;
die "usage: perl check_hier_paths.pl <tb_same_binary.v> <src_dir>\n" unless defined $src && -f $tb_file && -d $src;

sub slurp { open(my $f, '<', $_[0]) or die "ERROR: cannot read $_[0]: $!\n"; local $/; my $t = <$f>; close $f; $t =~ s/\r//g; return $t; }

# ---- 1. module name -> source text (C910 generated RTL + smart_run SoC, without smart_run's own testbenches) ----
my %module_text;
my @roots = grep { -d } ("$src/C910_RTL_FACTORY/gen_rtl", "$src/smart_run/logical");
die "ERROR: $src has no C910_RTL_FACTORY/gen_rtl or smart_run/logical\n" unless @roots == 2;
find({ no_chdir => 1, wanted => sub {
    return unless /\.v$/ && -f $_;
    return if m{/smart_run/logical/tb/};
    my $text = slurp($_);
    while ($text =~ /^\s*module\s+(\w+)(.*?)^\s*endmodule/msg) { $module_text{$1} = $2 unless exists $module_text{$1}; }
} }, @roots);
printf "modules_found=%d\n", scalar keys %module_text;

# ---- 2. testbench: macros and references ----
my $tb = slurp($tb_file);
(my $tb_code = $tb) =~ s{//[^\n]*}{}g;                       # comments out (the header names paths in prose)
my ($tb_module) = $tb_code =~ /^\s*module\s+top\b(.*?)^\s*endmodule/ms or die "ERROR: no module top in $tb_file\n";
$module_text{top} = $tb_module;
my %macro;
while ($tb_code =~ /^\s*`define\s+(\w+)\s+(\S+)/mg) { $macro{$1} = $2; }
my $expand = sub {
    my ($v) = @_;
    for (1 .. 10) { last unless $v =~ s/`(\w+)/exists $macro{$1} ? $macro{$1} : "`$1"/ge; }
    return $v;
};
my %paths;
while ($tb_module =~ /`(\w+)((?:\.\w+)*)/g) {               # `MACRO.a.b (or a lone `MACRO) used in the body
    my ($name, $rest) = ($1, $2);
    next unless exists $macro{$name};
    my $v = $expand->("`$name") . $rest;
    $paths{$v} = 1 if $v =~ /^top(\.\w+)+$/;                # a macro that is only a prefix is checked through its uses
}

# ---- 3. walk ----
my ($checked, $missing) = (0, 0);
sub instance_module {
    my ($parent_text, $inst) = @_;
    return $1 if $parent_text =~ /^\s*(\w+)\s+(?:#\s*\([^;]*?\)\s*)?\Q$inst\E\s*\(/m;
    return undef;
}
sub declared { my ($text, $sig) = @_; return $text =~ /^\s*(?:input|output|inout|wire|reg)\b[^;]*?\b\Q$sig\E\b[^;]*;/m; }
for my $path (sort keys %paths) {
    my @part = split /\./, $path;
    shift @part;                                            # "top"
    my $module = 'top';
    my $why = '';
    for my $i (0 .. $#part) {
        my $text = $module_text{$module};
        if ($i < $#part) {
            my $child = instance_module($text, $part[$i]);
            if (!defined $child) { $why = "no instance $part[$i] in module $module"; last; }
            if (!exists $module_text{$child}) { $why = "module $child (instance $part[$i]) not found in the sources"; last; }
            $module = $child;
        } elsif (!declared($text, $part[$i])) {
            $why = "no signal $part[$i] declared in module $module";
        }
    }
    $checked++;
    if ($why) { $missing++; print "MISSING $path: $why\n"; } else { print "OK $path ($module)\n"; }
}

# ---- 4. soc ports used by the testbench ----
my ($soc_conn) = $tb_module =~ /\bsoc\s+x_soc\s*\((.*?)\);/s or die "ERROR: no soc x_soc instance in the testbench\n";
while ($soc_conn =~ /\.(\w+)\s*\(/g) {
    my $port = $1;
    $checked++;
    if ($module_text{soc} =~ /^\s*(?:input|output|inout)\b[^;]*?\b\Q$port\E\b/m) { print "OK soc port $port\n"; }
    else { $missing++; print "MISSING soc port $port\n"; }
}
print "paths_checked=$checked missing=$missing\n";
exit($missing ? 1 : 0);
