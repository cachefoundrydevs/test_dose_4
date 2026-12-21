# Same binary, eight L1 D-caches: comparison (2026-12-17)

**One program, CVA6's CoreMark rv64im (1 iteration, loadable image sha256 `12b31438...5335`), ran on eight L1 D-caches.
Every column committed exactly the same 110 361 loads and 30 177 stores, so the numbers below describe the same work.
Lines fetched from the next level, the fairest number across designs, range from 54 (ours with the prefetcher off,
HPDcache, XiangShan) to 98 (CVA6).**

## Where the numbers come from (test_dose_4 GitHub runs)

| Column | Run | Workflow | Result branch |
|---|---|---|---|
| 1 Ours cache_v8, prefetch off | 50005740207 | `ci/same_binary_compare.yml` (way 1) | `results-same-binary` |
| 2 Ours cache_v8, prefetch on | 50005740207 | way 2 | `results-same-binary` |
| 3 CVA6 (HPDcache inside the core) | 50005740207 | way 3 | `results-same-binary` |
| 4 XiangShan | 50005740207 | way 4 | `results-same-binary` |
| 5 HPDcache standalone | 50005740207 | way 5 | `results-same-binary` |
| 6 XuanTie C910 | 50013250471 | `6_xuantie_c910/ci/c910_same_binary.yml` | `results-c910` |
| 7 BOOM (Medium) | 50021731832 | `7_boom/ci/boom_same_binary.yml` | `results-boom` |
| 8 Rocket | 50021383246 | `8_rocket/ci/rocket_same_binary.yml` | `results-rocket` |

All eight: verdict PASS. Columns 1-5 ran in one workflow, and its collector confirmed the same loadable image on every way
(`comparison.md` of `results-same-binary`, golden check 33 / 34). Columns 6-8 ran alone; each recorded the same image
sha256 and the same committed loads / stores. Jobs way6 / way7 / way8 are wired into the combined workflow since 2026-12-18 (not yet run there; the publish script does not yet copy the files of ways 5-8, see `PENDING_WORK.md`).

## The comparison

| Item | Ours v8 PF off | Ours v8 PF on | CVA6 (HPDcache in core) | XiangShan | HPDcache standalone | XuanTie C910 | BOOM (Medium) | Rocket |
|---|---|---|---|---|---|---|---|---|
| L1D size / ways / line | 64 KB / 4 / 64 B | 64 KB / 4 / 64 B | 64 KB / 4 / 64 B | 64 KB / 4 / 64 B (set-PLRU) | 64 KB / 4 / 64 B (PLRU) | 64 KB / **2** / 64 B (fixed in its RTL) | 64 KB / 4 / 64 B | 64 KB / 4 / 64 B, blocking |
| What drives the cache | Spike trace replay | Spike trace replay | full core | full core | Spike trace replay | full core | full core | full core |
| Prefetcher | off | on | off | present (0 fills here) | off | off (reset value) | none in L1 | none in L1 |
| Simulator | Icarus | Icarus | Verilator 5.050 | XiangShan emu (Verilator) | Verilator 5.020 | Verilator 5.020 | Verilator 5.022 (Chipyard) | Verilator 5.022 (Chipyard) |
| Committed loads / stores | 110 361 / 30 177 | same | same | same | same | same | same | same |
| Committed instructions | 723 819 (to tohost) | 723 819 | 723 827 (whole program) | 1 133 431 (+ final loop) | 723 819 | 723 819 (to tohost; 723 827 total) | 723 819 (to tohost) | 723 819 (to tohost) |
| **Lines fetched** | **54** | **59** (37 demand + 22 prefetch) | **98** | **54** | **54** | **70** | **59** | **61** |
| of which load misses | 9 | 9 | 54 | 11 | 9 | 401 (a) | 13 | 15 |
| of which store misses | 45 | 28 | 44 | 43 | 45 | 49 (a) | 46 | 46 |
| Merged (secondary) misses | 49 | 36 | 1 (b) | 42 | 74 (b) | 36 | n/c | 0 (blocking cache) |
| Write-backs | - | - | - | - | 0 | - | 4 | 3 |
| Lines fetched per 1000 committed accesses | 0.384 | 0.420 | 0.697 | 0.384 | 0.384 | 0.498 | 0.420 | 0.434 |
| Hit %, each design's own definition | 99.927 % | 99.948 % | 99.930 % | 98.466 % | 99.909 % | 99.458 % | 99.958 % | 99.957 % |
| Cycles | 206 854 (c) | 206 683 (c) | 556 613 | cycle limit (no exit) | 161 171 (c) | 484 586 | 511 032 | 911 042 |

(a) C910 counts line REQUESTS of its read buffer, repeats included (450 requests against 70 fills, `fill_check`); only
    its "lines fetched" (70) compares with the other columns.
