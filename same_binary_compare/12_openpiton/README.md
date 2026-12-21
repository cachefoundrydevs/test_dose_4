# 12_openpiton - OpenPiton (Princeton) 1 x 1 tile with the CVA6 (Ariane) core: private L1.5 + L2 slice

**Status (2026-12-18): scripts written offline, not built, not run.** Nothing here has met a simulator yet. Every
number in "What it measures" is a definition, not a result. Not yet part of `run_all.sh` or `../ci/same_binary_compare.yml`.

| item | value |
|---|---|
| upstream | https://github.com/PrincetonUniversity/openpiton |
| commit | `1c6bfd2d2ea53ddd7b6f933fa2d439d1a540e207` (default branch head on 2026-12-16) |
| core | CVA6 / Ariane submodule `piton/design/chip/tile/ariane` at gitlink **`4c01614f83cd9dd91d115aa190bd4fc6a284b59e`** (pulp-platform/ariane.git = openhwgroup/cva6, "Bump CVA6 for OpenPiton, fix mmu issues (#968)", 2022-10-14; read from the GitHub contents API) |
| licence | OpenPiton BSD-style, plus GPLv2 parts from OpenSPARC T1 (`src/piton/GPLv2_License_OpenSPARCT1.txt`, `THIRDPARTYLICENSEREADME.txt`; e.g. `manycore.config`, `monitor.v.pyv`, `sims`); CVA6 Solderpad 0.51. Our scripts only patch a **work copy** and never redistribute OpenPiton files; the overlay adds one instance line to a GPLv2-headed testbench file inside that work copy. Check the licences before publishing a modified tree. |
| D-cache of this column | the **private D-side** of the tile: CVA6 L1D (write-through, 16 B lines) + OpenPiton L1.5 (write-back, 16 B lines), counted as one cache (see below) |
| simulator | Verilator through OpenPiton's own `sims -sys=manycore -x_tiles=1 -y_tiles=1 -vlt_build -ariane` (upstream CI job `vlt-ariane` in `src/.gitlab-ci.yml`) |
| `src/` | the repository's tracked files at that commit, without `.git`, **without `piton/verif/`** (480 MB) and **without submodules**: a reference copy for reading and for the offline path check, **not buildable** |

## Cache shapes (real, not the wanted 64 KB / 4 / 64 B)
Line sizes are fixed by the RTL: CVA6 L1D 16 B (`CONFIG_L1D_CACHELINE_WIDTH` 128 in `l15.h.pyv`), L1.5 16 B, L2 64 B.
| `--shape` | CVA6 L1D | L1.5 | L2 | why |
|---|---|---|---|---|
| `piton` (default) | 8 KB / 4 / 16 B | 8 KB / 4 / 16 B | 64 KB / 4 / 64 B | `manycore.config` defaults = what upstream builds; first build |
| `target` | 16 KB / 4 / 16 B | **64 KB / 4 / 16 B** | 256 KB / 4 / 64 B | nearest to the comparison: the L1.5 gets 64 KB / 4-way. The CVA6 L1D cannot: `wt_dcache.sv` / `wt_dcache_ctrl.sv` assert `DCACHE_INDEX_WIDTH <= 12` (4 KB per way, VIPT), so 16 KB is the 4-way maximum. L2 stays inclusive and larger than the L1.5; the wrapper's 32 768-cycle wake-up covers SRAM init up to 512 KB |
`counts.txt` writes the real shapes in `cache_shape` (L1.5 first, so `collect.pl` reads its KB) and `l2_shape`.

## How it runs
```
bash run.sh my.elf [--out DIR] [--piton-dir DIR] [--work DIR] [--shape piton|target] [--max-cycles N] [--jobs N] [--rebuild]
bash run.sh --build-only [--piton-dir DIR] [--work DIR] [--shape piton|target] [--jobs N]
```
`--piton-dir` = a full OpenPiton clone at the pinned commit with **only** the ariane submodule initialised:
`git clone https://github.com/PrincetonUniversity/openpiton && cd openpiton && git checkout 1c6bfd2d2ea53ddd7b6f933fa2d439d1a540e207 && git submodule update --init --recursive piton/design/chip/tile/ariane`
(not a top-level `--recursive`: the u-boot submodule URL is SSH and fails without keys). Without `--piton-dir`, run.sh
clones exactly that into `<work>/openpiton_src`. Needs bash, perl, git (clone only), tar, sha256sum, timeout, make, g++,
python3, dtc, Verilator, and `riscv64-unknown-elf-gcc` or xPack `riscv-none-elf-gcc` (sims builds the boot ROMs).

