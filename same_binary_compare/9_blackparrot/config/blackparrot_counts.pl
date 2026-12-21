#!/usr/bin/perl
# ======================================================================================================================
# blackparrot_counts.pl - the "SB key=value" lines of way 9 (config/sb_monitor.sv) -> the counts.txt keys of collect.pl
# ======================================================================================================================
# IN SIMPLE WORDS
#   The monitor prints its own counter names; common/collect.pl wants the keys every way writes (common/README.md).
#   This script maps one to the other, computes the derived values only when every input is a number ("n/c"
#   otherwise) and writes "-" where BlackParrot has no such counter. Same key list as ways 6 / 10 / 11.
#   Numbers are the snapshot at the commit of the tohost store (the monitor's plain keys), not the end of the drain.
#   BlackParrot's L1D (UCE unicore, e_bp_default_cfg) has ONE MSHR with hit-under-miss: a miss sends one request to
#   the cache engine (UCE); a second miss while that one is in flight sends nothing and is replayed later. Those
#   replays are reported as "merged" (requests held, not split by line), like CVA6's "requests on hold".
# INPUTS   blackparrot_counts.pl < counts_raw.txt   (key=value, the monitor's names, "SB " already removed)
# OUTPUTS  stdout: key=value lines (the counter part of counts.txt)
# EXAMPLE  perl config/blackparrot_counts.pl < out/counts_raw.txt >> out/counts.txt
# ======================================================================================================================
use strict;
use warnings;

