# cache_v8_nc_free

The L1 data cache **without non-cacheable (NC) support**, comments removed, and the simulations that compare it with
the cache it was made from. Workflow: `.github/workflows/nc_free_sim.yml`. Results: branch `results-nc-free`
(`summary_all.txt` first).

The change only removes the NC path (the NC queue, its branches, ports and side pins). For cacheable traffic the cache
must behave exactly as before, cycle for cycle, at every pin that is left. These runs check that.

Clean evict (2026-12-21): the cache has a parameter `REPORT_CLEAN_EVICT` (default 1: a clean line the cache gives up is
reported to L2 with an evict packet, RW 1, PD 0). The reference never sends evicts, so every run here builds the new
cache with `REPORT_CLEAN_EVICT` = 0 (set on the instance in `tb/nc_free_ports_harness.v` and `tb/nc_free_soc.v`, only
when `NCF_REF` is not defined); at 0 the new cache is bit for bit the old behaviour.

## Folder layout
| Path | What it is |
|---|---|
| `rtl/` | the cache, top `l1d_top` (`rtl/top/l1d_top.v`); `rtl/files.f` compile list (include dir `rtl/include`) |
| `wrapper/` | `l1d_top_single_port.v` (one load / store port) and its list `files.f` |
| `L2_port_arbiter/` | `l2_port_arbiter.v`, `l1d_top_single_l2.v` (the cache on one L2 port) and `files.f` |
| `ref_overlay/` | files that turn `../cache_v7_freeze` into the exact reference: `l1d_mshr_entry.v` (swapped into the reference compile list, nothing is overwritten) and the reference `L2_port_arbiter/` (for its lint) |
| `tb/` | test benches and test-only models (plain Verilog: Icarus and Verilator) |
| `scripts/` | compile lists (`ncf_lists.sh`), the lint, equivalence and CoreMark run scripts, the dump compare |

## Pins removed from `l1d_top`
`cpu_request_cacheable_0..3`, `l1_dcache_req_nc_b0..b3`, `l1_dcache_req_mask_b0..b3` (64 bits each), parameters
`MSHR_NC_ENTRIES` and `HAS_NC`. Every other pin, parameter and width is unchanged. An NC access (UART, device registers)
must not reach this cache: it belongs to an MMIO path beside it.

## The checks
| Job | What | PASS when |
|---|---|---|
| `lint` | Verilator `--lint-only -Wall` of `l1d_top`, `l1d_top_single_port`, `l1d_top_single_l2`, new and reference, same flags | no `%Error` in the new cache; warning counts per type and the delta new - reference are in `lint/lint_summary.txt` |
| `equiv` | `tb/tb_nc_free_equiv.v`: the same seeded random cacheable traffic into the reference (`-DNCF_REF`) and the new cache, two builds; every `l1d_top` output is dumped each cycle (only changes, with the cycle number) | the two dumps are identical (first different cycle printed otherwise), the two logs are equal, and the self-check passes (it does not decide in the ECC-flip runs). A run stopped by the time limit is INCOMPLETE: compared up to the last cycle both runs reached |
| `trace` | CoreMark built for a bare-metal RV64IM core and run on Spike; load / store trace | trace made |
| `coremark` | `tb/tb_coremark_trace_nc_free.v`: the trace replayed into `tb/nc_free_soc.v` around the reference and the new cache, prefetcher off and on | every answer right (idx, kind, load data equal to Spike), no hang, and the reference and new hit / miss reports and summaries identical |

### Equivalence traffic
Loads of every size and LR on ports 0 / 1; stores, SC and all AMO operations on port 2; whole-line vector loads and
stores on port 3 (`EQ_VPU` runs); random answer back-pressure; a small address pool that forces evictions, victim-cache
hits, write-backs and full miss queues; random read / invalidate snoops on all four L2 ports; lines installed shared;
flush / clean while the CPU is silent; single-bit SRAM flips that the ECC corrects (`ECC_PM` runs); prefetcher off and on;
training from the port front (`L1D_PF_TRAIN_FRONT=1` run); default and tiny cache. The stimulus may react to the cache outputs (stop, answers): equal caches keep both runs equal.

### NC accesses in the CoreMark replay
The CoreMark port prints through a UART at 0x1000_1000 (non-cacheable). In `nc_free_soc` these accesses go to
`nc_free_mmio_model` instead of the cache: it answers them in program order, after every older cacheable request, from
a small device memory. The reference run uses the same top (its cache gets `cacheable = 1` for every request it sees),
so both runs see the same traffic.

## Run locally
```
. cache_v8_nc_free/scripts/ncf_lists.sh               # from the repository root
bash cache_v8_nc_free/scripts/run_lint.sh out/lint
bash cache_v8_nc_free/scripts/run_equiv.sh s1_pf1 out/eq -DSEED=1 -DPF=1 -DRUN_CYCLES=20000
bash cache_v8_nc_free/scripts/run_coremark.sh new 0 icarus out/cm_new <dir with trace.txt and rom_image.hex>
```
