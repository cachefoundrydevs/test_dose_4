# same_binary_compare: one RISC-V binary, four ways, one D-cache table

**Latest results (2026-12-17): [`COMPARISON_2026-12-17.md`](COMPARISON_2026-12-17.md)** (eight L1 D-caches on the same binary: ours PF off / on, CVA6, XiangShan, HPDcache, C910, BOOM, Rocket).

One program (an RV64 ELF) runs on four ways, and ONE table compares their L1 D-cache numbers. The ways are:
(1) our cache_v8 with prefetch OFF, (2) cache_v8 with prefetch ON, (3) the CVA6 core with its HPDcache, and
(4) the XiangShan core with its L1D. Every way proves it ran the same loadable image (sha256).

```
same_binary_compare/
├── README.md                 this page
├── run_all.sh                one entry point: check + hash the ELF, run the chosen ways, build the table
├── common/                   shared by all ways (README inside)
│   ├── elf_tool.pl           ELF checks (RV64, entry 0x8000_0000, tohost, no RVC), flat image, symbol lookup
│   ├── hash_binary.sh        elf_sha256.txt: sha256 of the ELF and of its loadable image
│   ├── install_spike.sh      builds Spike at a pinned commit (reference trace for ways 1 / 2)
│   ├── spike_trace.sh        Spike run -> load/store trace + RAM image for the cache replay, with checks
│   ├── collect.pl            the result folders -> comparison.md + comparison.csv (+ golden check)
│   └── golden.txt            expected numbers for the default binary
├── 1_cache_v8_pf_off/        way 1: Spike trace replayed into cache_v8, prefetcher off
│   ├── README.md  run.sh  config/replay.conf (PF=0)  results/
│   └── src/                  its own copy: rtl/ dummy_l2/ wrapper/ (= cache_v8), sim/ (hit monitor), tb/, tools/
├── 2_cache_v8_pf_on/         way 2: the same, prefetcher on (config/replay.conf PF=1; everything else identical)
├── 3_cva6/                   way 3: CVA6 2b5dbdf, Verilator 5.050 harness, HPDcache 64 KB 4-way 64 B (or as published)
│   ├── README.md  run.sh  results/
│   ├── config/               cva6.conf, dcache_shape.pl (cache shape), measurement.patch (counters)
│   └── src/                  CVA6 2b5dbdf tree (reference copy)
├── 4_xiangshan/              way 4: XiangShan ab70188, MinimalL1D64Config, emu
│   ├── README.md  run.sh  results/
│   ├── config/               xiangshan.conf (cycle limit ...), MinimalL1D64Config.scala
│   └── src/                  XiangShan ab70188 tree with its submodules (reference copy)
├── ci/
│   ├── same_binary_compare.yml     GitHub Actions workflow for the public test repository
│   └── publish_to_test_dose_4.sh   copies the public part there and checks it
└── results/                  run_all.sh output: results/<date_time>/ (git-ignored)
```

Every way folder looks the same: `README.md` (one page), `src/` (that way's sources only), `config/` (what makes the
way different), `run.sh` (one entry: `bash run.sh <elf> [--out dir]`), `results/` (created at run time). Every way
writes the same result files: **`verdict.txt`** (one line PASS / FAIL / RAN + why), **`counts.txt`** (key=value, the
same keys everywhere, read by the collector), **`elf_sha256.txt`**, **`log.txt`** (the simulator output).

## How to run (5 steps, Linux, e.g. Ubuntu 24.04)
1. Tools for ways 1 / 2: `sudo apt-get install -y iverilog device-tree-compiler libboost-regex-dev libboost-system-dev build-essential git perl`
2. Spike (once): `bash common/install_spike.sh $HOME/spike && export SPIKE=$HOME/spike/bin/spike`
3. Ways 1 and 2 (~1 h each with Icarus): `bash run_all.sh my.elf --ways 1,2`
4. Ways 3 / 4 (hours, see their README: CVA6 needs Python + Verilator 5.050, XiangShan needs its tool container and
   ~12 GB memory): `bash run_all.sh my.elf --ways 1,2,3,4 --cva6-args "--install-tools"` (or one way alone:
   `bash 3_cva6/run.sh my.elf`)
5. Read `results/<date_time>/comparison.md` (also `comparison.csv`, and each `<way>/verdict.txt`).

On GitHub: copy the public part to the test repository (section "Publishing the workflow"), then Actions ->
"same binary compare" -> Run workflow. The ELF input is a URL; empty = the default binary below.