(b) CVA6 and HPDcache report requests on hold in the replay table (any reason), not only merges.
(c) Trace replay of the cache alone (no core): ours through 4 dummy L2 banks (latency 7) and AXI, HPDcache straight to
    an AXI memory with read latency 1. Not comparable with the full-core cycle counts.

### Exact hit / merged / miss per cache (from `comparison.md`, columns 1-5)

| Cache | Kind | Requests counted | Hit | Merged | Miss (line fetched) | Hit % |
|---|---|---|---|---|---|---|
| Ours v8, PF off | loads / stores / all | 110 356 / 30 176 / 140 532 | 110 335 / 30 094 / 140 429 | 12 / 37 / 49 | 9 / 45 / 54 | 99.981 / 99.728 / 99.927 % |
| Ours v8, PF on | loads / stores / all | 110 356 / 30 176 / 140 532 | 110 336 / 30 123 / 140 459 | 11 / 25 / 36 | 9 / 28 / 37 (+22 prefetch) | 99.982 / 99.824 / 99.948 % |
| CVA6 HPDcache | loads / stores / all | 111 444 / 30 177 / 141 621 | 111 390 / 30 133 / 141 522 | (not split) / 1 | 54 / 44 / 98 | 99.952 / 99.854 / 99.930 % |
| XiangShan | loads / stores / all | 110 361 / 13 749 / 124 110 | 110 320 / 13 694 / 124 014 | 30 / 12 / 42 | 11 / 43 / 54 | 99.963 / 99.600 / 99.923 % |
| HPDcache standalone | loads / stores / all | 110 361 / 30 177 / 140 538 | 110 352 / 30 132 / 140 410 | (not split) / 74 | 9 / 45 / 54 | 99.992 / 99.851 / 99.909 % |

XiangShan's stores are counted as store-buffer line writes (13 749), not single stores; CVA6's loads include 1 083
wrong-path loads (+ 374 uncached UART status loads).

## Reading it
- **Same program everywhere**: committed loads / stores are identical in all eight columns. The instruction counts differ
  only in where counting stops (at the `tohost` store, or at the end, or XiangShan's final loop up to its cycle limit).
- **Lines fetched** is the comparable number. The program touches 54 distinct 64-byte lines (3.4 KB), which fit every
  cache, so **54 is the minimum (cold misses only)**: ours (PF off), HPDcache and XiangShan reach it.
- **Prefetch on (ours)**: the same footprint with only 37 demand misses; 22 lines arrive early (5 more lines fetched in
  total than PF off: prefetches that were not needed).
- **BOOM 59, Rocket 61**: a few lines above the cold minimum. **C910 70**: 2-way L1D. **CVA6 98**: its core sends
  wrong-path and speculative loads that start line fetches.
- **Hit %** uses each design's own definition (bases differ: monitor-classified requests, load-pipe events, vendor
  events); compare it within a column, not across columns.
- **Cycles** compare only between full cores, and even there the memory systems differ (CVA6 harness memory, C910 AXI
  SRAM + 1 MB L2, Chipyard SimDRAM + L2 for BOOM / Rocket).

## Golden check
33 of 34 items match `common/golden.txt`. The one difference: way 1's committed instructions 723 819 against 723 827;
the 8 are the program's last instructions after the `tohost` store (way 1's trace stops at the store). Ways 6, 7 and 8
count the same 723 819 "up to the tohost store". `golden.txt` should record both counts (to tohost / total).

## Average D-cache latency: not measured yet (how it can be added)

**No column records an average load latency today**, so it cannot be computed from these runs. It can be added:

| Column | How (planned, not done) | Effort |
|---|---|---|
| 1, 2 Ours | the wrapper's perf counters already sum load latency (`l2_doc_perf_counters`: latency sum / max, fast / slow loads); print them at the end of the replay (PERF_PRINT_PERIOD is 0 in the replay bench) | small |
| 5 HPDcache standalone | the trace bench knows send and answer cycle per request: sum per load | small |
| 3 CVA6 | a probe on the HPDcache core request / response ports in the harness (Verilator hierarchical) | medium |
| 4 XiangShan | its XSPerf load-pipe events or a probe on the load unit's D-cache request / response | medium |
| 6 C910 | the testbench already probes the core: add load request -> data valid timing | medium |
| 7, 8 BOOM / Rocket | a monitor on the core-to-D-cache (HellaCache) request / response, next to the existing TileLink monitor | medium |

Definition to use everywhere: cycles from the load request accepted at the D-cache port to its data returned, averaged
over committed loads, reported three ways: all loads, hits only, misses only. **Hit latency compares across designs
directly; miss latency depends on each harness's memory model and latency** (L2 / DRAM models differ), so it must be
read with the memory setup next to it, or measured with the same memory latency where the harness allows.