my %v;
while (<STDIN>) { s/\r?\n$//; $v{$1} = $2 if /^(\w+)=(.*)$/; }
my $n   = sub { my $k = shift; (defined $v{$k} && $v{$k} =~ /^\d+$/) ? $v{$k} : undef };
my $g   = sub { my $x = $n->($_[0]); defined $x ? $x : 'n/c' };
my $all = sub { for (@_) { return 0 unless defined $n->($_); } 1 };
my @o;
my $put = sub { push @o, "$_[0]=$_[1]" };

# ---- program (commit port, snapshot at the commit of the tohost store, that store included) ----
$put->('committed_instr',  $g->('committed_instr'));
$put->('committed_loads',  $g->('committed_loads'));
$put->('committed_stores', $g->('committed_stores'));
$put->('committed_amos',   $g->('committed_amos'));
$put->('committed_basis', 'commit_pkt.instret of bp_be_calculator_top (minstret rule), up to and including the tohost store; opcode of commit_pkt.instr: LOAD / LOAD-FP / LR = load, STORE / STORE-FP / SC = store, other AMOs apart');
# ---- traffic into the cache (TV stage of bp_be_dcache, first pass; the late fill replay is not counted) ----
$put->('loads_seen', $g->('dc_load_lookups'));
$put->('loads_seen_basis', 'cacheable load lookups in the TV stage of bp_be_dcache, first pass (wrong-path loads and replays of held misses included)');
if ($all->('dc_load_lookups', 'committed_loads')) {
    my $w = $v{dc_load_lookups} - $v{committed_loads};
    $put->('wrongpath_loads', $w >= 0 ? $w : 'n/c');
    $put->('wrongpath_note', $w >= 0 ? 'cacheable TV load lookups - committed loads: wrong path AND replays of held misses (merged_loads); uncached loads apart'
                                     : "negative ($w): fewer lookups than committed loads, check the taps");
} else { $put->('wrongpath_loads', 'n/c'); }
$put->('uncached_loads', $g->('dc_uncached_loads'));
$put->('uncached_loads_basis', 'e_uc_load requests accepted by the UCE (16550 LSR polls of the default binary)');
$put->('uncached_stores', $g->('dc_uncached_stores'));
$put->('read_req', '-');
$put->('stores_seen', $g->('dc_store_lookups'));
$put->('stores_seen_basis', 'cacheable store / SC / AMO lookups in the TV stage, first pass');
# ---- misses and refills ----
$put->('lines_fetched', $g->('dc_fills'));
$put->('lines_fetched_basis', 'tag_mem set_tag packets accepted by bp_be_dcache = lines installed by a UCE fill (64 B, 4 beats of 128 bit)');
$put->('load_misses',  $g->('dc_load_miss_requests'));
$put->('store_misses', $g->('dc_store_miss_requests'));
$put->('misses_basis', 'e_miss_load / e_miss_store requests accepted by the UCE (write-allocate; each one fetches one line)');
$put->('prefetch_fills', '0');
my ($ml, $ms) = ($n->('dc_load_held'), $n->('dc_store_held'));
$put->('merged', (defined $ml && defined $ms) ? $ml + $ms : 'n/c');
$put->('merged_loads', $g->('dc_load_held'));
$put->('merged_stores', $g->('dc_store_held'));
$put->('merged_note', 'requests that missed in TV while the one MSHR was busy: no request sent, replayed (not split by line)');
$put->('vc_hits', '-');
$put->('loadpipe_hits', '-');
$put->('loadpipe_misses', '-');
# ---- exact hit / miss: requests = hits + misses sent + held (an identity of the TV stage, checked below) ----
$put->('load_requests', $g->('dc_load_lookups'));
$put->('load_hits', $g->('dc_load_hits'));
$put->('store_requests', $g->('dc_store_lookups'));
$put->('store_hits', $g->('dc_store_hits'));
$put->('exact_basis', 'cacheable TV-stage lookups of bp_be_dcache, first pass (incl. wrong path and replays); hit = finished in TV; miss = request sent to the UCE; merged = held while the MSHR was busy');
if ($all->('dc_load_lookups', 'dc_store_lookups', 'dc_load_hits', 'dc_store_hits') && $v{dc_load_lookups} + $v{dc_store_lookups} > 0) {
    my $t = $v{dc_load_lookups} + $v{dc_store_lookups};
    $put->('hit_pct_own', sprintf('%.3f', 100 * ($v{dc_load_hits} + $v{dc_store_hits}) / $t));
} else { $put->('hit_pct_own', 'n/c'); }
$put->('hit_pct_basis', '(TV load + store hits) / (TV load + store lookups), cacheable, first pass');
# ---- checks ----
for my $k (qw(load store)) {
    if ($all->("dc_${k}_lookups", "dc_${k}_hits", "dc_${k}_miss_requests", "dc_${k}_held")) {
        my $s = $v{"dc_${k}_hits"} + $v{"dc_${k}_miss_requests"} + $v{"dc_${k}_held"};
        $put->("${k}_identity_check", ($s == $v{"dc_${k}_lookups"} ? 'equal' : 'differs') . " (hits + misses + held $s, lookups " . $v{"dc_${k}_lookups"} . ")");
    } else { $put->("${k}_identity_check", 'n/c'); }
}
if ($all->('dc_load_miss_requests', 'dc_store_miss_requests', 'dc_fills', 'dc_fill_beats')) {
    my $s = $v{dc_load_miss_requests} + $v{dc_store_miss_requests};
    $put->('fill_check', ($s == $v{dc_fills} ? 'equal' : 'differs') . " (miss requests $s, set_tag fills $v{dc_fills}, fill beats $v{dc_fill_beats} = 4 per line expected)");
} else { $put->('fill_check', 'n/c'); }
$put->('writebacks', $g->('dc_dirty_line_reads'));
$put->('writebacks_basis', 'data_mem read packets accepted by bp_be_dcache: the UCE reads a dirty victim line to write it back');
for my $k (qw(dc_dirty_victims dc_late_returns dc_uncached_lookups dc_uncached_returns dc_other_requests dc_fill_beats
              dc_load_held dc_store_held uart_chars)) {
    $put->($k, $g->($k));
}
# totals to the end of the drain (after the tohost store)
for my $k (qw(committed_instr dc_load_lookups dc_store_lookups dc_fills dc_dirty_line_reads dc_uncached_loads)) {
    $put->("${k}_total", $g->("${k}_total"));
}
# ---- time ----
$put->('cycles', $g->('end_cycle'));
$put->('cycles_note', 'core cycles from reset release to the commit of the tohost store (incl. the testbench config loader, about 100 cycles, before the first instruction)');
$put->('program_cycles', $all->('end_cycle', 'program_start_cycle') ? $v{end_cycle} - $v{program_start_cycle} : 'n/c');
$put->('program_cycles_note', 'from the first committed instruction to the commit of the tohost store');
$put->('end_reason', defined $v{end_reason} ? $v{end_reason} : 'n/c');
$put->('first_commit_pc', defined $v{first_commit_pc_hex} ? "0x$v{first_commit_pc_hex}" : 'n/c');
$put->('trace_exceptions', $g->('trace_exceptions'));
$put->('trace_exceptions_note', 'commit packets with exception / interrupt (traps taken); CVA6 CoreMark expects 0: a CSR or instruction BlackParrot lacks shows up here');
print "$_\n" for @o;