## The four ways
| Way | What runs | Simulator | What is counted | Comparable rows |
|---|---|---|---|---|
| 1 `1_cache_v8_pf_off` | Spike trace of the ELF (committed loads / stores, program order, up to 8 in flight) replayed into cache_v8 + 4 dummy L2 banks (L2 line model, RAM window 0x8000_0000 + 1 MB preloaded with the image); every load answer checked against Spike | Icarus (Verilator optional) | hit monitor: per request hit / victim-cache hit / merged / miss, loads and stores apart | 7-9, 14-18, 20-23, 26 |
| 2 `2_cache_v8_pf_on` | the same with the prefetcher built and on | Icarus | the same + prefetch fetches issued | same |
| 3 `3_cva6` | the full CVA6 core (2b5dbdf, profile_perf64_axi) running the ELF in its Verilator TestHarness; HPDcache 64 KB / 4-way / 64 B (`--shape published`: 32 KB / 8-way / 16 B) | Verilator 5.050 | HPDcache events (read / write requests, primary read / write misses, on hold), load-port split (sent, killed, cacheable, uncached), committed instructions / loads / stores | same |
| 4 `4_xiangshan` | the full XiangShan core (ab70188, MinimalConfig + DefaultConfig L1D 64 KB / 4-way / 64 B) running the flat image, ends at a cycle limit | XiangShan emu (Verilator) | XSPerf: miss queue allocations (load / store), merges, load-pipe events, store buffer, rob commit counts | same |

## Ways 5 to 12: other open-source D-caches (source only, 2026-12-16)

Copied from their public repositories at the head commit of 2026-12-16 (tracked files, no `.git`, no submodules,
files over 5 MB left out). **Not built, not run, not in `run_all.sh` yet**; each folder's README gives upstream,
commit, licence, where the D-cache is, how it would run, and the missing submodules. They are added one at a time
(config/, run.sh, counts.txt for collect.pl) when a comparison uses them.

| way | folder | D-cache | language | licence | kind of run |
|---|---|---|---|---|---|
| 5 | `5_hpdcache` | HPDcache standalone (cv-hpdcache 963b087) | SV | Solderpad 2.1 | cache only: `run.sh <access.txt> <mem.txt>` (same files and AXI memory model as `../trace_tb/`; 64 KB / 4 / 64 B, PLRU, 1 port); **runs, PASS** (2026-12-17), in run_all.sh and the CI workflow |
| 6 | `6_xuantie_c910` | XuanTie C910 L1D + L2 (openc910 b91c909) | Verilog | Apache 2.0 | full OoO core; **runs, PASS** (2026-12-17): L1D 64 KB / 2-way (fixed), 70 lines fetched, committed loads / stores = golden |
| 7 | `7_boom` | SonicBOOM non-blocking L1D (riscv-boom 53cf7ac) | Chisel | BSD-3 | full OoO core (Chipyard, not copied); **runs, PASS** (2026-12-17, standalone run, job wired into the CI workflow 2026-12-18) |
| 8 | `8_rocket` | Rocket DCache / NBDcache (rocket-chip 052ab7b) | Chisel | Apache 2.0 / BSD | full in-order core; **runs, PASS** (2026-12-17, standalone run, job wired into the CI workflow 2026-12-18) |
| 9 | `9_blackparrot` | BlackParrot bp_be_dcache (4a2cef1) | SV | BSD-style | full core; **scripts written offline 2026-12-18, not built, not run** (real L1D <= 32 KB / 8 / 64 B, see its README) |

| 10 | `10_naxriscv` | NaxRiscv DataCache (9f452d5) | SpinalHDL | MIT | full OoO core |
| 11 | `11_nutshell` | NutShell Cache (aa012af) | Chisel | Mulan PSL v2 | full in-order core |
| 12 | `12_openpiton` | OpenPiton L1.5 + L2 (1c6bfd2; `piton/verif/` left out) | Verilog | BSD + GPLv2 parts | full many-core (core CVA6); **scripts written offline 2026-12-18, not built, not run** (L1D 8 KB, L1.5 8 KB, L2 64 KB; CVA6 L1D cannot be 64 KB) |

Not copied: Sargantana (bsc-loca, its repository has no D-cache), and the L2 / LLC caches (XiangShan CoupledL2 /
HuanCun / OpenLLC, SiFive InclusiveCache, PULP axi_llc, BaseJump bsg_cache).

## Inputs: which ELF works
`common/elf_tool.pl check` decides: ELF64 little-endian RISC-V, entry = 0x8000_0000, all loadable segments in RAM,
a `tohost` symbol (CVA6's harness and Spike end on a write to it, like CVA6's `verif/tests/custom/env`), and for
ways 1 / 2 no compressed instructions (the trace tool decodes 32-bit encodings; build with `-march=rv64im...` without
`c`). Float loads / stores and atomics are not traced either: the trace step counts every memory line of the Spike log
and FAILS if one is missing from the trace (never a silent gap). The cacheable accesses must lie in the 1 MB window
(config `RAM_BYTES`). For XiangShan the program should end in a loop WITHOUT memory accesses (CoreMark: `j .`); a
`tohost` store loop would inflate its store counts (way 4 then FAILS its Spike comparison).

