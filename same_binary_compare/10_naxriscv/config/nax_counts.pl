#!/usr/bin/perl
# ======================================================================================================================
# nax_counts.pl - way 10: the "SB key=value" lines of the patched NaxRiscv testbench -> the counts.txt keys of collect.pl
# ======================================================================================================================
# PURPOSE  Reads counts_raw.txt (printed by SbcProbe::report(), config/overlay.pl) and prints the counter part of
#          counts.txt with the same keys as ways 3 / 4 / 6 / 8 where the meaning matches (common/collect.pl), new keys
#          clearly named otherwise. Derived values only when every input is a number ("n/c" otherwise); "-" = no such
#          counter in this design. D-cache counts are the FINAL ones (after the drain: the tohost store and its miss
#          included); committed counts stop at the tohost commit; dc_*_at_end are the D-cache counts at that commit.
# INPUTS   nax_counts.pl < counts_raw.txt
# OUTPUTS  stdout: key=value lines
# EXAMPLE  perl config/nax_counts.pl < out/counts_raw.txt >> out/counts.txt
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

# ---- program (commit stage, lock-step with Spike; up to and including the tohost store) ----
$put->('committed_instr',  $g->('committed_instr'));
$put->('committed_loads',  $g->('committed_loads'));
$put->('committed_stores', $g->('committed_stores'));
$put->('committed_amos',   $g->('committed_amos'));
$put->('committed_basis', 'committed ROB entries (commit_mask), PC in the program window, decoded from the whitebox instruction, up to and including the commit that wrote tohost (LR = load, SC = store, AMOs apart)');
# ---- traffic into the cache ----
$put->('loads_seen', $g->('dc_load_cmd'));
$put->('loads_seen_basis', 'D-cache load-port commands (io.load.cmd fire): LSU loads incl. redo re-sends and wrong-path loads, plus MMU walks (none in M-mode)');
$put->('wrongpath_loads', 'n/c');
$put->('wrongpath_note', 'not separable: loads_seen - committed_loads = ' .
       ($all->('dc_load_cmd', 'committed_loads') ? $v{dc_load_cmd} - $v{committed_loads} : 'n/c') . ' (redo re-sends + wrong path)');
$put->('uncached_loads', $g->('dc_io_read'));
$put->('uncached_loads_basis', 'LsuPlugin_peripheralBus reads (the 16550 LSR polls of the default binary)');
$put->('uncached_stores', $g->('dc_io_write'));
$put->('read_req', '-');
my $st = $all->('dc_store_cmd', 'dc_store_cmd_io', 'dc_store_cmd_prefetch', 'dc_store_cmd_flush')
       ? $v{dc_store_cmd} - $v{dc_store_cmd_io} - $v{dc_store_cmd_prefetch} - $v{dc_store_cmd_flush} : 'n/c';
