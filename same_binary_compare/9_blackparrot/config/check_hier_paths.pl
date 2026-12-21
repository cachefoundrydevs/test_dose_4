#!/usr/bin/perl
# ======================================================================================================================
# check_hier_paths.pl - way 9: every name the monitor and the overlay rely on exists in the BlackParrot sources
# ======================================================================================================================
# IN SIMPLE WORDS
#   config/sb_monitor.sv reads signals deep inside the core through hierarchical names ("calculator.pipe_mem.dcache.
#   v_tv_r"), struct fields ("dc_req.msg_type") and enum constants ("e_miss_load"); config/overlay.pl uses signals of
#   the testbench host. A wrong name only shows up when Verilator elaborates, after the slow part. This script checks
#   all of them in seconds, offline (the SystemVerilog version of 6_xuantie_c910/config/check_hier_paths.pl):
#     1. hierarchical paths: every `SB_DC.x (after expanding the `define) and every calculator.a.b.c reference in the
#        monitor is walked from module bp_be_top (the bind target): each middle element must be an instance in the
#        current module (BlackParrot style: "<module>\n #(...)\n <instance>\n (", across lines), whose module must
#        exist in the sources; the last element must be declared there (port, wire / logic / reg, or a typedef-typed
#        declaration before any "=")
#     2. struct fields: for each local typed wire of the monitor ("wire <type> <name> ="), every "<name>.<field>" used
#        must be a member of that typedef (typedef found by its name, or by the macro form bp_``cache_name_mp``_<suffix>
#        of bp_common_cache_engine_if.svh for the bp_be_dcache_<suffix> types)
#     3. enum constants used by the monitor (e_miss_load, e_cache_tag_mem_set_tag, ...) exist in an include file
#     4. names used by the overlay: host signals in bp_nonsynth_host.sv, bind target bp_be_top with clk_i / reset_i
#   Plain text matching after removing comments; `ifdef branches are not evaluated. Good enough to catch typos and
#   renamed signals; not a substitute for elaboration.
# INPUTS   check_hier_paths.pl <sb_monitor.sv> <BlackParrot tree (src/ or a checkout)>
# OUTPUTS  "OK ..." / "MISSING ..." lines; last line checked=N missing=M; exit 0 if nothing is missing
# EXAMPLE  perl config/check_hier_paths.pl config/sb_monitor.sv src
# ======================================================================================================================
use strict;
use warnings;
use File::Find;

my ($mon_file, $tree) = @ARGV;
die "usage: perl check_hier_paths.pl <sb_monitor.sv> <BlackParrot tree>\n" unless defined $tree && -f $mon_file && -d $tree;

