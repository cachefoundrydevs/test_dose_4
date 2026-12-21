#!/usr/bin/perl
# ======================================================================================================================
# check_hier_paths.pl - way 12: every hierarchical path of sb_monitor.v exists in the OpenPiton / CVA6 sources
# ======================================================================================================================
# IN SIMPLE WORDS  sb_monitor.v reads signals deep inside the chip (`SB_CVA6.commit_ack, `SB_L1D.req_ports_i[1].data_req,
#                  ...). A typo would only show when Verilator elaborates, after a long build. This script checks them in
#                  seconds, offline, by plain text matching:
#                    1. reads the `define lines of the monitor, expands the macros, collects every `MACRO.a.b[i].c use
#                    2. walks each path from module cmp_top (OpenPiton's testbench top):
#                         - an element that is an instance "<module> [#(...)] <name> (" descends into that module
#                         - an element that is a generate label "begin : <name>" is a transparent scope (g_ariane_core)
#                         - the first element declared as a signal (input / output / wire / reg / logic / <type>_t) ends
#                           the instance walk; any further elements are struct fields: the signal's type "<x>_t" must be
#                           a "typedef struct packed { ... } <x>_t;" with that field (nested types followed: ex.valid)
#                         - array indices [..] are ignored
#                    3. checks that the DPI function read_64b_call is imported somewhere in the testbench sources
#                  Limits: no `ifdef evaluation (a name only in a disabled branch passes; cva6.sv has two i_cache_subsystem
#                  instances, wt_ under WT_DCACHE and std_ otherwise: the first one whose module has the next element is
#                  taken and reported), python blocks of .pyv files are read as text (tile0 is the name pyhp gives the
#                  single tile of a 1 x 1 grid: chip.v.pyv replaces "tile0" by "tile<flat id>").
# INPUTS   check_hier_paths.pl <sb_monitor.v> <design_dir> <verif_dir> <ariane_dir>
#            design_dir = <openpiton>/piton/design, verif_dir = <openpiton>/piton/verif/env (manycore + common),
#            ariane_dir = <openpiton>/piton/design/chip/tile/ariane (the CVA6 submodule at its pinned commit)
#            (ariane_dir may lie inside design_dir: files are read once)
# OUTPUTS  one line per path "OK path (module, root)" or "MISSING path: why"; last line paths_checked=N missing=M;
#          exit 0 if nothing is missing, 1 otherwise
# EXAMPLE  perl config/check_hier_paths.pl config/sb_monitor.v $T/piton/design $T/piton/verif/env $T/piton/design/chip/tile/ariane
# ======================================================================================================================
use strict;
use warnings;
use File::Find;

my ($mon_file, @roots) = @ARGV;
die "usage: perl check_hier_paths.pl <sb_monitor.v> <design_dir> <verif_dir> <ariane_dir>\n" unless @roots == 3 && -f $mon_file;
-d $_ or die "ERROR: $_ is not a folder\n" for @roots;
my @root_names = qw(design verif ariane);

