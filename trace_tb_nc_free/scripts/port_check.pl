#!/usr/bin/perl
# ======================================================================================================================
# port_check.pl - static connection check of one build of the NC-free trace test bed (no simulator needed)
# ======================================================================================================================
# For every instance of a module that is defined in the given files: every .port( ) must be a port of that module,
# every #(.PARAM( )) must be a parameter of it, and ports left out are listed. `ifdef / `ifndef / `else / `endif are
# resolved with the defines given (-D NAME), so each build is checked as it is compiled. Comments are removed first.
# Only ANSI-style module headers are parsed for ports (all modules this test bed instantiates are ANSI style); a module
# whose ports cannot be read is reported and its instances are skipped.
# USAGE   perl scripts/port_check.pl [-D NAME]... file.v ...      (exit code 0 = no unknown port or parameter)
# EXAMPLE . scripts/ncf_tb_lists.sh; perl scripts/port_check.pl -D NCF_SINGLE_L2 $(ncf_files single_l2 new)
# ======================================================================================================================
use strict; use warnings;
my %defined; my @files;
while (@ARGV) { my $a = shift @ARGV; if ($a eq '-D') { $defined{shift @ARGV} = 1 } else { push @files, $a } }

sub preprocess {                      # comments out, `ifdef / `ifndef / `else / `endif resolved
    my ($text) = @_;
    $text =~ s{/\*.*?\*/}{ }gs;
    $text =~ s{//[^\n]*}{}g;
    my @out;
    my @frames;                       # one per open `ifdef: [active before it, condition true, in the else part]
    my $active = 1;                   # the current line is compiled
    for my $line (split /\n/, $text) {
        if ($line =~ /^\s*`(ifdef|ifndef)\s+(\w+)/) {
            my $cond = ($1 eq 'ifdef') ? (exists $defined{$2} ? 1 : 0) : (exists $defined{$2} ? 0 : 1);
            push @frames, [$active, $cond, 0];
            $active = $active && $cond;
            push @out, ''; next;
        }
        if ($line =~ /^\s*`else\b/)  { my $fr = $frames[-1]; $fr->[2] = 1; $active = $fr->[0] && !$fr->[1]; push @out, ''; next; }
        if ($line =~ /^\s*`endif\b/) { my $fr = pop @frames; $active = $fr->[0]; push @out, ''; next; }
        $defined{$1} = 1 if $active && $line =~ /^\s*`define\s+(\w+)/;
        push @out, $active ? $line : '';
    }
    return join "\n", @out;
}

my (%ports, %params, %text_of);
for my $f (@files) {
    open my $h, '<', $f or die "cannot open $f\n"; local $/; my $t = <$h>; close $h;
    $t =~ s/\r//g;
    $text_of{$f} = preprocess($t);
}
for my $f (@files) {
    my $t = $text_of{$f};
    while ($t =~ /\bmodule\s+(\w+)\s*(#\s*\((.*?)\)\s*)?\((.*?)\)\s*;/gs) {
        my ($name, $plist, $portlist) = ($1, $3 // '', $4);
        my %p; $p{$1} = 1 while $plist =~ /\bparameter\s+(?:integer\s+|\[[^\]]*\]\s*)?(\w+)/g;
        my %q; $q{$1} = 1 while $portlist =~ /\b(?:input|output|inout)\b\s*(?:wire|reg)?\s*(?:signed)?\s*(?:\[[^\]]*\])?\s*(\w+)/g;
        $ports{$name} = \%q if %q; $params{$name} = \%p;
        print "NOTE: no ANSI ports read for module $name ($f)\n" unless %q;
    }
}
my ($errors, $instances) = (0, 0);
for my $f (@files) {
    my $t = $text_of{$f};
    while ($t =~ /\b(\w+)\s*(#\s*\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\))?\s*(\w+)\s*\(\s*(\..*?)\)\s*;/gs) {
        my ($mod, $pblock, $inst, $cblock) = ($1, $2 // '', $3, $4);
        next unless exists $ports{$mod};
        $instances++;
        my %seen;
        while ($cblock =~ /\.(\w+)\s*\(/g) {
            $seen{$1} = 1;
            unless ($ports{$mod}{$1}) { print "ERROR $f: $mod $inst: .$1 is not a port of $mod\n"; $errors++; }
        }
        while ($pblock =~ /\.(\w+)\s*\(/g) {
            unless ($params{$mod}{$1}) { print "ERROR $f: $mod $inst: parameter $1 is not a parameter of $mod\n"; $errors++; }
        }
        my @open = sort grep { !$seen{$_} } keys %{$ports{$mod}};
        printf "%-26s %-22s %3d ports connected%s\n", $mod, $inst, scalar(keys %seen), @open ? ", NOT connected: @open" : "";
    }
}
print "port_check: $instances instances checked, $errors errors\n";
exit($errors ? 1 : 0);
