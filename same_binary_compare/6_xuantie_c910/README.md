# Way 6: XuanTie C910 (T-Head), the ELF on the full out-of-order core

**Status (2026-12-17): built and run on GitHub Actions: PASS** (test_dose_4 run 50013250471, workflow
`ci/c910_same_binary.yml`, Verilator 5.020, default binary = CVA6 CoreMark rv64im, image sha256 12b31438...5335):
`tohost = 1` (exit code 0) after 484 586 cycles. Committed loads / stores **110 361 / 30 177** (= golden), retired
instructions 723 827 (= golden; 723 819 up to the tohost store). L1D 64 KB / **2-way** / 64 B (fixed in the RTL):
70 lines fetched, 118 312 load accesses + 33 213 store accesses at the L1D (wrong-path / replays included), hit 99.458 %
(vendor events). `fill_check` differs: 450 line requests vs 70 fills, so `load_misses` / `store_misses` (401 / 49) count
line REQUESTS of the read buffer (repeats included), not distinct misses; `lines_fetched` (70) is the line count to
compare. First run 50012772744 stopped on `-Os` (Verilator 5 has no -Os; now -O3 -CFLAGS -O1). Job snippet
`config/ci_job_way6.yml` wired into `../ci/same_binary_compare.yml` (job way6) on 2026-12-17.

| item | value |
|---|---|
| upstream | https://github.com/XUANTIE-RV/openc910 |
| commit | `b91c90914c19f114d35c8f6b73408eb241ed847c` (default branch head on 2026-12-16) |
| licence | Apache 2.0 (see `src/LICENSE`) |
| D-cache source | `src/C910_RTL_FACTORY/gen_rtl/lsu/rtl/ct_lsu_dcache_*.v` (L1D), L2 in `gen_rtl/l2c/rtl/` |
| language | Verilog (generated) |
| L1D shape | **64 KB / 2-way / 64 B** (fixed, see "Cache shape") |
| simulator | Verilator >= 5.0 (preferred; Ubuntu 24.04 apt 5.020), Icarus fallback |
| files left out of `src/` | 3 PDF manuals in `doc/` (24-35 MB; listed in `.skipped`) |

## How it runs
```
bash run.sh my.elf [--out DIR] [--sim verilator|icarus] [--boot reset|crt0] [--c910-dir DIR] [--work DIR] [--max-cycles N] [--rebuild]
```
Needs bash, perl, sha256sum, timeout, make, g++ and Verilator >= 5.0 (`apt install verilator`) or Icarus
(`apt install iverilog`). No RISC-V tools, no Python, no network (sources = `src/` or `--c910-dir`).

1. **ELF**: `common/elf_tool.pl check` (entry 0x8000_0000, `tohost`, all segments below 0x80F0_0000), hash.
2. **Image**: `elf_tool.pl image` -> `config/make_image.pl` -> one `$readmemh` file for smart_run's 32 MB SRAM:
   the program at SRAM offset 0, a 14-instruction **boot stub** (`--boot reset`; 22 with `crt0`) at offset 0xFFF000, plus a load checksum.
3. **Work copy** of `src/smart_run/logical` patched by `config/overlay.pl` (every edit must match exactly):
   reset vector `pad_core0_rvba` = 0x00FF_F000 (the stub), and a second SRAM window 0x8000_0000 .. 0x81FF_FFFF in
   `axi_interconnect128.v` (taken out of the error slave). The file list is `C910_asic_rtl.fl` with `sysmap.h`
   replaced by `config/sysmap_same_binary.h`. `config/check_hier_paths.pl` checks every testbench path first.
4. **Build** (reused while the inputs are unchanged): Verilator with smart_run's own flags
   (`-Os -x-assign 0 -Wno-fatal --threads 4 -cc --exe --top-module top`) plus `--no-timing --build`
   (`soc.v` / `axi2ahb.v` contain `assign #1`), main = smart_run's `sim_main1.cpp` unchanged; or Icarus with
   smart_run's `-g2012 -Diverilog=1 -DIVERILOG_SIM`.