**Default binary** (the CI default, = all earlier runs): CVA6's own CoreMark, rv64im, lp64, 1 iteration, -O3, built with
`cook.py coremark -t profile_perf64_axi -c github_actions_gcc --march rv64im_zicsr_zifencei --mabi lp64`, xPack
riscv-none-elf-gcc 14.2.0-3. ELF sha256 `068bdf9e...72f5` in the earlier runs (differs per build path), loadable image
sha256 `12b31438a4626e89ae580218fb50e1fdb7ecc749bd6e14c7114901158f1c5335` (the image is what must match).

## Outputs
`results/<date_time>/`: `elf_sha256.txt`, `program.elf`, `trace/` (ways 1 / 2), one folder per way
(`verdict.txt`, `counts.txt`, `elf_sha256.txt`, `log.txt` + way-specific files), `comparison.md`, `comparison.csv`,
`run_all.log`. CI: artifact `comparison` and branch `results-same-binary`.

## Golden check (default binary)
The collector compares automatically when the image sha256 is the default one (`common/golden.txt`):

| | Ours pf off | Ours pf on | CVA6, our shape | CVA6, published | XiangShan |
|---|---|---|---|---|---|
| committed instr / loads / stores | 723 827 / 110 361 / 30 177 | same | same | same | loads / stores same (instr + final loop) |
| lines fetched (load + store) | **54** (9 + 45) | **37 + 22 prefetch** | **98** (54 + 44) | **358** (195 + 163) | **54** (11 + 43) |
| merged | 49 | 36 | 1 (on hold) | 0 | 42 |
| hit % (own definition) | 99.927 % | 99.948 % | 99.930 % | 99.747 % | 98.47 % (load pipe) |
| cycles | 206 854 (replay) | 206 683 (replay) | 556 613 | 556 650 | n/c (cycle limit) |

Checked here, offline: `collect.pl` run on the published result files of the earlier runs reproduces both earlier comparison tables
and the golden check gives 41 / 41 matches; `elf_tool.pl image` on the earlier ELF gives the image
sha256 above and `bin2linehex.pl` the same 641 lines.

## Reading the table, comparability
- **Same program**: committed instructions / loads / stores are equal on every way (Spike = CVA6 commit counter =
  XiangShan rob counter). XiangShan's instruction count adds the final loop (it runs to the cycle limit).
- **Bases differ** for "requests": ours = the committed accesses (the replay sends only those; the monitor
  classifies 110 356 of the 110 361 loads and 30 176 of the 30 178 stores incl. the END marker; the small difference is
  not explained yet); CVA6 = cacheable requests the core
  sent, including wrong-path loads (1 083 for CoreMark; 374 more uncached); XiangShan loads = load-pipe requests with
  replays and speculation, stores = **store-buffer line writes** (30 177 stores merged into 13 749 line writes), so its
  store "requests" are not stores.
- **Lines fetched from L2** (primary misses + prefetch fills) is the fair cross-design number: same shape, same
  program -> ours and XiangShan 54, CVA6 98 (estimate, not proven: its wrong-path loads and near-zero merging).
- **Merged** depends on how many accesses are in flight (replay: up to 8; CVA6 almost none).
- **Hit %** has each design's own definition (row 24) and is not comparable across designs; the "Exact hit / miss"
  table uses one definition (hit = no line fetch) on each design's own basis.
- CVA6's `read_req` counts a store miss's line read as a read request (= cacheable loads + write misses).
- XiangShan cycles are not comparable (no exit detection); ours are a trace replay, not a core.
- CoreMark fits in 64 KB: all misses are cold. Row 26 shows the footprint from the trace. A larger workload is needed
  to separate the designs; this setup takes any ELF that passes the checks.

