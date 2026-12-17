#!/usr/bin/perl
# ======================================================================================================================
# sb_counts.pl - the "SB key=value" lines of a Chipyard way (7 BOOM / 8 Rocket) -> the counts.txt keys of collect.pl
# ======================================================================================================================
# PURPOSE  Reads the raw monitor lines (SameBinaryTraceMonitor, SameBinaryTLCounter, SameBinaryUartSink; see
#          common/chipyard/scala/SameBinaryMonitors.scala) and prints the counter part of counts.txt with the same keys
#          as ways 3 / 4 / 6 where the meaning matches (common/README.md), new keys clearly named otherwise.
#          Derived values are computed only when every input is a number ("n/c" otherwise); "-" = no such counter.
# INPUTS   sb_counts.pl --merged zero|nc < counts_raw.txt
#            --merged zero  blocking D-cache (Rocket DCache, nMSHRs = 0): no secondary misses exist, merged = 0
#            --merged nc    non-blocking D-cache (BOOM, Rocket NBDcache): MSHR merges are inside the tile, not visible
#                           at the TL port: merged = n/c (merged loads count as hits in load_hits)
# OUTPUTS  stdout: key=value lines
# EXAMPLE  perl sb_counts.pl --merged zero < out/counts_raw.txt >> out/counts.txt
# ======================================================================================================================
use strict;
use warnings;

