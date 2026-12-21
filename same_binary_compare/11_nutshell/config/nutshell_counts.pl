#!/usr/bin/perl
# ======================================================================================================================
# nutshell_counts.pl - the "SB key=value" lines of way 11 (samebinary.SameBinaryMonitor) -> the counts.txt keys of collect.pl
# ======================================================================================================================
# PURPOSE  Same keys as ways 3 / 4 / 6 / 8 where the meaning matches (common/collect.pl), new keys clearly named.
#          Derived values only when every input is a number ("n/c" otherwise); "-" = NutShell has no such counter.
#          NutShell's L1D is blocking (one miss at a time in stage s3, no MSHR): merged = 0.
# INPUTS   nutshell_counts.pl < counts_raw.txt   (key=value, the monitor's names)
# OUTPUTS  stdout: key=value lines (the counter part of counts.txt)
# EXAMPLE  perl config/nutshell_counts.pl < out/counts_raw.txt >> out/counts.txt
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

# ---- program (WBU commits, snapshot at the last committed store = the tohost store) ----
$put->('committed_instr',  $g->('committed_instr'));
$put->('committed_loads',  $g->('committed_loads'));
$put->('committed_stores', $g->('committed_stores'));
$put->('committed_amos',   $g->('committed_amos'));
$put->('committed_basis', 'WBU commits (valid && !exception = minstret rule), up to and including the last committed store (= tohost store; LR counted as load, SC as store, AMOs apart, RVC forms decoded)');
# ---- traffic into the cache (core request port of the dcache) ----
$put->('loads_seen', $g->('dc_loads_seen'));
$put->('loads_seen_basis', 'cacheable read requests accepted at the dcache request port (core LSU + page walks; to the end of the run)');
if ($all->('dc_loads_seen', 'dc_uncached_loads', 'committed_loads')) {
    my $w = $v{dc_loads_seen} + $v{dc_uncached_loads} - $v{committed_loads};
    $put->('wrongpath_loads', $w >= 0 ? $w : 'n/c');
    $put->('wrongpath_note', $w >= 0 ? '(cacheable + uncached reads seen) - committed loads; includes the reads after the tohost store'
                                     : "negative ($w): seen reads below committed loads, check the taps");
} else { $put->('wrongpath_loads', 'n/c'); }
$put->('uncached_loads', $g->('dc_uncached_loads'));
$put->('uncached_loads_basis', 'reads to AddressSpace.isMMIO addresses at the dcache request port (UART LSR polls of the default binary)');
$put->('uncached_stores', $g->('dc_uncached_stores'));
$put->('read_req', '-');
$put->('stores_seen', $g->('dc_stores_seen'));
$put->('stores_seen_basis', 'cacheable write requests accepted at the dcache request port');
# ---- misses and refills (stage s3 memory port of the dcache, to the L2) ----
$put->('lines_fetched', $g->('dc_fills'));
$put->('lines_fetched_basis', 'readBurst requests of the dcache to the L2 (8 beats x 64 bit = one 64-byte line each)');
$put->('load_misses',  $g->('dc_fills_load'));
$put->('store_misses', $g->('dc_fills_store'));
$put->('misses_basis', 'line fills split by the request held in s3 when the readBurst left (blocking: exactly one request there); write-allocate');
$put->('prefetch_fills', '0');
$put->('merged', '0'); $put->('merged_loads', '0'); $put->('merged_stores', '0');
$put->('merged_note', 'blocking D-cache: a miss holds stage s3 until the refill ends, no secondary misses');
$put->('vc_hits', '-');
$put->('loadpipe_hits', '-');
$put->('loadpipe_misses', '-');
# ---- exact hit / miss (basis: cacheable requests at the dcache request port) ----
$put->('load_requests', $g->('dc_loads_seen'));
$put->('load_hits', $all->('dc_loads_seen', 'dc_fills_load') ? $v{dc_loads_seen} - $v{dc_fills_load} : 'n/c');
$put->('store_requests', $g->('dc_stores_seen'));
$put->('store_hits', $all->('dc_stores_seen', 'dc_fills_store') ? $v{dc_stores_seen} - $v{dc_fills_store} : 'n/c');
$put->('exact_basis', 'cacheable requests accepted at the dcache request port (incl. wrong-path reads, if any); miss = line fill');
if ($all->('dc_loads_seen', 'dc_stores_seen', 'dc_fills') && $v{dc_loads_seen} + $v{dc_stores_seen} > 0) {
    my $t = $v{dc_loads_seen} + $v{dc_stores_seen};
    $put->('hit_pct_own', sprintf('%.3f', 100 * ($t - $v{dc_fills}) / $t));
} else { $put->('hit_pct_own', 'n/c'); }
$put->('hit_pct_basis', '(cacheable requests - line fills) / cacheable requests');
# ---- checks ----
if ($all->('dc_fills', 'dc_fills_done', 'dc_lookup_load_misses', 'dc_lookup_store_misses')) {
    my $m = $v{dc_lookup_load_misses} + $v{dc_lookup_store_misses};
    my $eq = ($m == $v{dc_fills} && $v{dc_fills} == $v{dc_fills_done}) ? 'equal' : 'differs';
    $put->('fill_check', "$eq (s2 misses $m, readBurst requests $v{dc_fills}, readLast responses $v{dc_fills_done})");
} else { $put->('fill_check', 'n/c'); }
if ($all->('dc_lookup_load_hits', 'dc_lookup_load_misses', 'dc_lookup_store_hits', 'dc_lookup_store_misses', 'dc_loads_seen', 'dc_stores_seen')) {
    my $l = $v{dc_lookup_load_hits} + $v{dc_lookup_load_misses};
    my $s = $v{dc_lookup_store_hits} + $v{dc_lookup_store_misses};
    $put->('lookup_check', (($l == $v{dc_loads_seen} && $s == $v{dc_stores_seen}) ? 'equal' : 'differs')
                           . " (s2 load lookups $l vs reads seen $v{dc_loads_seen}, store lookups $s vs writes seen $v{dc_stores_seen})");
} else { $put->('lookup_check', 'n/c'); }
$put->('writebacks', $g->('dc_writebacks'));
$put->('writebacks_basis', 'writeLast requests of the dcache to the L2 (dirty victims, 8 beats each)');
for my $k (qw(dc_lookup_load_hits dc_lookup_load_misses dc_lookup_store_hits dc_lookup_store_misses dc_lookup_mmio
              dc_lookup_probes dc_fills dc_fills_done dc_fills_at_last_store dc_writeback_beats dc_mem_other dc_in_other
              dc_probes dc_probe_hits uart_chars)) {
    $put->($k, $g->($k));
}
$put->('probes_note', 'dc_probes = coherence probes from the I-cache CoherenceManager (one per I-cache miss); probe hits answer the I-cache from the dcache');
# ---- time ----
$put->('cycles', $g->('last_store_cycle'));
$put->('cycles_note', 'core cycles from reset release to the commit of the last store (= tohost store); NutShell starts at 0x8000_0000 directly (no boot ROM)');
$put->('program_cycles', $all->('last_store_cycle', 'program_start_cycle') ? $v{last_store_cycle} - $v{program_start_cycle} : 'n/c');
$put->('retired_instr_total', $g->('retired_instr_total'));
$put->('end_cycle', $g->('end_cycle'));
$put->('end_reason', defined $v{end_reason} ? $v{end_reason} : 'n/c');
$put->('trace_exceptions', $g->('trace_exceptions'));
$put->('trace_exceptions_note', 'WBU commits with exception = 1 (traps taken); CVA6 CoreMark expects 0: a CSR or instruction NutShell lacks shows up here');
print "$_\n" for @o;