1. **ELF**: `common/elf_tool.pl check` (entry 0x8000_0000, tohost, segments below 0x9000_0000), hash.
2. **Image**: `elf_tool.pl image` -> `config/make_image.pl` -> `mem.image` in the format of OpenPiton's `rv64_img`
   (`@0000000080000000`, 32 bytes per line, file byte order, zero padding to 128 B); load checksum + readback check.
3. **Path check**: `config/check_hier_paths.pl` walks every probe of the monitor through `design/`, `verif/env/` and the ariane tree
   (modules defined more than once, such as `cmp_top`, are resolved per step: the definition holding the next element).
4. **Build** (reused while the stamp is unchanged): work copy of the tree (no `.git`, no `verif/diag`), `config/overlay.pl`
   puts `sb_monitor sb_monitor ();` before `endmodule // cmp_top` and appends `sb_monitor.v` to `manycore.flist`,
   `config/tool_wrappers.sh` bounds sims' `make -j` and maps `riscv64-unknown-elf-*` to xPack (adding
   `-march=rv64imac_zicsr_zifencei -mabi=lp64 -mcmodel=medany`), then `sims ... -vlt_build -ariane -config_*` (+`--no-timing`
   for Verilator >= 5). sims itself runs pyhp, builds the baremetal / linux boot ROMs and the PLIC register map.
   The binary is kept as `<work>/build_<shape>/bin/Vcmp_top` with `.stamp` (the CI caches only that folder).
5. **Run**: `Vcmp_top` in a fresh folder with `mem.image` and an empty `diag.ev` (OpenPiton's `my_top.cpp` and the iob
   model read both). Boot: OpenPiton's baremetal boot ROM (0xfff1010000) jumps to 0x8000_0000. Upstream end conditions
   are pushed out (`+max_cycle`, `+TIMEOUT`) so that our monitor always ends first and prints its counters.

