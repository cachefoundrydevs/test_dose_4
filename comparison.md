# Same binary, four ways: D-cache comparison

Results folder: `/tmp/res`  
Ways: 1_cache_v8_pf_off, 2_cache_v8_pf_on, 3_cva6, 4_xiangshan, 5_hpdcache, 6_xuantie_c910, 7_boom, 8_rocket

## 1. Binary check

| Way | ELF sha256 | Loadable image sha256 | Verdict |
|---|---|---|---|
| 1_cache_v8_pf_off | 1af1983b5cb4cbc7be17f2375c5bd68d0b79f676be94b7721de403ec0c49d68f | 12b31438a4626e89ae580218fb50e1fdb7ecc749bd6e14c7114901158f1c5335 | PASS 1_cache_v8_pf_off (icarus, pf=0): summary: 140539 accesses sent, 140539 answers, 110361 loads checked against the ISA simulator, 207072 cycles |
| 2_cache_v8_pf_on | 1af1983b5cb4cbc7be17f2375c5bd68d0b79f676be94b7721de403ec0c49d68f | 12b31438a4626e89ae580218fb50e1fdb7ecc749bd6e14c7114901158f1c5335 | PASS 2_cache_v8_pf_on (icarus, pf=1): summary: 140539 accesses sent, 140539 answers, 110361 loads checked against the ISA simulator, 206901 cycles |
| 3_cva6 | 1af1983b5cb4cbc7be17f2375c5bd68d0b79f676be94b7721de403ec0c49d68f | 12b31438a4626e89ae580218fb50e1fdb7ecc749bd6e14c7114901158f1c5335 | PASS 3_cva6 (64 KB / 4 / 64 B): *** SUCCESS *** (tohost = 0) after 556613 cycles |
| 4_xiangshan | 1af1983b5cb4cbc7be17f2375c5bd68d0b79f676be94b7721de403ec0c49d68f | 12b31438a4626e89ae580218fb50e1fdb7ecc749bd6e14c7114901158f1c5335 | PASS 4_xiangshan: committed loads / stores = Spike (110361 / 30177); ended at the cycle limit (emu exit 0) |
| 5_hpdcache | 1af1983b5cb4cbc7be17f2375c5bd68d0b79f676be94b7721de403ec0c49d68f | 12b31438a4626e89ae580218fb50e1fdb7ecc749bd6e14c7114901158f1c5335 | PASS 5_hpdcache (pf=0): summary: ACCESS file access.txt: 140538 accesses sent (110361 loads, 30177 stores; non-cacheable 0 loads, 0 stores), 0 widened (misaligned) |
| 6_xuantie_c910 | 1af1983b5cb4cbc7be17f2375c5bd68d0b79f676be94b7721de403ec0c49d68f | 12b31438a4626e89ae580218fb50e1fdb7ecc749bd6e14c7114901158f1c5335 | PASS 6_xuantie_c910 (64 KB / 2 / 64 B): tohost = 1 (exit code 0) after 484586 cycles |
| 7_boom | 1af1983b5cb4cbc7be17f2375c5bd68d0b79f676be94b7721de403ec0c49d68f | 12b31438a4626e89ae580218fb50e1fdb7ecc749bd6e14c7114901158f1c5335 | PASS 7_boom (64 KB / 4 / 64 B): tohost = 1 (exit code 0); 723819 instructions up to the tohost store at cycle 511032 |
| 8_rocket | 1af1983b5cb4cbc7be17f2375c5bd68d0b79f676be94b7721de403ec0c49d68f | 12b31438a4626e89ae580218fb50e1fdb7ecc749bd6e14c7114901158f1c5335 | PASS 8_rocket (64 KB / 4 / 64 B): tohost = 1 (exit code 0); 723819 instructions up to the tohost store at cycle 911042 |

**Same loadable image on every way: yes.**

## 2. Complete comparison, one table

"–" = no such counter in that design; "n/c" = not collected; last column: ✔ = comparable across designs.

