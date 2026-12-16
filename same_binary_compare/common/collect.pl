#!/usr/bin/perl
# ======================================================================================================================
# collect.pl - ONE comparison table from the result folders of the four ways (Markdown + CSV)
# ======================================================================================================================
# PURPOSE  Reads <results>/<way>/counts.txt (key=value, the same keys in every way; "-" = the design has no such counter,
#          "n/c" = not collected) and <way>/verdict.txt, and writes:
#            comparison.md   1. binary check (every way ran the same loadable image?), 2. "Complete comparison, one
#                            table" (rows 1-26 of the earlier comparison of the default binary), 3. "Exact hit / miss per
#                            cache", 4. golden check (only when the image is the default binary of common/golden.txt)
#            comparison.csv  the same two tables (column "table" = complete / exact), numbers without separators
#          Columns: every sub-folder with a counts.txt, in name order (1_..., 2_..., 3_cva6, 3_cva6_published, 4_...).
#          Missing ways are simply absent. Derived rows are computed here (never in the ways).
# INPUTS   collect.pl <results folder> [--golden FILE (default: golden.txt next to this script)]
# OUTPUTS  <results>/comparison.md, <results>/comparison.csv; prints the Markdown; exit 1 if the ways ran different images
# EXAMPLE  perl common/collect.pl results/20261216_120000
# ======================================================================================================================
use strict;
use warnings;
use File::Basename qw(dirname);

my $dir = shift @ARGV or die "usage: perl collect.pl <results folder> [--golden FILE]\n";
my $golden_file = dirname(__FILE__) . "/golden.txt";
while (@ARGV) { my $a = shift @ARGV; if ($a eq '--golden') { $golden_file = shift @ARGV; } else { die "unknown option $a\n"; } }
opendir(my $dh, $dir) or die "ERROR: cannot open $dir: $!\n";
my @ways = sort grep { -f "$dir/$_/counts.txt" } readdir $dh;
closedir $dh;
die "ERROR: no <way>/counts.txt under $dir\n" unless @ways;

