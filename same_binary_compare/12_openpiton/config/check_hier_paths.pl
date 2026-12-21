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
#                  Duplicate module names: one name can be defined in several files (cmp_top is defined in
#                  manycore_top.v.pyv AND as an empty stub "module cmp_top();" in the six playback_driver*.v files of
#                  verif/env/manycore). Every definition is kept; at each step of the walk the first definition (files
#                  read in sorted path order) that holds the next element is taken, and the choice is printed as a note
#                  "[dup <module>: <file> of N]". (Fix of 2026-12-21: before, the first definition found won, and on the
#                  Linux runner the readdir order put a playback stub first: "no instance ... system in module cmp_top",
#                  CI run 50726018528, 28 of 29 paths reported missing although the paths were right.)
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

# ---- 1. module name -> ALL its definitions, struct type -> body (files read once, in sorted path order) ----
# %module_defs: module name -> list of { module, text, root, file }, in the order the files were read. A module name can
# have several definitions (cmp_top: manycore_top.v.pyv + six playback_driver*.v stubs); the walk picks among them.
# The folder walk is sorted so that the result does not depend on the file system's readdir order (it differs between
# NTFS, alphabetical, and the runner's ext4, hash order). SB_HIER_REVERSE_ORDER=1 reverses that order: a test hook to
# prove that the result does not depend on which duplicate is read first.
my (%module_defs, %struct_body, %seen, $dpi_import);
my $sorted_entries = sub { my @entries = sort @_; return $ENV{SB_HIER_REVERSE_ORDER} ? reverse(@entries) : @entries; };
for my $r (0 .. $#roots) {
    find({ no_chdir => 1, preprocess => $sorted_entries, wanted => sub {
        return unless /\.(?:v|sv|vh|svh|pyv)$/ && -f $_;
        my $source_file = $_;
        my $real = $source_file; $real =~ s{/+}{/}g;
        return if $seen{$real}++;
        return if m{/sb_monitor\.v$};                       # a copy of the monitor itself (work tree)
        my $text = slurp($source_file);
        (my $code = $text) =~ s{//[^\n]*}{}g;
        while ($code =~ /^\s*module\s+(\w+)(.*?)^\s*endmodule\b/msg) {
            my ($module_name, $module_body) = ($1, $2);
            push @{ $module_defs{$module_name} },
                { module => $module_name, text => $module_body, root => $root_names[$r], file => $real };
        }
        while ($code =~ /typedef\s+struct\s+packed\s*\{(.*?)\}\s*(\w+)\s*;/sg) { $struct_body{$2} //= $1; }
        $dpi_import = $source_file if !defined $dpi_import && $code =~ /import\s+"DPI-C"\s+function\s+\w+\s+read_64b_call\b/;
    } }, $roots[$r]);
}
my $duplicate_names = grep { @{ $module_defs{$_} } > 1 } keys %module_defs;
printf "modules_found=%d structs_found=%d module_names_with_several_definitions=%d (cmp_top: %d)\n",
    scalar keys %module_defs, scalar keys %struct_body, $duplicate_names, scalar @{ $module_defs{cmp_top} // [] };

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
sub definitions_of { return @{ $module_defs{ $_[0] } // [] }; }   # all definitions of one module name
sub instance_modules {                                      # all known modules instantiated as <inst> in this text
    my ($text, $inst) = @_;
    my @m;
    while ($text =~ /^\s*(\w+)\s*(?:#\s*\((?:[^;]|;(?=[^\n]*'''))*?\)\s*)?\b\Q$inst\E\s*\(/mg) { push @m, $1; }
    return grep { exists $module_defs{$_} } @m;
}
sub is_label { my ($text, $name) = @_; return $text =~ /\bbegin\s*:\s*\Q$name\E\b/; }
sub declaration {                                           # the declaring line of a signal, or undef
    my ($text, $sig) = @_;
    return $1 if $text =~ /^(\s*(?:input|output|inout|wire|reg|logic|var|\w+_t)\b[^;\n]*?\b\Q$sig\E\b[^\n]*)$/m;
    return undef;
}
sub type_of { my ($decl) = @_; return $decl =~ /\b(\w+_t)\b/ ? $1 : undef; }
sub definition_holds {                                      # does this definition contain $name as instance / label / signal?
    my ($definition, $name) = @_;
    my $t = $definition->{text};
    return defined(declaration($t, $name)) || is_label($t, $name) || instance_modules($t, $name);
}
sub pick_definition {                                       # first candidate that holds $next_name (or the first one)
    my ($candidates, $next_name) = @_;
    for my $definition (@$candidates) {
        return $definition if !defined($next_name) || definition_holds($definition, $next_name);
    }
    return $candidates->[0];
}
sub duplicate_note {                                        # " [dup m: file of N]" when m has several definitions
    my ($definition) = @_;
    my $count = scalar definitions_of($definition->{module});
    return $count > 1 ? " [dup $definition->{module}: $definition->{file} of $count]" : '';
}

my ($checked, $missing) = (0, 0);
for my $path (sort keys %paths) {
    my @part = split /\./, $path;
    shift @part;                                            # cmp_top
    my ($why, $note) = ('', '');
    my @top_definitions = definitions_of('cmp_top');
    my $current;                                            # the definition (module text) the walk is in
    if (!@top_definitions) { $why = 'module cmp_top not found (verif dir?)'; @part = (); }
    else { $current = pick_definition(\@top_definitions, $part[0]); $note .= duplicate_note($current); }
    for (my $i = 0; $i <= $#part; $i++) {
        my $text = $current->{text};
        my $name = $part[$i];
        my $next_name = $i < $#part ? $part[$i + 1] : undef;
        my @child = instance_modules($text, $name);
        if (@child) {
            my @candidates = map { definitions_of($_) } @child;
            $current = pick_definition(\@candidates, $next_name);
            $note .= " [$name: " . join('/', @child) . " -> $current->{module}]" if @child > 1 && defined $next_name;
            $note .= duplicate_note($current);
            next;
        }
        if (is_label($text, $name)) { next; }               # generate label: same module
        my $decl = declaration($text, $name);
        if (!defined $decl) {
            $why = "no instance, label or signal $name in module $current->{module} ($current->{file})"; last;
        }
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
    else { print "OK $path (module $current->{module}, root $current->{root})$note\n"; }
}

# ---- 4. DPI import used by the load check ----
$checked++;
if (defined $dpi_import) { print "OK DPI import read_64b_call ($dpi_import)\n"; }
else { $missing++; print "MISSING DPI import read_64b_call in the testbench sources\n"; }
print "paths_checked=$checked missing=$missing\n";
exit($missing ? 1 : 0);