## What it measures (`config/sb_monitor.v`, reads only)
| counts.txt key | source |
|---|---|
| committed_instr / _loads / _stores | CVA6 commit port: `commit_ack[p] & !commit_instr_id_commit[p].ex.valid` (the rule of OpenPiton's own PC fifo in `cva6.sv`), `fu` LOAD=1 / STORE=2, PC in the program window, snapshot at the last committed store (= tohost). `committed_instr` is therefore "up to the tohost store" (expected 723 819, golden total 723 827) |
| loads_seen, load_requests | CVA6 L1D load port: `req_ports_i[1].data_req & req_ports_o[1].data_gnt` (incl. killed / wrong path); load_requests excludes non-cacheable |
| stores_seen, store_requests | L1D store port 2 grants (into the write buffer) |
| uncached_loads | `miss_req[1] & miss_ack[1] & miss_nc[1]` |
| **lines_fetched** = load_misses + store_misses | L1.5 -> L2 NoC1 requests (`noc1encoder` input handshake): `LD_REQUEST` cacheable, `ST_FILL`; I-fills (`IFILL_REQUEST`) excluded |
| load_hits, store_hits, hit_pct_own | private D-side (L1D + L1.5 as one cache): requests - L1.5 line requests; store upgrades counted as hits |
| l1d_*, l15_*, noc1_*, noc3_writebacks, writebacks | L1D alone (`l1d_load_misses`, `l1d_load_hit_pct`), requests into the L1.5 (`transducer_l15_*` with `header_ack`), all NoC1 types, NoC3 write-backs; `fill_check` = L1D load misses vs L1.5 cacheable load requests |
| load_latency_avg / _hit_avg / _miss_avg / _l15_miss_avg / _samples | plan 6b: grant -> `data_rvalid` on port 1; hit = no L1D miss, miss = L1D miss, l15_miss = also an L1.5 line request (the miss latency includes OpenPiton's L2 and fake DRAM model) |
| merged*, read_req, vc_hits, loadpipe_* | `-` (no such counter) |
| cycles / program_cycles | from the CVA6 reset release (after the 32 768-cycle wake-up) / from the first program instruction, to the tohost store accepted by the L1.5 |
End: the CVA6 store to tohost accepted by the L1.5 (`transducer_l15_*`, address bits 39:3); its data is unswapped
(`wt_l15_adapter.sv` `swendian64`). The L1.5 / L2 are write-back, so the DRAM model never sees it.

## Outputs
`verdict.txt` (PASS / FAIL / RAN + why), `counts.txt`, `elf_sha256.txt`, `log.txt`, `counts_raw.txt`, `elf_check.txt`,
`image_info.txt`, `hier_check.txt`, `build_info.txt`, `build.log` (when built), `mem.image`.

## Files
| path | what |
|---|---|
| `run.sh` | the entry (above) |
| `config/openpiton.conf` | pins (OpenPiton, ariane gitlink), memory map, limits, the two shapes |
| `config/make_image.pl` | flat image -> `mem.image` (rv64_img format), load checksum, readback with bw_lib.c's rules |
| `config/sb_monitor.v` | the measurement monitor instantiated in cmp_top |
| `config/overlay.pl` | the two edits of the work copy (each must match exactly once) |
| `config/check_hier_paths.pl` | offline check of every monitor path (instances, generate labels, struct fields) and the DPI import |
| `config/tool_wrappers.sh` | `make -j` bound, `riscv64-unknown-elf-*` -> xPack |
| `ci/openpiton_same_binary.yml` | standalone workflow for the public test repo, branch `results-openpiton`, simulator cache |
| `config/ci_job_way12.yml` | job snippet for `../ci/same_binary_compare.yml`, to be pasted as job **way12b** (`way12` there is the ways 1 / 2 replay matrix) |
| `src/` | OpenPiton 1c6bfd2 reference copy (never changed, not buildable) |

## Checked offline (2026-12-18)
- `bash -n run.sh config/tool_wrappers.sh`, `perl -c` of every perl script; LF, ASCII.
- `check_hier_paths.pl`: 28 monitor paths + the `read_64b_call` DPI import found (design paths in `src/piton/design`;
  verif and CVA6 paths in copies of `piton/verif/env` files at 1c6bfd2 and of CVA6 4c01614 fetched from GitHub, since
  `src/` has neither). A misspelt signal and a misspelt struct field are reported (tested).
- 2026-12-21, after CI run 50726018528 failed the path check (28 of 29 "no instance ... system in module cmp_top"):
  the paths were right, the checker was wrong. `module cmp_top` is defined 7 times (`manycore_top.v.pyv` and an empty
  stub `module cmp_top();` in each `playback_driver*.v`), and the checker kept the first one found, which depends on
  the file system's readdir order (the runner's put a stub first). Now every definition is kept, folders are read in
  sorted order, and each step takes the first definition holding the next element (printed as `[dup ...]`).
  Checked against a shallow clone of OpenPiton 1c6bfd2 + CVA6 4c01614: old checker with reversed order reproduces
  `missing=28`; new checker gives `missing=0` in both orders (`SB_HIER_REVERSE_ORDER=1` is the test hook).
  Path evidence: `manycore_top.v.pyv:275` `system system(`, `design/rtl/system.v:698` `chip chip(`,
  `chip.v.pyv:1042` `tile0 (` (`:1124` renames it `tile<flat id>` = tile0 for 1 x 1), `tile.v.pyv:907`
  `begin : g_ariane_core`, `:1054` `) core (` (`ariane_verilog_wrap`), `:1079` `l15_wrap l15(`, `l15_wrap.v:120`
  `l15 l15 (`, `l15.v:932/1010` `noc1encoder noc1encoder(` / `noc3encoder noc3encoder(`, `ariane_verilog_wrap.sv:198`
  `) ariane (`, `ariane.sv:56` `) i_cva6 (`, `cva6.sv:678` `) i_cache_subsystem (` under `` `ifdef WT_DCACHE `` (set by
  `manycore.config:73` `-config_rtl=WT_DCACHE` for Ariane), `wt_cache_subsystem.sv:104` `) i_wt_dcache (`.
  The same paths are used upstream: `cross_module.h.pyv:72-82` (`CHIP` = `cmp_top.system.chip`).
- `overlay.pl` on copies of `manycore_top.v.pyv` / `manycore.flist` at 1c6bfd2: 1 + 1 edits, second run refused.
- `make_image.pl` on a synthetic image: padding as rv64_img, readback ok. The counts.txt post-processing on made-up SB lines.

## NOT verified (needs a first run) / biggest risks
1. **Verilator 5.020 vs the 4.014 upstream pinned**: OpenPiton + this CVA6 may not elaborate or compile (`--no-timing`
   added; `input reg` ports, `#` delays, SV in `.v` files). Fallback: build Verilator 4.x from source.
2. The sims pre-build: boot ROMs with xPack gcc through the wrappers (`stdint.h` with newlib is expected to work), `dtc`,
   `gen_plic_addrmap.py` (needs only python3 stdlib), pyhp with Ubuntu's python3; that `-config_*` on the command line
   overrides `manycore.config`.
3. Verilator accepting member selects on hierarchical struct references from the monitor, and `read_64b_call` from `$unit`.
4. That each handshake used (`header_ack`, NoC1 / NoC3 `req_ack`, `miss_ack`) pulses once per request; that the tohost
   store reaches the L1.5 as one 8-byte `STORE_RQ` (write buffer drains while the core spins).
5. Run time: OpenPiton + DPI memory model is slower than CVA6 alone; MAX_CYCLES 6 M and SIM_TIMEOUT 4 h are guesses.
6. The `target` shape (L1.5 64 KB, L2 256 KB) was never built upstream as far as known.
If the Verilator route proves impossible on a free runner, this way is to be marked "not feasible on a free runner" with the build log as reason.