my %c;                                                     # $c{way}{key} = value
for my $w (@ways) {
    open(my $f, '<', "$dir/$w/counts.txt") or die;
    while (<$f>) { s/\r?\n$//; $c{$w}{$1} = $2 if /^(\w+)=(.*)$/; }
    close $f;
    if (open(my $v, '<', "$dir/$w/verdict.txt")) { my $l = <$v> // ''; chomp $l; $c{$w}{verdict_line} = $l; close $v; }
}
my $isnum = sub { defined $_[0] && $_[0] =~ /^-?\d+(\.\d+)?$/ };
my $get = sub { my ($w, $k) = @_; my $v = $c{$w}{$k}; defined $v && $v ne '' ? $v : 'n/c' };
sub grp { my $v = shift; return $v unless $v =~ /^-?\d+$/; 1 while $v =~ s/^(-?\d+)(\d{3})/$1 $2/; $v }
my $fmt = sub { my $v = shift; $v =~ /^-?\d+$/ ? grp($v) : $v };
my $div = sub { my ($a, $b, $scale, $dec) = @_; ($isnum->($a) && $isnum->($b) && $b != 0) ? sprintf("%.${dec}f", $scale * $a / $b) : 'n/c' };
my $sub = sub { my ($a, @b) = @_; return 'n/c' unless $isnum->($a); for (@b) { return 'n/c' unless $isnum->($_); $a -= $_; } $a };
my $add = sub { my $s = 0; for (@_) { return 'n/c' unless $isnum->($_); $s += $_; } $s };

# ---- 1. same binary? ----
my %img; $img{$get->($_, 'image_sha256')}{$_} = 1 for @ways;
my $same = (keys %img) == 1;
my @md;
push @md, "# Same binary, four ways: D-cache comparison", "", "Results folder: `$dir`  ", "Ways: " . join(', ', @ways), "";
push @md, "## 1. Binary check", "";
push @md, "| Way | ELF sha256 | Loadable image sha256 | Verdict |", "|---|---|---|---|";
push @md, sprintf("| %s | %s | %s | %s |", $_, $get->($_, 'elf_sha256'), $get->($_, 'image_sha256'), $c{$_}{verdict_line} // $get->($_, 'verdict')) for @ways;
push @md, "", $same ? "**Same loadable image on every way: yes.**" : "**DIFFERENT images: the columns are NOT the same program. Do not compare.**", "";

# ---- 2. complete comparison ----
my %lab = map { $_ => ($c{$_}{label} // $_) } @ways;
my @rows;    # [number, item, sub(way) -> value, comparable]
my $sec = sub { push @rows, ['**' . $_[0] . '**', '**' . $_[1] . '**', sub { '' }, ''] };
my $row = sub { push @rows, [@_] };
my $kb = sub { my ($w) = @_; my $s = $get->($w, 'cache_shape'); $s =~ /^(\d+)\s*KB/ ? $1 * 1024 : undef };
my $demand = sub { my $w = shift; $add->($get->($w, 'load_misses'), $get->($w, 'store_misses')) };
my ($distinct)   = grep { $isnum->($_) } map { $c{$_}{distinct_lines} } @ways;       # 64-byte lines touched (Spike trace)
my ($distinct16) = grep { $isnum->($_) } map { $c{$_}{distinct_lines_16} } @ways;    # 16-byte lines touched
$sec->('A', 'SETUP');
$row->(1, 'Cache size / ways / line', sub { $get->($_[0], 'cache_shape') }, '–');
$row->(2, 'Prefetcher', sub { $get->($_[0], 'prefetch') }, '–');
$row->(3, 'What drives the cache', sub { $get->($_[0], 'driver') }, '–');
$row->(4, 'Simulator', sub { $get->($_[0], 'simulator') }, '–');
$row->(5, 'Pass check', sub { $c{$_[0]}{verdict_line} // $get->($_[0], 'verdict') }, '–');
$row->(6, 'Design / results folder', sub { $get->($_[0], 'design') . " / `$_[0]/`" }, '–');
$sec->('B', 'PROGRAM (same binary)');
$row->(7, 'Committed instructions', sub { $fmt->($get->($_[0], 'committed_instr')) }, '✔ (XiangShan: + final loop to the cycle limit)');
$row->(8, 'Committed loads', sub { $fmt->($get->($_[0], 'committed_loads')) }, '✔');
$row->(9, 'Committed stores', sub { $fmt->($get->($_[0], 'committed_stores')) }, '✔');
$sec->('C', 'TRAFFIC INTO THE D-CACHE');
$row->(10, 'Load requests seen', sub { $fmt->($get->($_[0], 'loads_seen')) . ' (' . $get->($_[0], 'loads_seen_basis') . ')' }, '✘');
$row->(11, 'Wrong-path loads (seen - committed)', sub { my $v = $get->($_[0], 'wrongpath_loads'); my $u = $get->($_[0], 'uncached_loads');
          $fmt->($v) . ($isnum->($u) && $u > 0 ? " cacheable + " . $fmt->($u) . " uncached" : '') }, '✘');
$row->(12, 'Store requests', sub { $fmt->($get->($_[0], 'stores_seen')) . ' (' . $get->($_[0], 'stores_seen_basis') . ')' }, '✘');
$row->(13, '`read_req` (CVA6: loads + write-miss line reads)', sub { $fmt->($get->($_[0], 'read_req')) }, '✘');
$sec->('D', 'MISSES AND REFILLS');
$row->(14, '**Lines fetched from L2 (primary misses + prefetch fills)**', sub { '**' . $fmt->($get->($_[0], 'lines_fetched')) . '**' }, '✔');
$row->(15, 'of which load misses', sub { $fmt->($get->($_[0], 'load_misses')) }, '✔');
$row->(16, 'of which store misses', sub { $fmt->($get->($_[0], 'store_misses')) }, '✔');
$row->(17, 'of which prefetch fills', sub { $fmt->($get->($_[0], 'prefetch_fills')) }, '✔');
$row->(18, 'Merged (secondary) misses', sub { my $w = shift; my $m = $get->($w, 'merged'); my ($l, $s) = ($get->($w, 'merged_loads'), $get->($w, 'merged_stores'));
          $fmt->($m) . ($isnum->($l) && $isnum->($s) ? " ($l load + $s store)" : ($c{$w}{merged_note} ? " ($c{$w}{merged_note})" : '')) }, '✔ (depends on accesses in flight)');
$row->(19, 'Load-pipe hit / miss events', sub { my $h = $get->($_[0], 'loadpipe_hits'); $h eq '-' ? '–' : $fmt->($h) . ' / ' . $fmt->($get->($_[0], 'loadpipe_misses')) . ' (incl. replays)' }, '✘');
$sec->('E', 'DERIVED');
$row->(20, 'Lines fetched per 1000 committed accesses', sub { my $w = shift; $div->($get->($w, 'lines_fetched'), $add->($get->($w, 'committed_loads'), $get->($w, 'committed_stores')), 1000, 3) }, '✔');
$row->(21, 'Bytes refilled (lines x line size)', sub { my $w = shift; my ($l, $b) = ($get->($w, 'lines_fetched'), $get->($w, 'line_bytes'));
          ($isnum->($l) && $isnum->($b)) ? grp($l * $b) . ' B' : 'n/c' }, '✔');
$row->(22, 'Merged share = merged / (demand misses + merged)', sub { my $w = shift; my $m = $get->($w, 'merged');
          my $p = $div->($m, $add->($demand->($w), $m), 100, 1); $p eq 'n/c' ? $p : "$p %" }, '✔');
$row->(23, 'Prefetch share of fills', sub { my $w = shift; my $p = $div->($get->($w, 'prefetch_fills'), $get->($w, 'lines_fetched'), 100, 1); $p eq 'n/c' ? $p : "$p %" }, '✔');
$row->(24, "Hit %, each design's own definition", sub { my $w = shift; my $h = $get->($w, 'hit_pct_own'); ($h =~ /^[\d.]+$/ ? "$h %" : $h) . ' (' . $get->($w, 'hit_pct_basis') . ')' }, '✘');
$sec->('F', 'TIME');
$row->(25, 'Cycles', sub { my $w = shift; $fmt->($get->($w, 'cycles')) . ' (' . $get->($w, 'cycles_note') . ')' }, '✘');
$row->(26, 'Miss type', sub { my $w = shift; my $d = $demand->($w); my $kbytes = $kb->($w);
          my $lb = $get->($w, 'line_bytes');
          # footprint in THIS design's line size (the trace gives 64-byte and 16-byte line counts)
          my $n = ($lb eq '16') ? $distinct16 : ($lb eq '64' ? $distinct : undef);
          return 'n/c' unless $isnum->($d) && defined $n && $isnum->($n);
          my $fp = $n * $lb;
          my $txt = sprintf('program touches %d lines of %d B (%.1f KB)', $n, $lb, $fp / 1024);
          $txt .= (defined $kbytes && $fp <= $kbytes) ? ', fits the cache' : ', larger than the cache';
          $txt .= ($d <= $n) ? "; $d demand fetches <= lines touched: cold only" : "; $d demand fetches > lines touched (+" . ($d - $n) . "): wrong-path lines or evictions";
          $txt }, '✔');

push @md, "## 2. Complete comparison, one table", "";
push @md, '"–" = no such counter in that design; "n/c" = not collected; last column: ✔ = comparable across designs.', "";
push @md, '| # | Item | ' . join(' | ', map { $lab{$_} } @ways) . ' | Comparable? |';
push @md, '|---|---|' . join('', map { '---|' } @ways) . '---|';
my @csv = (join(',', 'table', '#', 'item', (map { $lab{$_} } @ways), 'comparable'));
my $csvq = sub { my $v = shift; $v =~ s/\*\*//g; $v =~ s/`//g; $v =~ s/(\d) (\d{3})/$1$2/g while $v =~ /\d \d{3}/; $v =~ /[",\n]/ ? '"' . ($v =~ s/"/""/gr) . '"' : $v };
for my $r (@rows) {
    my ($n, $item, $f, $cmp) = @$r;
    my @vals = map { $f->($_) } @ways;
    push @md, "| $n | $item | " . join(' | ', @vals) . " | $cmp |";
    push @csv, join(',', 'complete', map { $csvq->($_) } $n, $item, @vals, $cmp) unless $item =~ /^\*\*[A-Z ()-]+\*\*$/ && $n =~ /^\*\*/;
}

# ---- 3. exact hit / miss ----
push @md, "", "## 3. Exact hit / miss per cache", "";
push @md, "Hit = served without a line fetch; merged = joined a line fetch already in flight; miss = started a line fetch (primary).",
          "Hit % = hit / requests; primary-miss % = miss / requests. Bases differ (column \"Requests counted\").", "";
push @md, "| Cache | Kind | Requests counted | Hit | Merged | Miss (line fetched) | Hit % | Primary-miss % |", "|---|---|---|---|---|---|---|---|";
push @csv, '', join(',', 'table', 'cache', 'kind', 'requests', 'hit', 'merged', 'miss', 'hit_pct', 'primary_miss_pct', 'basis');
for my $w (@ways) {
    my %k;
    for my $kind (qw(load store)) {
        $k{$kind} = { req => $get->($w, "${kind}_requests"), hit => $get->($w, "${kind}_hits"),
                      mg => $get->($w, "merged_${kind}s"), miss => $get->($w, "${kind}_misses") };
    }
    my $areq = $add->($k{load}{req}, $k{store}{req});
    my $amg = $get->($w, 'merged');
    my $amiss = $add->($k{load}{miss}, $k{store}{miss});
    $k{all} = { req => $areq, hit => $sub->($areq, $amiss, $amg), mg => $amg, miss => $amiss };
    my $pf = $get->($w, 'prefetch_fills');
    for my $kind (qw(load store all)) {
        my $e = $k{$kind};
        my $hp = $div->($e->{hit}, $e->{req}, 100, 3); my $mp = $div->($e->{miss}, $e->{req}, 100, 3);
        my $mg = $e->{mg} eq '-' ? '(not split)' : $fmt->($e->{mg});
        my $miss = $fmt->($e->{miss}) . (($kind eq 'all' && $isnum->($pf) && $pf > 0) ? " (+$pf prefetch)" : '');
        my $kn = $kind eq 'all' ? '**all**' : "${kind}s";
        push @md, sprintf("| %s | %s | %s | %s | %s | %s | %s | %s |", $kind eq 'load' ? $lab{$w} : '', $kn, $fmt->($e->{req}), $fmt->($e->{hit}), $mg, $miss,
                          $hp eq 'n/c' ? $hp : "$hp %", $mp eq 'n/c' ? $mp : "$mp %");
        push @csv, join(',', 'exact', map { $csvq->($_) } $lab{$w}, $kind, $e->{req}, $e->{hit}, $e->{mg}, $e->{miss}, $hp, $mp, $get->($w, 'exact_basis'));
    }
}
push @md, "", "Bases: " . join('; ', map { "$lab{$_}: " . $get->($_, 'exact_basis') } @ways) . ".";

# ---- 4. golden check ----
my %g;
if (open(my $gf, '<', $golden_file)) { while (<$gf>) { s/\r?\n$//; next if /^#/ || !/=/; my ($k, $v) = split /=/, $_, 2; $g{$k} = $v; } close $gf; }
push @md, "", "## 4. Golden check (default binary)", "";
if ($same && defined $g{image_sha256} && exists $img{$g{image_sha256}}) {
    my ($ok, $bad) = (0, 0);
    push @md, "The image is the default binary (CVA6 CoreMark rv64im); expected numbers from `common/golden.txt`:", "",
              "| Way | Counter | Expected | This run | |", "|---|---|---|---|---|";
    for my $k (sort grep { /\./ } keys %g) {
        my ($w, $key) = split /\./, $k, 2;
        next unless $c{$w};
        my $have = $get->($w, $key);
        my $m = ($have eq $g{$k}) ? '✔' : '✘';
        $m eq '✔' ? $ok++ : $bad++;
        push @md, "| $w | $key | $g{$k} | $have | $m |";
    }
    push @md, "", "**Golden check: $ok match, $bad differ.**";
} else {
    push @md, "Not the default binary (or not one image): no golden numbers.";
}
push @md, "";

open(my $om, '>', "$dir/comparison.md") or die; print $om join("\n", @md); close $om;
open(my $oc, '>', "$dir/comparison.csv") or die; print $oc join("\n", @csv), "\n"; close $oc;
print join("\n", @md);
exit($same ? 0 : 1);
