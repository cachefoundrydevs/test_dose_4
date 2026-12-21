#!/usr/bin/env perl
# ============================================================================
# check_test_side.pl - static checks of cache_for_vivado (no simulator needed)
# ============================================================================
# cache_v8_NC_unsupport/cache_for_vivado (2026-12-21): copy of cache_v7_freeze/cache_for_vivado/scripts/check_test_side.pl;
#   lists are filelists/rtl_nc_free.f (the NC-free cache ../rtl, staged as frozen/rtl) and filelists/test_side.f (cache_v8
#   dummy L2 / merge staged as v8tree/, NC-free wrapper and L2 port arbiter, test tops, hub, models); ${NCF} / ${V8}
#   expanded as in make_filelist.sh. "frozen" in the messages below = the cache under test.
# IN SIMPLE WORDS
#   Before a long Vivado run, this script answers four questions about the
#   test side, by reading the source only:
#     1 FILES    does every file named in the compile lists exist?
#     2 MODULES  is every module that the test side instantiates defined in
#                ../rtl, ../dummy_l2, ../wrapper or the test side itself?
#     3 PORTS    does every named connection .name( of every test-side
#                instance name a real port (or parameter) of the child?
#     4 PATHS    does every hierarchical reference of the test side
#                (dut.u_ports.u_dcache.g_bank[0].u_bank.u_s1.xyz) reach a
#                declared name of the frozen RTL / the test tops?
#   It reuses the tokenizer, classifier and path walker of the cache_v7
#   rename tools (../../cache_v7/scripts/VRename.pm, inventory.pl), so the
#   path rules are those that renamed the benches.
#
# USAGE (from cache_for_vivado/)
#   perl scripts/check_test_side.pl            # report on the console
#   perl scripts/check_test_side.pl report.txt # also write it to a file
#   Exit code 0 = no problem found, 1 = problems listed.
#
# LIMITS
#   - `ifdef branches are NOT evaluated: both branches are checked (a path
#     inside `ifdef X counts even if X is never defined).
#   - Widths and unconnected ports are not checked; generate-for indices are
#     not bounds-checked; a path is resolved by names only.
#   - Paths into a module whose instance is created through a macro type
#     (`L1D_TB_TOP dut) are checked against every type the macro may stand
#     for; with a head declared in an include file (dut, u_snp, u_mem), the
#     types are listed in %HEAD_TYPES below.
# ============================================================================
use strict;
use warnings;
use FindBin;
use File::Path qw(make_path remove_tree);
use File::Basename qw(dirname basename);
use File::Copy qw(copy);
use Cwd qw(abs_path getcwd);

my $here  = abs_path("$FindBin::Bin/..");                 # cache_for_vivado/
my $tools = abs_path("$here/../../cache_v7/scripts");     # VRename.pm, inventory.pl
die "rename tools not found in $here/../../cache_v7/scripts\n" unless $tools && -f "$tools/VRename.pm";
unshift @INC, $tools;
require VRename;
VRename->import(qw(tokenize classify read_file sig_index map_hier %KEYWORDS));
our %KEYWORDS;
{ no warnings 'once'; *KEYWORDS = \%VRename::KEYWORDS; }

my $NCF = $ENV{NCF} // q(..);               # NC-free: the cache folder (as scripts/make_filelist.sh)
my $V8  = $ENV{V8}  // q(../../cache_v8);   # NC-free: cache_v8 (dummy L2, AXI merge)
my $report = shift @ARGV;
my @out;
sub say_ { push @out, join('', @_); print join('', @_), "\n"; }

# ---- macro module types and heads declared in include files ----
my %MACRO_TYPES = (
    'L1D_TB_TOP' => [qw(l1d_top_axi l1d_top_single_port_axi)],            # tb/common/tb_top_select.vh
);
my %HEAD_TYPES = (
    'dut'   => [qw(l1d_top_axi l1d_top_single_port_axi l1d_top_axi_ports)],  # tb_dir_common / tb_s0_common / tb_ports_common / tb_spec_common
    'u_snp' => [qw(snoop_gen)],
    'u_mem' => [qw(axi_mem_model)],
);