5. **Run** `config/tb_same_binary.v` (replaces smart_run's `tb_verilator.v`; same clock / reset / soc instance):
   loads the image into the 16 byte RAMs, recomputes the checksum from the SRAM, runs until the committed store to
   `tohost` leaves the store queue, prints `SB key=value` lines.

### Key decisions
| question | decision |
|---|---|
| where the ELF lives | bus 0x8000_0000 = SRAM offset 0 (new interconnect window, the slave uses `mem_addr[24:4]`, so it aliases 0x0) |
| cacheable? | upstream sysmap makes 0x0200_0000 .. 0xCFFF_FFFF strong-order (uncached). New region 3: 0x8000_0000 .. 0x81FF_FFFF cacheable (flag 01111, as the SRAM at 0x0). Regions 5..7 above 4 GB merged to stay at 8 |
| what the ELF does not do | T-Head CSRs: the stub does what smart_run's `crt0.s` does: mxstatus 0x638000, msmpr 1, mcor 0x70013 (invalidate), mhcr 0x11FF (I/D cache on, write-allocate, write-back, predictors), then `jr` 0x8000_0000 with a0 = 0. `--boot reset` (default) leaves mhint / mccr2 at reset = prefetchers OFF; `--boot crt0` sets them as crt0 (L1D + L2 prefetch on) |
| second core | `MULTI_PROCESSING` builds core 1, but smart_run holds it in reset (`pad_core1_rst_b = 0`) |
| end of test | first store to `tohost` (address match, bits 39:3) granted from the SQ into the write-merge buffer; its value is read from the SQ entry next cycle. PASS = value low word 1 (HTIF exit 0) |
| committed counts | retire slots 0..2 of `ct_rtu_rob_rt`, PC in 0x8000_0000 .. 0x81FF_FFFF (stub excluded), minstret rule (`num`, not split); snapshot at the last store retired (= tohost store; CoreMark then loops in `j .`) |
| cycles | CPU cycles from the release of the reset pulse to the end (includes stub + cache invalidation); `program_cycles` = from the first program instruction |

### Cache shape: wanted 64 KB / 4 / 64 B, real 64 KB / 2 / 64 B
`cpu_cfig.h` has `DCACHE_64K`. The L1D arrays are generated for 2 ways: tag array 512 x 54 bits (2 x 27, `tag_wen_b[1:0]`),
data 8 banks x 2048 x 32 bits = 64 KB, 64-byte lines, 512 sets. The only option is `DCACHE_32K` / `DCACHE_64K`; the way
count is not a parameter. **4-way is not possible without rewriting the generated RTL**; the comparison uses 2-way.
L2: 1 MB, 16 ways (default).

## Counters -> counts.txt
All read in the testbench from the core's own wires (nothing driven into the core), counted from the first program
instruction to the end.

| counts.txt key | source | note |
|---|---|---|
| committed_instr / _loads / _stores | ROB retire slots (above) | should equal golden 723 827 / 110 361 / 30 177 |
| loads_seen, load_requests | `ct_lsu_ld_da.lsu_hpcp_ld_cache_access` | vendor HPM "L1D read access": cacheable, first pass, incl. wrong path |
| stores_seen, store_requests | `ct_lsu_st_da.lsu_hpcp_st_cache_access` | vendor HPM "L1D write access" |
| loadpipe_misses / loadpipe_hits | `lsu_hpcp_ld_cache_miss` / access - miss | HPM read miss = primary misses + RB merges (+ prefetch-hit discards) |
| load_misses | `ct_lsu_rb`: `rb_create_ld_success && ld_da_rb_create_lfb` | load line requests (primary) |
| store_misses | `rb_create_st_success && st_da_rb_create_lfb` | store line requests (write-allocate) |
| lines_fetched | `ct_lsu_lfb`: `lfb_addr_rb_create_vld` + `lfb_addr_pfu_create_vld` | line fills started (demand + prefetch) |
| prefetch_fills | `lfb_addr_pfu_create_vld` | 0 with `--boot reset` |
| merged = merged_loads | `ld_da_rb_merge_vld` + `ld_da_hit_idx_discard_req` (first pass) | RB merge + same-index replay; merged_stores = 0 (a store waits) |
| uncached_loads | load DA, `!ld_da_page_ca` | |
| hit_pct_own | (HPM access - HPM miss) / access, reads + writes | vendor definition |
| cycles, program_cycles | testbench | |
| fill_check | load + store line requests vs LFB fills from RB | consistency line, not a verdict condition |
| read_req, vc_hits | `-` | no such counter |

The HPM counters themselves (mhpmcounter) count only if software programs `mhpmevent`, which the ELF does not;
the testbench counts their ungated event sources instead.

## Outputs
`verdict.txt` (`PASS 6_xuantie_c910 (64 KB / 2 / 64 B): tohost = 1 (exit code 0) after N cycles`; FAIL on a load-check
mismatch, max_cycles / stall / never_started, timeout, odd tohost != 1, even tohost (HTIF syscall); RAN if the tohost
store was seen but its value was not captured or tohost is not 8-byte aligned), `counts.txt`, `elf_sha256.txt`,
`log.txt`, `counts_raw.txt` (the `SB` lines), `elf_check.txt`, `image_info.txt` (stub listing, checksum),
`hier_check.txt`, `build_info.txt`, `build.log` (when built), `image.hex`.

## Inside
| path | what |
|---|---|
| `run.sh` | the entry (above) |
| `config/c910.conf` | commit, memory map, stub, limits, simulator, shape |
| `config/make_image.pl` | ELF image + boot stub -> SRAM hex, load checksum (`--selftest` checks the encoder) |
| `config/overlay.pl` | `patch`: reset vector + interconnect window in the work copy; `filelist`: the command file |
| `config/sysmap_same_binary.h` | the C910 memory-attribute table with 0x8000_0000 .. 0x81FF_FFFF cacheable |
| `config/tb_same_binary.v` | testbench top (`module top`) |
| `config/check_hier_paths.pl` | offline check of every hierarchical path / soc port of the testbench against `src/` |
| `config/ci_job_way6.yml` | GitHub Actions job snippet (not wired in) |
| `src/` | openc910 b91c909 (reference copy, never changed) |
| `results/` | default output folder |

## Checked offline (2026-12-17)
- `perl -c` of all perl scripts, `bash -n run.sh`; LF line endings.
- `make_image.pl --selftest`: the stub encodings match the GNU assembler encodings, the constant loader is simulated.
- `overlay.pl patch` on a copy of `smart_run/logical`: exactly 1 rvba, 1 SRAM_END, 3 sel0 and 3 sel3 edits; diff reviewed.
- `overlay.pl filelist` on the real `C910_asic_rtl.fl`: all 485 files exist, sysmap.h replaced once, after cpu_cfig.h.
- `check_hier_paths.pl`: 55 hierarchical paths and 10 soc ports exist (a wrong name is reported, tested).
- Upstream facts read from the sources: rvba path (`ct_biu_other_io_sync.v`, `ct_cp0_regs.v` mrvbr), sysmap region rule
  (`ct_mmu_sysmap.v`: region k = [base k-1, base k)), CSR numbers / reset values (`ct_cp0_regs.v`), core 1 in reset,
  cpu_clk = pad clock 1:1 (`clk_gen.v`), SRAM byte lanes (`f_spsram_large.v`), HPM event definitions, SQ data rotation.
- The counts.txt post-processing was run on a made-up `counts_raw.txt`.

## NOT verified (needs a first run)
- That C910 compiles and runs under Verilator 5.020 (smart_run claims "4.215 or newer"; CVA6's 5.050 should also do),
  and under Icarus with this testbench. Build time and memory unknown.
- That the boot stub runs (CSR writes, cache invalidation finishing) and the CVA6-built CoreMark (`crt.S`: mstatus,
  mtvec, `mcycle` / `minstret` reads) runs on C910 without traps.
- The tohost capture timing (`wmb_sq_pop_to_ce_grnt` + `sq_pop_addr`, value from `wmb_ce_data64` the next cycle);
  a store merged into an existing collect entry would not be captured (verdict RAN, counts still valid).
- That a ROB entry never holds two loads / stores (committed loads / stores count one per entry, as the vendor's own
  store event does). The golden comparison will show it.
- That `lfb_addr_rb_create_vld` is one pulse per fill (handshake) and that the RB / LFB counts agree (`fill_check`).

## Most likely first CI failures
1. Verilator 5.020 elaboration errors or C++ compile memory / time on the C910 model (16 GB swap is added).
2. `never_started` / `stall`: the stub or the reset vector patch does not take effect.
3. Load check mismatch (hex lane order) or `max_cycles` (tohost store not detected).
4. tohost value not captured (RAN) or different lane.
5. Committed counts differing from golden by a few (snapshot point, folded entries).

## Known gaps
- 2-way, not the wanted 4-way (generated RTL).
- The stack is not in the ELF: a program whose stack lies above 0x80F0_0000 would overwrite the stub area or leave
  the 32 MB window (CoreMark: stack = `_end` + 128 KB, fine).
- HTIF syscalls (printf through fromhost) are not served: such a program ends with FAIL at its first syscall.
- Counts start at the first program instruction; the stub's own I-side traffic is not counted, D-side it has none.

`src/` = the repository's tracked files at that commit, without `.git`. Get the same tree again:
`git clone https://github.com/XUANTIE-RV/openc910 && git -C openc910 checkout b91c90914c19f114d35c8f6b73408eb241ed847c`.