sub slurp { open(my $f, '<', $_[0]) or die "ERROR: cannot read $_[0]: $!\n"; local $/; my $t = <$f>; close $f; $t =~ s/\r//g; return $t; }

# ---- 1. module name -> text, struct type -> body (first definition wins; files read once) ----
my (%module_text, %module_root, %struct_body, %seen, $dpi_import);
for my $r (0 .. $#roots) {
    find({ no_chdir => 1, wanted => sub {
        return unless /\.(?:v|sv|vh|svh|pyv)$/ && -f $_;
        my $real = $_; $real =~ s{/+}{/}g;
        return if $seen{$real}++;
        return if m{/sb_monitor\.v$};                       # a copy of the monitor itself (work tree)
        my $text = slurp($_);
        (my $code = $text) =~ s{//[^\n]*}{}g;
        while ($code =~ /^\s*module\s+(\w+)(.*?)^\s*endmodule\b/msg) {
            next if exists $module_text{$1};
            $module_text{$1} = $2; $module_root{$1} = $root_names[$r];
        }
        while ($code =~ /typedef\s+struct\s+packed\s*\{(.*?)\}\s*(\w+)\s*;/sg) { $struct_body{$2} //= $1; }
        $dpi_import = $_ if !defined $dpi_import && $code =~ /import\s+"DPI-C"\s+function\s+\w+\s+read_64b_call\b/;
    } }, $roots[$r]);
}
printf "modules_found=%d structs_found=%d\n", scalar keys %module_text, scalar keys %struct_body;

# ---- 2. monitor: macros and references ----
my $mon = slurp($mon_file);
(my $code = $mon) =~ s{//[^\n]*}{}g;
my %macro;
while ($code =~ /^\s*`define\s+(\w+)\s+(\S+)/mg) { $macro{$1} = $2; }
my $expand = sub { my ($v) = @_; for (1 .. 10) { last unless $v =~ s/`(\w+)/exists $macro{$1} ? $macro{$1} : "`$1"/ge; } $v };
my ($body) = $code =~ /^\s*module\s+sb_monitor\b(.*?)^\s*endmodule/ms or die "ERROR: no module sb_monitor in $mon_file\n";
my %paths;
while ($body =~ /`(\w+)((?:\.\w+|\[[^\]]*\])*)/g) {
    my ($name, $rest) = ($1, $2);
    next unless exists $macro{$name};
    (my $p = $expand->("`$name") . $rest) =~ s/\[[^\]]*\]//g;
    $paths{$p} = 1 if $p =~ /^cmp_top(\.\w+)+$/;
}

# ---- 3. walk ----
sub instance_modules {                                      # all modules instantiated as <inst> in this text
    my ($text, $inst) = @_;
    my @m;
    while ($text =~ /^\s*(\w+)\s*(?:#\s*\((?:[^;]|;(?=[^\n]*'''))*?\)\s*)?\b\Q$inst\E\s*\(/mg) { push @m, $1; }
    return grep { exists $module_text{$_} } @m;
}
sub is_label { my ($text, $name) = @_; return $text =~ /\bbegin\s*:\s*\Q$name\E\b/; }
sub declaration {                                           # the declaring line of a signal, or undef
    my ($text, $sig) = @_;
    return $1 if $text =~ /^(\s*(?:input|output|inout|wire|reg|logic|var|\w+_t)\b[^;\n]*?\b\Q$sig\E\b[^\n]*)$/m;
    return undef;
}
sub type_of { my ($decl) = @_; return $decl =~ /\b(\w+_t)\b/ ? $1 : undef; }
sub has_next {                                              # does module $m contain $name as instance / label / signal?
    my ($m, $name) = @_;
    my $t = $module_text{$m};
    return defined(declaration($t, $name)) || is_label($t, $name) || instance_modules($t, $name);
}

my ($checked, $missing) = (0, 0);
for my $path (sort keys %paths) {
    my @part = split /\./, $path;
    shift @part;                                            # cmp_top
    my ($module, $why, $note) = ('cmp_top', '', '');
    if (!exists $module_text{cmp_top}) { $why = 'module cmp_top not found (verif dir?)'; @part = (); }
    for (my $i = 0; $i <= $#part; $i++) {
        my $text = $module_text{$module};
        my $name = $part[$i];
        my @child = instance_modules($text, $name);
        if (@child) {
            my $pick = $child[0];
            if (@child > 1 && $i < $#part) {
                my @ok = grep { has_next($_, $part[$i + 1]) } @child;
                $pick = $ok[0] if @ok;
                $note .= " [$name: " . join('/', @child) . " -> $pick]";
            }
            $module = $pick; next;
        }
        if (is_label($text, $name)) { next; }               # generate label: same module
        my $decl = declaration($text, $name);
        if (!defined $decl) { $why = "no instance, label or signal $name in module $module"; last; }
        my $type = type_of($decl);
        for my $field (@part[$i + 1 .. $#part]) {           # struct fields
            if (!defined $type || !exists $struct_body{$type}) {
                $why = "$name.$field: type " . ($type // '(none)') . " is not a known packed struct"; last;
            }
            my $sb = $struct_body{$type};
            $sb =~ s{//[^\n]*}{}g;
            if ($sb =~ /^\s*([\w:]+)\s*(?:\[[^\]]*\]\s*)*\b\Q$field\E\s*;/m) { $type = $1; $type =~ s/.*:://; $name = $field; }
            else { $why = "no field $field in struct $type"; last; }
        }
        last;
    }
    $checked++;
    if ($why) { $missing++; print "MISSING $path: $why\n"; }
    else { print "OK $path (module $module, root $module_root{$module})$note\n"; }
}

# ---- 4. DPI import used by the load check ----
$checked++;
if (defined $dpi_import) { print "OK DPI import read_64b_call ($dpi_import)\n"; }
else { $missing++; print "MISSING DPI import read_64b_call in the testbench sources\n"; }
print "paths_checked=$checked missing=$missing\n";
exit($missing ? 1 : 0);