# ---- 1 FILES: the compile lists ----
sub read_list {      # returns (files relative to cache_for_vivado, missing)
    my ($list, $base) = @_;      # $base: folder the list paths are relative to (from cache_for_vivado)
    my (@f, @miss);
    open(my $fh, '<', "$here/$list") or do { push @miss, "$list (the list itself)"; return (\@f, \@miss); };
    while (my $l = <$fh>) {
        $l =~ s/\r?\n$//;
        $l =~ s{//.*$}{};
        $l =~ s/^\s+|\s+$//g;
        next if $l eq '' || $l =~ /^#/ || $l =~ /^-/ || $l =~ /^\+/;
        $l =~ s/\$\{NCF\}/$NCF/g; $l =~ s/\$\{V8\}/$V8/g;     # NC-free: expand the folder variables as make_filelist.sh does
        my $p = $base eq q() ? $l : "$base/$l";
        if (-f "$here/$p") { push @f, $p; } else { push @miss, "$list: $l"; }
    }
    close $fh;
    return (\@f, \@miss);
}
my (@rtl, @dl2, @wrp, @side, @missing);
{
    # NC-free: the cache list filelists/rtl_nc_free.f, then test_side.f split into the dummy L2 of cache_v8, the wrappers
    # (cache_v8 AXI merge / re-tag, NC-free single-port wrapper, L2 port arbiter) and the rest of the test side
    my ($f, $m) = read_list('filelists/rtl_nc_free.f', '');  push @rtl, @$f; push @missing, @$m;
    ($f, $m)    = read_list('filelists/test_side.f', '');    push @missing, @$m;
    for my $p (@$f) {
        if    ($p =~ m{/dummy_l2/})                  { push @dl2,  $p; }
        elsif ($p =~ m{/wrapper/|/L2_port_arbiter/}) { push @wrp,  $p; }
        else                                         { push @side, $p; }
    }
}
my @benches = map { "tb/tests/" . basename($_) } (glob("$here/tb/tests/*.v"), glob("$here/tb/tests/*.sv"));
my @incs    = map { "tb/common/" . basename($_) } glob("$here/tb/common/*.vh");
# every test named in a test list must have its bench file
my @tests_missing;
for my $lst (glob("$here/sim/*.txt")) {
    open(my $fh, '<', $lst) or next;
    while (my $l = <$fh>) {
        $l =~ s/\r?\n$//; next if $l =~ /^\s*(#|$)/;
        my ($t) = split ' ', $l;
        push @tests_missing, basename($lst) . ": $t" unless -f "$here/tb/tests/$t.v" || -f "$here/tb/tests/$t.sv";
    }
    close $fh;
}
my %seen_tm; @tests_missing = grep { !$seen_tm{$_}++ } @tests_missing;
my $n_files = @rtl + @dl2 + @wrp + @side;
say_("1 FILES    ", (@missing || @tests_missing) ? "FAIL" : "PASS",
     "  (rtl " . scalar(@rtl) . ", dummy_l2 " . scalar(@dl2) . ", wrapper " . scalar(@wrp) . ", test side " . scalar(@side)
     . ", benches " . scalar(@benches) . ", include files " . scalar(@incs) . ")");
say_("    missing: $_") for @missing;
say_("    test without a bench file: $_") for @tests_missing;

# ---- stage every existing file into one tree and take the inventory ----
my $tmp = ($ENV{TMPDIR} // $ENV{TEMP} // '/tmp') . "/check_test_side_$$";
$tmp =~ s{\\}{/}g;                     # Windows TEMP: glob() needs forward slashes
remove_tree($tmp);
my %group_of;     # staged file -> group (rtl, dummy_l2, wrapper, test)
my @test_files = (@side, @benches, @incs);
my %uniq;
for my $p (@rtl, @dl2, @wrp, @test_files) {
    next if $uniq{$p}++;
    (my $rel = $p) =~ s{^\.\./\.\./}{v8tree/};   # NC-free: ../../cache_v8/... -> v8tree/cache_v8/...
    $rel =~ s{^\.\./}{frozen/};                   # ../rtl, ../wrapper, ../L2_port_arbiter (the NC-free cache) -> frozen/...
    make_path(dirname("$tmp/src/$rel"));
    copy("$here/$p", "$tmp/src/$rel") or die "copy $p: $!";
    $group_of{"$tmp/src/$rel"} = $p;
}
# the include folder of the RTL (l1d_defines.vh ...)
for my $h (glob("$here/../rtl/include/*.vh")) {
    make_path("$tmp/src/frozen/rtl/include");
    copy($h, "$tmp/src/frozen/rtl/include/" . basename($h));
}
my $rc = system("perl \"$tools/inventory.pl\" \"$tmp/src\" \"$tmp/inv\" > \"$tmp/inventory.log\" 2>&1");
die "inventory.pl failed, see $tmp/inventory.log\n" if $rc != 0;

my (%decl, %ports, %params, %gparam, %modset, %mod_file);
for my $p (glob("$tmp/inv/*.tsv")) {
    my ($m) = $p =~ m{([^/\\]+)\.tsv$};
    open(my $fh, '<', $p) or die;
    while (<$fh>) {
        chomp; s/\r$//;
        if (/^# module (\S+) \((.*)\)/) { $mod_file{$1} = $2; next; }
        next if /^#/;
        my ($k, $n) = split /\t/;
        next unless defined $n;
        if ($m eq '_global') { $gparam{$n} = 1 if $k eq 'global_param'; $decl{_global}{$n} = $k; next; }
        next if $m =~ /^_/;
        $decl{$m}{$n} = $k;
        $ports{$m}{$n}  = 1 if $k =~ /^port_/;
        $params{$m}{$n} = 1 if $k eq 'parameter';
    }
    close $fh;
    $modset{$m} = 1 unless $m =~ /^_/;
}
# modules that take the shared parameter list `L1D_PARAMS
my %takes_l1d_params;
for my $m (keys %mod_file) {
    my $f = $mod_file{$m};
    $f = "$tmp/$f" unless -f $f;
    next unless -f $f;
    $takes_l1d_params{$m} = 1 if read_file($f) =~ /`L1D_PARAMS\b/;
}
my %macro_types;
$macro_types{$_}       = $MACRO_TYPES{$_} for keys %MACRO_TYPES;
$macro_types{'@' . $_} = $HEAD_TYPES{$_}  for keys %HEAD_TYPES;
my %cls_modset = (%modset, map { ("`$_" => 1) } keys %MACRO_TYPES);
for my $mac (keys %MACRO_TYPES) {      # a macro type: a port must exist in every type it may stand for
    my @t = @{ $MACRO_TYPES{$mac} };
    for my $n (keys %{ $ports{ $t[0] } || {} }) { $ports{"`$mac"}{$n} = 1 if !grep { !$ports{$_}{$n} } @t; }
    for my $n (keys %{ $params{ $t[0] } || {} }) { $params{"`$mac"}{$n} = 1 if !grep { !$params{$_}{$n} } @t; }
}

# include-file names (localparams of l1d_fields.vh ...): a path may end on one (r_req[...REQ_PF_BIT])
my %gnames = map { $_ => $_ } keys %{ $decl{_global} || {} };

# ---- 2 MODULES, 3 PORTS, 4 PATHS over the test side ----
my (@fail2, @fail3, @fail4, %path_ok, %path_bad);
my ($n_conn, $n_inst, $n_paths) = (0, 0, 0);
for my $p (@test_files, @dl2, @wrp) {
    next unless -f "$here/$p";
    my $text = read_file("$here/$p");
    my $t    = tokenize($text);
    my $role = classify($t, \%cls_modset);
    my $sig  = sig_index($t);
    # MODULES: an identifier followed by #( or by "name (" at statement level that is no known module
    for my $k (0 .. $#$sig - 2) {
        my ($ty, $tx) = @{ $t->[ $sig->[$k] ] };
        next unless $ty eq 'id' && !$KEYWORDS{$tx};
        my $prev = $k > 0 ? $t->[ $sig->[$k-1] ][1] : ';';
        next unless $prev =~ /^(;|end|endgenerate|begin|\)|endtask|endfunction|else)$/;
        next if $k >= 2 && $t->[ $sig->[$k-2] ][1] eq ':';   # "begin : label" is a block name, not a module
        my $n1 = $t->[ $sig->[$k+1] ];
        my $n2 = $t->[ $sig->[$k+2] ];
        my $is_inst = ($n1->[1] eq '#' && $n2->[1] eq '(') || ($n1->[0] eq 'id' && !$KEYWORDS{ $n1->[1] } && $n2->[1] eq '(');
        next unless $is_inst;
        next if $prev eq ')' ;          # e.g. "if (x) foo (..)" is not a declaration context we care about
        $n_inst++;
        push @fail2, "$p: module $tx is instantiated but defined nowhere in the compile lists" unless $modset{$tx};
    }
    my ($new, $err) = map_hier($t, $role, {}, \%decl, \%macro_types, \%gnames);
    push @fail4, map { "$p: $_" } @$err;
    for my $i (0 .. $#$t) {
        my $r = $role->[$i] or next;
        my $n = $t->[$i][1];
        if ($r->{role} eq 'child_port') {
            $n_conn++;
            push @fail3, "$p: .$n is not a port of $r->{child}" unless $ports{ $r->{child} }{$n};
        } elsif ($r->{role} eq 'child_param') {
            $n_conn++;
            (my $c = $r->{child}) =~ s/^`//;
            my @types = $MACRO_TYPES{$c} ? @{ $MACRO_TYPES{$c} } : ($c);
            for my $ty (@types) {
                push @fail3, "$p: .$n is not a parameter of $ty"
                    unless $params{$ty}{$n} || ($gparam{$n} && $takes_l1d_params{$ty});
            }
        } elsif ($r->{role} eq 'hier') {
            $n_paths++;
        }
    }
}
my %u;
@fail2 = grep { !$u{$_}++ } @fail2; %u = ();
@fail3 = grep { !$u{$_}++ } @fail3; %u = ();
@fail4 = grep { !$u{$_}++ } @fail4;
# benches listed in sim/tests_disabled.txt (with the reason) are checked too, but their problems are expected:
# they are reported apart and do not make the result FAIL
my %disabled;
if (open(my $dh, '<', "$here/sim/tests_disabled.txt")) {
    while (my $l = <$dh>) { $l =~ s/\r?\n$//; next if $l =~ /^\s*(#|$)/; my ($n) = split ' ', $l; $disabled{$n} = 1; }
    close $dh;
}
my @expected;
for my $list (\@fail2, \@fail3, \@fail4) {
    my @keep;
    for my $e (@$list) {
        my ($bench) = $e =~ m{^tb/tests/(\w+)\.s?v:};
        if (defined $bench && $disabled{$bench}) { push @expected, $e; } else { push @keep, $e; }
    }
    @$list = @keep;
}
say_("2 MODULES  ", @fail2 ? "FAIL (" . scalar(@fail2) . ")" : "PASS", "  ($n_inst instances)");
say_("    $_") for @fail2;
say_("3 PORTS    ", @fail3 ? "FAIL (" . scalar(@fail3) . ")" : "PASS", "  ($n_conn named connections)");
say_("    $_") for @fail3;
say_("4 PATHS    ", @fail4 ? "FAIL (" . scalar(@fail4) . ")" : "PASS", "  ($n_paths hierarchical name uses)");
say_("    $_") for @fail4;
my %per_bench; for (@expected) { my ($b) = m{^tb/tests/(\w+)}; $per_bench{$b}++; }
say_("   DISABLED benches (sim/tests_disabled.txt), problems expected and not counted: ",
     join(', ', map { "$_ ($per_bench{$_})" } sort keys %per_bench) || 'none');
say_("    $_") for grep { !/: path \w+: head \w+ is not an instance/ } @expected;   # the "head is not an instance" lines follow from the bad ports
my $all = !(@missing || @tests_missing || @fail2 || @fail3 || @fail4);
say_($all ? "RESULT: PASS" : "RESULT: FAIL");
remove_tree($tmp) unless $ENV{KEEP_TMP};
if ($report) {
    open(my $rh, '>', $report) or die "$report: $!";
    print $rh "check_test_side.pl (" . scalar(localtime) . ")\n";
    print $rh "$_\n" for @out;
    close $rh;
}
exit($all ? 0 : 1);