## Pinned versions and network access
| What | Pin | Fetched by |
|---|---|---|
| CVA6 | `2b5dbdfc09603647e343838f62ab70252d72af1b` (+ submodules, cook.py git-dependencies) | 3_cva6/run.sh (clone mode), CI |
| Verilator (CVA6) | 5.050 (CVA6's setup action / `--install-tools`) | CI action, 3_cva6/run.sh |
| CVA6 Spike libraries | CVA6's `verif/regress/install-spike.sh` (vendored in core-v-verif) | CI action, 3_cva6/run.sh |
| xPack riscv-none-elf-gcc | 14.2.0-3 (default binary + objcopy hash only) | CI |
| Spike (trace, ways 1 / 2) | riscv-isa-sim `129eaa195093de986dda812ba283f923f6883062` (master of 2026-12-16; earlier runs used the unpinned master of 2026-12-15, the golden counts check the pin) | common/install_spike.sh, CI |
| XiangShan | `ab701884f1d5605f18db29888a8f1bcfaba12080` + `make init` submodules; container `ghcr.io/openxiangshan/xs-env:ubuntu-24.04` | 4_xiangshan/run.sh (clone mode), CI |
| Python packages | CVA6 `flows/requirements.txt` with `.github/cook/constraints.txt` | 3_cva6/run.sh, CI |
| Icarus / Verilator (ways 1 / 2) | Ubuntu 24.04 packages | apt |
No other network access: our own scripts are bash + perl (core modules only).

## Sources: local runs vs CI
| Way | Local (this folder) | CI (public test repository) |
|---|---|---|
| 1 / 2 | `src/` = byte-identical copies of `rtl/`, `dummy_l2/`, `wrapper/` of the parent folder (= cache_v8) and its `sim/l1d_hit_monitor.v`; `tb/axi_mem_model.v` (bench AXI model); `tb/tb_coremark_trace.v` (the public replay bench + optional wiring of the monitor's 4 prefetch inputs, define `HITMON_PF_PORTS`); `tb/l2_doc_line_memory_ramwin.v` (the dummy_l2 L2 line model + the RAM-window defines of the public copy, compiled instead of the original); `tools/` (spike2trace.pl, bin2linehex.pl, LF endings) | the public `cache_v7_freeze/` copy (= cache_v8 minus the MSHR prefetch-error fix, a path CoreMark never hits; its line model already has the RAM-window defines) + `coremark_trace/tb` + `coremark_trace/tools`, assembled into the same src/ layout (`--src`) |
| 3 | default: a pinned clone in `3_cva6/work/` (cook.py needs git), compared with `src/` (`src_compare.txt`); `--source src` builds from the src/ copy (untested); config/ applied to the work copy, src/ never changed | CVA6 checkout at the pinned commit + CVA6's own setup action; `run.sh --cva6-dir` applies the same config/ (shape + measurement.patch) |
| 4 | default: a copy of `src/` in `4_xiangshan/work/` + the config class; or `--source clone`; or `--emu` | pinned checkout + `make init-force` + the same config class; emu cached under the key `xs-emu-<commit>-MinimalL1D64Config-t1` (shared with xiangshan_cva6_bin) |

## Publishing the workflow to the public test repository (test_dose_4)
1. Clone it: `git clone https://github.com/<owner>/test_dose_4 ~/td4`
2. Copy and check: `FORBIDDEN='<your private words, | separated>' bash ci/publish_to_test_dose_4.sh ~/td4`. It copies
   the scripts, configs and READMEs (never the `src/` folders) to `same_binary_compare/` and the workflow to
   `.github/workflows/same_binary_compare.yml`, then checks for CR, private paths and your words.
3. Review `git -C ~/td4 status` / `git diff --cached` (nothing outside those two paths).
4. Commit and push to main. This push starts ONLY this workflow (its own path; no other workflow of the repository
   triggers on `same_binary_compare/`) with the default binary and all four ways. Pushes that touch other workflows
   should carry `[skip ci]` (other workflows force-push their `results-*` branches); note the results-branch SHAs first.
5. Watch Actions -> "same binary compare"; results on branch `results-same-binary` (unchanged if no way produced counts).

## Runs on GitHub (test_dose_4)
| run | commit | result |
|---|---|---|
| 1 (49756629812) | 6824b65 | way 3 CVA6: PASS, golden 5 / 5 (723 827 instr, 110 361 loads, 30 177 stores, 556 613 cycles, 98 lines); way 4 XiangShan: ran to the cycle limit, 54 lines (11 load + 43 store), 42 merged, 0 prefetch fills; ways 1 / 2: skipped, the trace step failed (`common/spike_trace.sh` used a relative tools path after `cd`; fixed: made absolute). Same image sha256 12b31438...5335 on every way. Branch `results-same-binary` 959d9be |
| 2 (49775094282) | e5dc34f | running (all four ways, with the fix) |

## Known risks
- Way 3 risk below is settled by run 1 (harness run with the ELF works, golden 5 / 5).
- Way 3 runs the harness binary directly with cook's arguments (cook's run recipe accepts only cook-compiled tests);
  the harness preloads the ELF and ends on tohost. Golden: SUCCESS after 556 613 cycles for the default binary.
  Whether the harness build needs the cook toolchain configuration (CONFIG_DIR) is not checked: the earlier workflow set it.
- Way 4 has no exit detection (run 1: no `--ref` counts because the trace step failed; its committed loads / stores were still 110 361 / 30 177, equal to CVA6) (cycle limit); counts after the program's end are only safe without memory accesses.
- Ways 1 / 2 local: the RAM-window overlay and the 4 extra monitor connections are new; the public flow (CI) is the one
  that passed before. The Verilator define-quoting bug is fixed by the generated `replay_defines.vh` (not yet run).
- Spike is pinned to a newer commit than the earlier (unpinned) runs: the golden counts check it.