| # | Item | Ours v8, prefetch off | Ours v8, prefetch on | CVA6 HPDcache, our shape | XiangShan L1D | HPDcache standalone (trace) | XuanTie C910 L1D | SonicBOOM L1D (Medium) | Rocket DCache (blocking) | Comparable? |
|---|---|---|---|---|---|---|---|---|---|---|
| **A** | **SETUP** |  |  |  |  |  |  |  |  |  |
| 1 | Cache size / ways / line | 64 KB / 4 / 64 B | 64 KB / 4 / 64 B | 64 KB / 4 / 64 B | 64 KB / 4 / 64 B (set-PLRU) | 64 KB / 4 / 64 B | 64 KB / 2 / 64 B | 64 KB / 4 / 64 B | 64 KB / 4 / 64 B | – |
| 2 | Prefetcher | off | on | off (HPDcache prefetcher not used by CVA6) | Stream / Stride / Berti present (fills split in prefetch_fills) | off | off (mhint reset value) | off (BOOM v3 default: no prefetcher) | off (no L1 prefetcher in Chipyard's Rocket config) | – |
| 3 | What drives the cache | Spike trace replay (committed accesses only, up to 8 in flight) | Spike trace replay (committed accesses only, up to 8 in flight) | full CVA6 core | full XiangShan core (MinimalConfig + 64 KB L1D) | trace replay, one requester port (committed accesses only, up to 8 in flight) | full C910 core (OoO, 3-wide retire) | full BOOM v3 core (OoO, Medium: 2-wide decode, 2 MSHRs) | full Rocket core (in-order, 5 stages, Chipyard WithNHugeCores, no VM) | – |
| 4 | Simulator | icarus | icarus | Verilator (Verilator 5.050 2026-07-01 rev v5.050) | XiangShan emu (Verilator) | Verilator 5.020 2024-01-01 rev (Debian 5.020-1) | Verilator 5.020 2024-01-01 rev (Debian 5.020-1) | Verilator (Verilator 5.022 2024-02-24 rev UNKNOWN.REV), Chipyard TestHarness + SimDRAM (dramsim2) + fesvr TSI | Verilator (Verilator 5.022 2024-02-24 rev UNKNOWN.REV), Chipyard TestHarness + SimDRAM (dramsim2) + fesvr TSI | – |
| 5 | Pass check | PASS 1_cache_v8_pf_off (icarus, pf=0): summary: 140539 accesses sent, 140539 answers, 110361 loads checked against the ISA simulator, 207072 cycles | PASS 2_cache_v8_pf_on (icarus, pf=1): summary: 140539 accesses sent, 140539 answers, 110361 loads checked against the ISA simulator, 206901 cycles | PASS 3_cva6 (64 KB / 4 / 64 B): *** SUCCESS *** (tohost = 0) after 556613 cycles | PASS 4_xiangshan: committed loads / stores = Spike (110361 / 30177); ended at the cycle limit (emu exit 0) | PASS 5_hpdcache (pf=0): summary: ACCESS file access.txt: 140538 accesses sent (110361 loads, 30177 stores; non-cacheable 0 loads, 0 stores), 0 widened (misaligned) | PASS 6_xuantie_c910 (64 KB / 2 / 64 B): tohost = 1 (exit code 0) after 484586 cycles | PASS 7_boom (64 KB / 4 / 64 B): tohost = 1 (exit code 0); 723819 instructions up to the tohost store at cycle 511032 | PASS 8_rocket (64 KB / 4 / 64 B): tohost = 1 (exit code 0); 723819 instructions up to the tohost store at cycle 911042 | – |
| 6 | Design / results folder | cache_v8 (trace replay) / `1_cache_v8_pf_off/` | cache_v8 (trace replay) / `2_cache_v8_pf_on/` | CVA6 2b5dbdfc09603647e343838f62ab70252d72af1b (profile_perf64_axi_ours) / `3_cva6/` | XiangShan ab70188 MinimalL1D64Config / `4_xiangshan/` | cv-hpdcache 963b0870 standalone (trace replay) / `5_hpdcache/` | openc910 b91c909 (smart_run SoC, core 0) / `6_xuantie_c910/` | Chipyard 1.15.0 (157dd69), SameBinaryMediumBoomConfig, generators/boom ba03175 / `7_boom/` | Chipyard 1.15.0 (157dd69), SameBinaryRocketConfig, generators/rocket-chip ece7b9a / `8_rocket/` | – |
| **B** | **PROGRAM (same binary)** |  |  |  |  |  |  |  |  |  |
| 7 | Committed instructions | 723 819 | 723 819 | 723 827 | 1 133 431 | 723 819 | 723 819 | 723 819 | 723 819 | ✔ (XiangShan: + final loop to the cycle limit) |
| 8 | Committed loads | 110 361 | 110 361 | 110 361 | 110 361 | 110 361 | 110 361 | 110 361 | 110 361 | ✔ |
| 9 | Committed stores | 30 177 | 30 177 | 30 177 | 30 177 | 30 177 | 30 177 | 30 177 | 30 177 | ✔ |
| **C** | **TRAFFIC INTO THE D-CACHE** |  |  |  |  |  |  |  |  |  |
| 10 | Load requests seen | 110 356 (committed loads replayed (monitor-classified)) | 110 356 (committed loads replayed (monitor-classified)) | 111 444 (cacheable loads sent and not killed (ld_cacheable)) | 116 511 (load-pipe requests (incl. replays and speculation)) | 110 361 (cacheable loads of the ACCESS file (replay: no wrong path)) | 118 312 (HPM L1D read access (cacheable loads, first pass in DA, incl. wrong path)) | n/c (not counted: the core-to-D-cache request port is inside the tile and not probed) | n/c (not counted: the core-to-D-cache request port is inside the tile and not probed) | ✘ |
| 11 | Wrong-path loads (seen - committed) | 0 | 0 | 1 083 cacheable + 374 uncached | n/c | 0 | 7 951 | n/c cacheable + 2 uncached | n/c cacheable + 2 uncached | ✘ |
| 12 | Store requests | 30 176 (committed stores replayed (monitor-classified, + END marker)) | 30 176 (committed stores replayed (monitor-classified, + END marker)) | 30 177 (store requests (write_req)) | 13 749 (store-buffer line writes to the D-cache) | 30 177 (cacheable stores of the ACCESS file) | 33 213 (HPM L1D write access (cacheable stores, first pass in DA)) | n/c (not counted (see loads_seen_basis)) | n/c (not counted (see loads_seen_basis)) | ✘ |
| 13 | `read_req` (CVA6: loads + write-miss line reads) | - | - | 111 488 | - | 110 406 | - | - | - | ✘ |
| **D** | **MISSES AND REFILLS** |  |  |  |  |  |  |  |  |  |
| 14 | **Lines fetched from L2 (primary misses + prefetch fills)** | **54** | **59** | **98** | **54** | **54** | **70** | **59** | **61** | ✔ |
| 15 | of which load misses | 9 | 9 | 54 | 11 | 9 | 401 | 13 | 15 | ✔ |
| 16 | of which store misses | 45 | 28 | 44 | 43 | 45 | 49 | 46 | 46 | ✔ |
| 17 | of which prefetch fills | 0 | 22 | 0 | 0 | 0 | 0 | 0 | 0 | ✔ |
| 18 | Merged (secondary) misses | 49 (12 load + 37 store) | 36 (11 load + 25 store) | 1 (requests on hold (replay table), not split) | 42 (30 load + 12 store) | 74 (requests on hold (replay table, any reason), not split) | 36 (36 load + 0 store) | n/c (MSHR merges happen inside the tile and are not visible at the TL port) | 0 (0 load + 0 store) | ✔ (depends on accesses in flight) |
| 19 | Load-pipe hit / miss events | – | – | – | 114 724 / 782 (incl. replays) | – | 117 540 / 772 (incl. replays) | – | – | ✘ |
| **E** | **DERIVED** |  |  |  |  |  |  |  |  |  |
| 20 | Lines fetched per 1000 committed accesses | 0.384 | 0.420 | 0.697 | 0.384 | 0.384 | 0.498 | 0.420 | 0.434 | ✔ |
| 21 | Bytes refilled (lines x line size) | 3 456 B | 3 776 B | 6 272 B | 3 456 B | 3 456 B | 4 480 B | 3 776 B | 3 904 B | ✔ |
| 22 | Merged share = merged / (demand misses + merged) | 47.6 % | 49.3 % | 1.0 % | 43.8 % | 57.8 % | 7.4 % | n/c | 0.0 % | ✔ |
| 23 | Prefetch share of fills | 0.0 % | 37.3 % | 0.0 % | 0.0 % | 0.0 % | 0.0 % | 0.0 % | 0.0 % | ✔ |
| 24 | Hit %, each design's own definition | 99.927 % (monitor hit / requests) | 99.948 % (monitor hit / requests) | 99.930 % ((requests - primary misses - on hold) / requests) | 98.466 % (load-pipe hit / load_req (replays included)) | 99.909 % ((requests - primary misses - on hold) / requests (as way 3)) | 99.458 % ((HPM read + write access - HPM read + write miss) / access (vendor events; read miss includes RB merges)) | 99.958 % ((committed loads + stores - D-cache Acquires) / (committed loads + stores)) | 99.957 % ((committed loads + stores - D-cache Acquires) / (committed loads + stores)) | ✘ |
| **F** | **TIME** |  |  |  |  |  |  |  |  |  |
| 25 | Cycles | 206 854 (trace replay, not a core) | 206 683 (trace replay, not a core) | 556 613 (whole program, reset to tohost (harness count)) | n/c (no program exit detected; emu cycleCnt 1500000 (limit)) | 161 171 (trace replay, first request to last answer, AXI read latency 1 (HPDcache directory init excluded)) | 484 586 (CPU cycles from reset release to the tohost store leaving the store queue (incl. boot stub and cache invalidation)) | 511 032 (core clock cycles from reset release to the last committed store (incl. boot ROM wait for the TSI wake-up)) | 911 042 (core clock cycles from reset release to the last committed store (incl. boot ROM wait for the TSI wake-up)) | ✘ |
| 26 | Miss type | program touches 54 lines of 64 B (3.4 KB), fits the cache; 54 demand fetches <= lines touched: cold only | program touches 54 lines of 64 B (3.4 KB), fits the cache; 37 demand fetches <= lines touched: cold only | program touches 54 lines of 64 B (3.4 KB), fits the cache; 98 demand fetches > lines touched (+44): wrong-path lines or evictions | program touches 54 lines of 64 B (3.4 KB), fits the cache; 54 demand fetches <= lines touched: cold only | program touches 54 lines of 64 B (3.4 KB), fits the cache; 54 demand fetches <= lines touched: cold only | program touches 54 lines of 64 B (3.4 KB), fits the cache; 450 demand fetches > lines touched (+396): wrong-path lines or evictions | program touches 54 lines of 64 B (3.4 KB), fits the cache; 59 demand fetches > lines touched (+5): wrong-path lines or evictions | program touches 54 lines of 64 B (3.4 KB), fits the cache; 61 demand fetches > lines touched (+7): wrong-path lines or evictions | ✔ |

## 3. Exact hit / miss per cache

Hit = served without a line fetch; merged = joined a line fetch already in flight; miss = started a line fetch (primary).
Hit % = hit / requests; primary-miss % = miss / requests. Bases differ (column "Requests counted").

| Cache | Kind | Requests counted | Hit | Merged | Miss (line fetched) | Hit % | Primary-miss % |
|---|---|---|---|---|---|---|---|
| Ours v8, prefetch off | loads | 110 356 | 110 335 | 12 | 9 | 99.981 % | 0.008 % |
|  | stores | 30 176 | 30 094 | 37 | 45 | 99.728 % | 0.149 % |
|  | **all** | 140 532 | 140 429 | 49 | 54 | 99.927 % | 0.038 % |
| Ours v8, prefetch on | loads | 110 356 | 110 336 | 11 | 9 | 99.982 % | 0.008 % |
|  | stores | 30 176 | 30 123 | 25 | 28 | 99.824 % | 0.093 % |
|  | **all** | 140 532 | 140 459 | 36 | 37 (+22 prefetch) | 99.948 % | 0.026 % |
| CVA6 HPDcache, our shape | loads | 111 444 | 111 390 | (not split) | 54 | 99.952 % | 0.048 % |
|  | stores | 30 177 | 30 133 | (not split) | 44 | 99.854 % | 0.146 % |
|  | **all** | 141 621 | 141 522 | 1 | 98 | 99.930 % | 0.069 % |
| XiangShan L1D | loads | 110 361 | 110 320 | 30 | 11 | 99.963 % | 0.010 % |
|  | stores | 13 749 | 13 694 | 12 | 43 | 99.600 % | 0.313 % |
|  | **all** | 124 110 | 124 014 | 42 | 54 | 99.923 % | 0.044 % |
| HPDcache standalone (trace) | loads | 110 361 | 110 352 | (not split) | 9 | 99.992 % | 0.008 % |
|  | stores | 30 177 | 30 132 | (not split) | 45 | 99.851 % | 0.149 % |
|  | **all** | 140 538 | 140 410 | 74 | 54 | 99.909 % | 0.038 % |
| XuanTie C910 L1D | loads | 118 312 | 117 875 | 36 | 401 | 99.631 % | 0.339 % |
|  | stores | 33 213 | 33 164 | 0 | 49 | 99.852 % | 0.148 % |
|  | **all** | 151 525 | 151 039 | 36 | 450 | 99.679 % | 0.297 % |
| SonicBOOM L1D (Medium) | loads | 110 361 | 110 348 | n/c | 13 | 99.988 % | 0.012 % |
|  | stores | 30 177 | 30 131 | n/c | 46 | 99.848 % | 0.152 % |
|  | **all** | 140 538 | n/c | n/c | 59 | n/c | 0.042 % |
| Rocket DCache (blocking) | loads | 110 361 | 110 346 | 0 | 15 | 99.986 % | 0.014 % |
|  | stores | 30 177 | 30 131 | 0 | 46 | 99.848 % | 0.152 % |
|  | **all** | 140 538 | 140 477 | 0 | 61 | 99.957 % | 0.043 % |

Bases: Ours v8, prefetch off: committed accesses (monitor, exact); Ours v8, prefetch on: committed accesses (monitor, exact); CVA6 HPDcache, our shape: cacheable requests the core sent (includes wrong-path loads); XiangShan L1D: loads: committed (hits derived); stores: store-buffer line writes; HPDcache standalone (trace): cacheable accesses of the ACCESS file; misses from HPDcache events (load = read_miss - write_miss); XuanTie C910 L1D: cacheable requests in the DA stage, first pass (includes wrong-path loads); SonicBOOM L1D (Medium): committed loads / stores (trace port); miss = TL Acquire of the D-cache (store: NtoT + BtoT); wrong-path misses, if any, are included in the misses; MSHR merges count as hits; Rocket DCache (blocking): committed loads / stores (trace port); miss = TL Acquire of the D-cache (store: NtoT + BtoT); wrong-path misses, if any, are included in the misses.

## 4. Golden check (default binary)

The image is the default binary (CVA6 CoreMark rv64im); expected numbers from `common/golden.txt`:

| Way | Counter | Expected | This run | |
|---|---|---|---|---|
| 1_cache_v8_pf_off | committed_instr | 723827 | 723819 | ✘ |
| 1_cache_v8_pf_off | committed_loads | 110361 | 110361 | ✔ |
| 1_cache_v8_pf_off | committed_stores | 30177 | 30177 | ✔ |
| 1_cache_v8_pf_off | hit_pct_own | 99.927 | 99.927 | ✔ |
| 1_cache_v8_pf_off | lines_fetched | 54 | 54 | ✔ |
| 1_cache_v8_pf_off | load_misses | 9 | 9 | ✔ |
| 1_cache_v8_pf_off | merged | 49 | 49 | ✔ |
| 1_cache_v8_pf_off | store_misses | 45 | 45 | ✔ |
| 2_cache_v8_pf_on | committed_loads | 110361 | 110361 | ✔ |
| 2_cache_v8_pf_on | committed_stores | 30177 | 30177 | ✔ |
| 2_cache_v8_pf_on | hit_pct_own | 99.948 | 99.948 | ✔ |
| 2_cache_v8_pf_on | lines_fetched | 59 | 59 | ✔ |
| 2_cache_v8_pf_on | load_misses | 9 | 9 | ✔ |
| 2_cache_v8_pf_on | merged | 36 | 36 | ✔ |
| 2_cache_v8_pf_on | prefetch_fills | 22 | 22 | ✔ |
| 2_cache_v8_pf_on | store_misses | 28 | 28 | ✔ |
| 3_cva6 | committed_instr | 723827 | 723827 | ✔ |
| 3_cva6 | committed_loads | 110361 | 110361 | ✔ |
| 3_cva6 | committed_stores | 30177 | 30177 | ✔ |
| 3_cva6 | cycles | 556613 | 556613 | ✔ |
| 3_cva6 | lines_fetched | 98 | 98 | ✔ |
| 3_cva6 | load_misses | 54 | 54 | ✔ |
| 3_cva6 | loads_seen | 111444 | 111444 | ✔ |
| 3_cva6 | merged | 1 | 1 | ✔ |
| 3_cva6 | read_req | 111488 | 111488 | ✔ |
| 3_cva6 | store_misses | 44 | 44 | ✔ |
| 4_xiangshan | committed_loads | 110361 | 110361 | ✔ |
| 4_xiangshan | committed_stores | 30177 | 30177 | ✔ |
| 4_xiangshan | lines_fetched | 54 | 54 | ✔ |
| 4_xiangshan | load_misses | 11 | 11 | ✔ |
| 4_xiangshan | loads_seen | 116511 | 116511 | ✔ |
| 4_xiangshan | merged | 42 | 42 | ✔ |
| 4_xiangshan | store_misses | 43 | 43 | ✔ |
| 4_xiangshan | stores_seen | 13749 | 13749 | ✔ |

**Golden check: 33 match, 1 differ.**