$put->('stores_seen', $st);
$put->('stores_seen_basis', 'D-cache store-port commands from the store queue after commit (io.store.cmd fire, without IO / prefetch / flush), incl. redo re-sends after a miss');
# ---- misses and refills ----
$put->('lines_fetched', $g->('dc_mem_read_cmd'));
$put->('lines_fetched_basis', 'line read commands on the D-cache memory bus (DataCachePlugin_mem_read_cmd fire, one per 64-byte line)');
$put->('load_misses',  $g->('dc_refill_load'));
$put->('store_misses', $g->('dc_refill_store'));
$put->('misses_basis', 'refill slots taken (refill.push), split by the pushing pipeline: load (unique = 0) / store (unique = 1); wrong-path load misses included');
if (defined $n->('dc_store_cmd_prefetch') && $v{dc_store_cmd_prefetch} == 0) { $put->('prefetch_fills', '0'); }
else { $put->('prefetch_fills', 'n/c (' . $g->('dc_store_cmd_prefetch') . ' prefetch commands; their refills count as store misses)'); }
$put->('merged', 'n/c'); $put->('merged_loads', 'n/c'); $put->('merged_stores', 'n/c');
$put->('merged_note', 'an access to a line already in refill waits for that refill slot (REDO + refillSlot) and fetches nothing; not counted apart (inside dc_load_redo / dc_store_redo)');
$put->('vc_hits', '-');
$put->('loadpipe_hits', $all->('dc_load_rsp', 'dc_load_redo') ? $v{dc_load_rsp} - $v{dc_load_redo} : 'n/c');
$put->('loadpipe_misses', $g->('dc_load_redo'));
$put->('loadpipe_basis', 'load-port responses without / with redo (redo = miss, line in refill, bank busy, hazard)');
# ---- exact hit / miss (basis: committed accesses) ----
$put->('load_requests', $g->('committed_loads'));
$put->('load_hits', $all->('committed_loads', 'dc_refill_load') ? $v{committed_loads} - $v{dc_refill_load} : 'n/c');
$put->('store_requests', $g->('committed_stores'));
$put->('store_hits', $all->('committed_stores', 'dc_refill_store') ? $v{committed_stores} - $v{dc_refill_store} : 'n/c');
$put->('exact_basis', 'committed loads / stores; miss = a refill slot taken by that pipeline (wrong-path load misses included); accesses waiting on a refill count as hits');
if ($all->('committed_loads', 'committed_stores', 'dc_refill_push') && $v{committed_loads} + $v{committed_stores} > 0) {
    my $t = $v{committed_loads} + $v{committed_stores};
    $put->('hit_pct_own', sprintf('%.3f', 100 * ($t - $v{dc_refill_push}) / $t));
} else { $put->('hit_pct_own', 'n/c'); }
$put->('hit_pct_basis', '(committed loads + stores - refill slots taken) / (committed loads + stores)');
# ---- checks ----
if ($all->('dc_refill_push', 'dc_mem_read_cmd', 'dc_mem_read_beats', 'line_bytes', 'mem_data_bytes') && $v{mem_data_bytes} > 0) {
    my $bpl = $v{line_bytes} / $v{mem_data_bytes};
    my $lines = $v{dc_mem_read_beats} / $bpl;
    my $eq = ($v{dc_refill_push} == $v{dc_mem_read_cmd} && $lines == $v{dc_mem_read_cmd}) ? 'equal' : 'differs';
    $put->('fill_check', "$eq (refill pushes $v{dc_refill_push}, read commands $v{dc_mem_read_cmd}, read beats $v{dc_mem_read_beats} / $bpl = $lines lines)");
} else { $put->('fill_check', 'n/c'); }
$put->('writebacks', $g->('dc_writeback_push'));
$put->('writebacks_basis', 'writeback slots taken (dirty victims; flushes would count too)');
if ($all->('dc_mem_write_beats', 'line_bytes', 'mem_data_bytes') && $v{mem_data_bytes} > 0) {
    $put->('writeback_lines_on_bus', $v{dc_mem_write_beats} / ($v{line_bytes} / $v{mem_data_bytes}));
} else { $put->('writeback_lines_on_bus', 'n/c'); }
for my $k (qw(dc_refill_push dc_refill_load dc_refill_store dc_writeback_push dc_mem_read_cmd dc_mem_read_beats dc_mem_write_beats
              dc_load_cmd dc_load_rsp dc_load_redo dc_store_cmd dc_store_cmd_io dc_store_cmd_prefetch dc_store_cmd_flush dc_store_redo
              dc_io_read dc_io_write dc_uart_chars dc_refill_push_at_end dc_mem_read_cmd_at_end dc_refill_load_at_end
              dc_refill_store_at_end committed_lr committed_sc committed_fp_loads committed_fp_stores)) {
    $put->($k, $g->($k));
}
$put->('tohost_value', $g->('tohost_value'));
$put->('dut_tohost_value', $g->('dut_tohost_value'));
$put->('end_source', $v{end_source} // 'n/c');
# ---- time ----
$put->('cycles', $g->('end_cycle'));
$put->('cycles_note', 'core cycles from reset release to the tohost commit (NaxRiscv boots at 0x8000_0000, no boot ROM; memory = C++ model, 1-cycle latency + seeded random stalls)');
$put->('program_cycles', $all->('end_cycle', 'program_start_cycle') ? $v{end_cycle} - $v{program_start_cycle} : 'n/c');
$put->('retired_instr_total', $g->('retired_instr_total'));
$put->('retired_outside_window', $g->('retired_outside_window'));
$put->('cycles_total', $g->('cycles_total'));
print "$_\n" for @o;