sub slurp { open(my $f, '<', $_[0]) or die "ERROR: cannot read $_[0]: $!\n"; local $/; my $t = <$f>; close $f; $t =~ s/\r//g; return $t; }
sub nocomment { my $t = shift; $t =~ s{/\*.*?\*/}{ }gs; $t =~ s{//[^\n]*}{}g; return $t; }

# ---- sources: modules and include texts of the BlackParrot tree (bp_* folders only; submodules not needed) ----
my (%module_text, %file_text);
my @roots = grep { -d } map { "$tree/$_" } qw(bp_common bp_fe bp_be bp_me bp_top);
die "ERROR: $tree has no bp_* folders\n" unless @roots >= 5;
find({ no_chdir => 1, wanted => sub {
    return unless /\.(sv|v|svh|vh)$/ && -f $_;
    my $t = slurp($_);
    $file_text{$_} = $t;
    my $c = nocomment($t);
    while ($c =~ /^\s*module\s+(\w+)(.*?)^\s*endmodule/msg) { $module_text{$1} = $2 unless exists $module_text{$1}; }
} }, @roots);
printf "modules_found=%d files=%d\n", scalar keys %module_text, scalar keys %file_text;
my $all_include = join("\n", map { $file_text{$_} } grep { /\.svh?$/ } sort keys %file_text);

my ($checked, $missing) = (0, 0);
sub result { my ($ok, $what) = @_; $checked++; if ($ok) { print "OK $what\n"; } else { $missing++; print "MISSING $what\n"; } }

my $bal; $bal = qr/\((?:[^()]++|(??{$bal}))*\)/;          # balanced parentheses (parameter lists)
my %keyword = map { $_ => 1 } qw(assign wire logic reg always always_ff always_comb if else for begin end case module
                                  input output inout localparam parameter initial final return function task);
sub instance_module {
    my ($text, $inst) = @_;
    while ($text =~ /\b(\w+)\s*(?:#\s*$bal\s*)?\b\Q$inst\E\s*\(/g) {
        my $m = $1;
        next if $keyword{$m} || $m eq $inst;
        return $m;
    }
    return undef;
}
sub declared {
    my ($text, $sig) = @_;
    return 1 if $text =~ /^[ \t]*[,(]?[ \t]*(?:input|output|inout)\b[^\n]*\b\Q$sig\E\b[ \t]*(?:,|\)|$)/m;       # port, one per line
    return 1 if $text =~ /(?:^|;)\s*(?:wire|logic|reg|bit|int|longint|\w+_s|\w+_e)\b[^;=]*?\b\Q$sig\E\b/m;   # declaration
    return 0;
}

# ---- 1. hierarchical paths of the monitor ----
my $mon = nocomment(slurp($mon_file));
my %macro;
while ($mon =~ /^\s*`define\s+(\w+)\s+(\S+)/mg) { $macro{$1} = $2; }
my %paths;
while ($mon =~ /`(\w+)((?:\.\w+)+)/g) { $paths{"$macro{$1}$2"} = 1 if exists $macro{$1}; }
(my $mon_body = $mon) =~ s{^\s*`define[^\n]*}{}mg;          # the `define line itself is not a use
while ($mon_body =~ /(?<![.\w`])(calculator(?:\.\w+)+)/g) { $paths{$1} = 1; }
for my $path (sort keys %paths) {
    my @part = split /\./, $path;
    my $module = 'bp_be_top';
    my $why = '';
    for my $i (0 .. $#part) {
        my $text = $module_text{$module} // '';
        if ($i < $#part) {
            my $child = instance_module($text, $part[$i]);
            if (!defined $child) { $why = "no instance $part[$i] in module $module"; last; }
            if (!exists $module_text{$child}) { $why = "module $child (instance $part[$i]) not in the sources"; last; }
            $module = $child;
        } elsif (!declared($text, $part[$i])) {
            $why = "no declaration of $part[$i] in module $module";
        }
    }
    result(!$why, "path bp_be_top.$path" . ($why ? ": $why" : " ($module)"));
}

# ---- 2. struct fields of the local typed wires ----
my %local_type;
while ($mon =~ /\bwire\s+(\w+_s)\s+(\w+)\s*=/g) { $local_type{$2} = $1; }
sub typedef_body {
    my ($type) = @_;
    for my $f (sort keys %file_text) {
        my $t = $file_text{$f};
        $t =~ s{\\[ \t]*\n}{\n}g;                     # join `define continuation lines
        return $1 if $t =~ /typedef\s+struct\s+packed\s*\{(.*?)\}\s*\Q$type\E\s*;/s;
        return $1 if $t =~ /typedef\s+struct\s+packed\s*\{((?:(?!typedef).)*?)\}\s*\Q$type\E\b/s;   # inside a `define (backslash lines)
    }
    if ($type =~ /^bp_be_dcache_(\w+_s)$/) {                  # bp_``cache_name_mp``_<suffix> in the generic engine if
        my $suffix = $1;
        for my $f (sort keys %file_text) {
            my $t = $file_text{$f};
            $t =~ s{\\[ \t]*\n}{\n}g;
            return $1 if $t =~ /typedef\s+struct\s+packed\s*\{((?:(?!typedef).)*?)\}\s*bp_``cache_name_mp``_\Q$suffix\E\b/s;
        }
    }
    return undef;
}
my %field_seen;
while ($mon =~ /\b(\w+)\.(\w+)\b/g) {
    my ($var, $field) = ($1, $2);
    next unless exists $local_type{$var};
    next if $field_seen{"$var.$field"}++;
    my $body = typedef_body($local_type{$var});
    if (!defined $body) { result(0, "field $var.$field: typedef $local_type{$var} not found"); next; }
    $body =~ s/\\\s*\n/\n/g;
    result(scalar($body =~ /\b\Q$field\E\s*;/), "field $var.$field ($local_type{$var})");
}

# ---- 3. enum constants ----
my %enum_seen;
while ($mon =~ /\b(e_(?:miss|uc|cache)_\w+)\b/g) {
    my $name = $1;
    next if $enum_seen{$name}++;
    result(scalar($all_include =~ /(?:^|[,{(]|\s)\Q$name\E\s*(?:=|,|\n|\})/m), "enum $name");
}

# ---- 4. names used by config/overlay.pl ----
my $host = $module_text{bp_nonsynth_host} // '';
for my $s (qw(getchar_w_v_li addr_lo data_lo stdout_global data_li clk_i)) { result(declared($host, $s), "host signal $s (bp_nonsynth_host)"); }
result(scalar($all_include =~ /\bbyte_width_gp\b/), "constant byte_width_gp");
my $be_top = $module_text{bp_be_top} // '';
for my $s (qw(clk_i reset_i)) { result(declared($be_top, $s), "bind target port bp_be_top.$s"); }
result(exists $module_text{bp_be_dcache}, "module bp_be_dcache");
print "checked=$checked missing=$missing\n";
exit($missing ? 1 : 0);