my $merged_mode = 'nc';
while (@ARGV) { my $a = shift @ARGV; if ($a eq '--merged') { $merged_mode = shift @ARGV // ''; } else { die "unknown option $a\n"; } }
die "--merged must be zero or nc\n" unless $merged_mode =~ /^(zero|nc)$/;
my %v;
while (<STDIN>) { s/\r?\n$//; $v{$1} = $2 if /^(\w+)=(.*)$/; }
my $n   = sub { my $k = shift; (defined $v{$k} && $v{$k} =~ /^\d+$/) ? $v{$k} : undef };
my $g   = sub { my $x = $n->($_[0]); defined $x ? $x : 'n/c' };
my $all = sub { for (@_) { return 0 unless defined $n->($_); } 1 };
my @o;
my $put = sub { push @o, "$_[0]=$_[1]" };

# ---- program (trace port, snapshot at the last committed store = the tohost store) ----
$put->('committed_instr',  $g->('committed_instr'));
$put->('committed_loads',  $g->('committed_loads'));
$put->('committed_stores', $g->('committed_stores'));
$put->('committed_amos',   $g->('committed_amos'));
$put->('committed_basis', 'trace port (valid && !exception), PC in the program window, up to and including the last committed store (= tohost store; LR counted as load, SC as store, AMOs apart)');
# ---- traffic into the cache ----
$put->('loads_seen', 'n/c');
$put->('loads_seen_basis', 'not counted: the core-to-D-cache request port is inside the tile and not probed');
$put->('wrongpath_loads', 'n/c');
$put->('uncached_loads', $g->('mmio_get'));
$put->('uncached_loads_basis', 'TL Get of the D-cache MMIO client at the tile port (UART LSR polls of the default binary)');
$put->('uncached_stores', $g->('mmio_put'));
$put->('read_req', '-');
$put->('stores_seen', 'n/c');
$put->('stores_seen_basis', 'not counted (see loads_seen_basis)');
# ---- misses and refills (TL messages of the "Core N DCache" client at the tile master port) ----
$put->('lines_fetched', $g->('dc_grant_data'));
$put->('lines_fetched_basis', 'TL GrantData messages to the D-cache client (lines read from L2)');
$put->('load_misses',  $g->('dc_acquire_ntob'));
$put->('store_misses', $g->('dc_acquire_ntot'));
$put->('store_upgrades', $g->('dc_acquire_btot'));
$put->('misses_basis', 'TL Acquire by grow param: NtoB = load miss, NtoT = store miss, BtoT = upgrade of a line held read-only (store hit on a Branch line)');
$put->('prefetch_fills', '0');
$put->('tl_window_note', 'TL counts run to the end of the simulation, committed_* stop at the tohost store; after it fesvr reads '
                         . 'tohost through the L2, which probes the dirty tohost line out of the L1 (dc_probes / dc_probe_ack_data '
                         . 'come from the harness); Acquires should not grow after the store (dc_last_acquire_cycle)');
if ($merged_mode eq 'zero') {
    $put->('merged', '0'); $put->('merged_loads', '0'); $put->('merged_stores', '0');
    $put->('merged_note', 'blocking D-cache: a miss stalls the core (nack + replay), no secondary misses');
} else {
    $put->('merged', 'n/c'); $put->('merged_loads', 'n/c'); $put->('merged_stores', 'n/c');
    $put->('merged_note', 'MSHR merges happen inside the tile and are not visible at the TL port');
}
$put->('vc_hits', '-');
$put->('loadpipe_hits', '-');
$put->('loadpipe_misses', '-');
# ---- exact hit / miss (basis: committed accesses) ----
my $mg_num = $merged_mode eq 'zero' ? 0 : undef;
$put->('load_requests', $g->('committed_loads'));
$put->('load_hits', $all->('committed_loads', 'dc_acquire_ntob') ? $v{committed_loads} - $v{dc_acquire_ntob} - ($mg_num // 0) : 'n/c');
$put->('store_requests', $g->('committed_stores'));
$put->('store_hits', $all->('committed_stores', 'dc_acquire_ntot', 'dc_acquire_btot')
                     ? $v{committed_stores} - $v{dc_acquire_ntot} - $v{dc_acquire_btot} : 'n/c');
$put->('exact_basis', 'committed loads / stores (trace port); miss = TL Acquire of the D-cache (store: NtoT + BtoT); wrong-path misses, if any, are included in the misses'
                      . ($merged_mode eq 'nc' ? '; MSHR merges count as hits' : ''));
if ($all->('committed_loads', 'committed_stores', 'dc_acquire_ntob', 'dc_acquire_ntot', 'dc_acquire_btot')
    && $v{committed_loads} + $v{committed_stores} > 0) {
    my $t = $v{committed_loads} + $v{committed_stores};
    $put->('hit_pct_own', sprintf('%.3f', 100 * ($t - $v{dc_acquire_ntob} - $v{dc_acquire_ntot} - $v{dc_acquire_btot}) / $t));
} else { $put->('hit_pct_own', 'n/c'); }
$put->('hit_pct_basis', '(committed loads + stores - D-cache Acquires) / (committed loads + stores)');
# ---- checks and raw TL counts ----
if ($all->('dc_acquire_ntob', 'dc_acquire_ntot', 'dc_grant_data')) {
    my $s = $v{dc_acquire_ntob} + $v{dc_acquire_ntot};
    $put->('fill_check', ($s == $v{dc_grant_data} ? 'equal' : 'differs') . " (NtoB + NtoT acquires $s, GrantData $v{dc_grant_data}, BtoT " . $g->('dc_acquire_btot') . ')');
} else { $put->('fill_check', 'n/c'); }
$put->('writebacks', $g->('dc_release_data'));
$put->('writebacks_basis', 'TL ReleaseData of the D-cache (dirty victims written back to L2)');
for my $k (qw(dc_acquire_ntob dc_acquire_ntot dc_acquire_btot dc_acquire_other dc_acquire_perm dc_grant_data dc_grant_nodata
              dc_grant_acks dc_release_data dc_release_clean dc_release_ack dc_probes dc_probe_ack dc_probe_ack_data
              mmio_get mmio_put mmio_other icache_get other_a uart_chars)) {
    $put->($k, $g->($k));
}
# ---- time ----
$put->('cycles', $g->('end_cycle'));
$put->('cycles_note', 'core clock cycles from reset release to the last committed store (incl. boot ROM wait for the TSI wake-up)');
$put->('program_cycles', $all->('end_cycle', 'program_start_cycle') ? $v{end_cycle} - $v{program_start_cycle} : 'n/c');
$put->('retired_instr_total', $g->('retired_instr_total'));
$put->('retired_outside_window', $g->('retired_outside_window'));
$put->('trace_exceptions', $g->('trace_exceptions'));
print "$_\n" for @o;
