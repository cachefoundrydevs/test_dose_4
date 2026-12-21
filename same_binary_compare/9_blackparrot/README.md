# 9_blackparrot - BlackParrot (Univ. of Washington), in-order RV64GC core, UCE unicore

**Status: scripts written offline (2026-12-18), not built, not run, not yet part of run_all.sh or ci/same_binary_compare.yml.**

| item | value |
|---|---|
| upstream | https://github.com/black-parrot/black-parrot |
| commit | `4a2cef1cde1a5632b4c4879fe26a31c569c9ee80` (default branch head on 2026-12-16) = `src/` |
| submodules (gitlinks of 4a2cef1, read from the GitHub API on 2026-12-18) | basejump_stl `dcd79bb`, HardFloat `5b7d5fe`, bedrock `ed68e74` (bedrock not needed: no file of it is in the tethered file lists) |
| Verilator | commit `afacb7a` (gitlink of black-parrot-tools master `6cfe142`, between v5.052 and v5.054), built from source; >= 5.036 required, Ubuntu 24.04 apt (5.020) is refused |
| licence | BSD-style (Univ. of Washington) (see `src/` licence file) |
| D-cache source | `src/bp_be/src/v/bp_be_dcache/bp_be_dcache.sv` (+ `_decoder`, `_wbuf`) |
| testbench | BlackParrot's own `bp_top/test/tb/bp_tethered` (config loader starts the core at `0x8000_0000`, DRAM model loads `+init_mem`; `+elf_file=prog.riscv` is also required, because the testbench always binds `bp_be_nonsynth_cosim`, which calls `$finish` at time 0 without it (`bp_be_nonsynth_cosim.sv` lines 175-178; first CI run 50725041745 failed this way). Only `null_cosim.cpp` is linked, so the ELF is not read by it) |

`src/` = the repository's tracked files at that commit, without `.git` and without submodules.

## Cache shape: 64 KB / 4 / 64 B is not possible

The L1 D-cache is virtually indexed, physically tagged: set index + block offset must fit in the 12-bit page offset
(`ctag_vbits_lp` in `bp_be_dcache.sv`), so 64-byte lines allow at most 64 sets, and the cache supports 1-8 ways.
The largest legal L1D with 64 B lines is 32 KB / 8 ways. Note: the upstream default is already 32 KB / 8 / 64 B
(`e_bp_default_cfg`: 64 sets x 8 ways x 512 bit), not an 8 KB-class cache.

| config (`--config`) | BlackParrot cfg | L1D | why |
|---|---|---|---|
| `SameBinaryBP32K8W` (default) | `e_bp_default_cfg`, unchanged | 32 KB / 8 / 64 B | the largest legal shape, nothing patched |
| `SameBinaryBP16K4W` | `e_bp_custom_cfg` + `+define+BP_DCACHE_SETS=64 +define+BP_DCACHE_ASSOC=4` | 16 KB / 4 / 64 B | the 4-way target shape at the size the VIPT limit allows |

Both: 1 MSHR, write-back, write-allocate, hit-under-miss, no prefetcher; L2 128 KB (2 slices, upstream default).
`counts.txt` states the real shape in `cache_shape` and why 64 KB is missing in `cache_shape_note`.

## Files

| file | what it does |
|---|---|
| `run.sh` | same CLI as the other ways: `bash run.sh <elf> [--out DIR] [--config NAME] [--setup] ...`. ELF check (`common/elf_tool.pl`, no RVC), hash (`common/hash_binary.sh`), image, build (cached by a stamp), run, `counts.txt`, `verdict.txt` |
| `config/blackparrot.conf` | every pin (commits, Verilator) and knob (configs, cycle limits, UART base) |
| `config/setup_tools.sh` | builds the pinned Verilator into `<home>/tools` (`--setup`, CI) |
| `config/check_shape.pl` | `rules`: the cache-shape rules of the source, before a build (256 x 4 x 64 B fails R1); `log`: after a run, the elaborated `SB_SHAPE` line and BlackParrot's "L1 D-Cache Total Size" must match the config |
| `config/sb_monitor.sv` | passive monitor bound to `bp_be_top`: committed instructions / loads / stores (commit port), D-cache lookups, hits, miss requests, held (replayed) misses, uncached requests, fills, fill beats, dirty-line reads, late returns; snapshot at the commit of the tohost store, then `DRAIN_CYCLES`, then `$finish` |
| `config/overlay.pl` | patches a WORK copy: 16550 stub in the host's getchar window (LSR reads 0x60, THR bytes printed), the monitor bind in `testbench.sv`, the expanded file list (checks every entry exists) |
| `config/check_hier_paths.pl` | checks offline that every hierarchical path, struct field and enum the monitor uses, and the host signals the overlay uses, exist in the sources (`perl config/check_hier_paths.pl config/sb_monitor.sv src`: 53 checked, 0 missing) |
| `config/bin2mem.pl` | flat image -> `prog.mem` in the `objcopy -O verilog` format BlackParrot's flow feeds to `+init_mem` |
| `config/blackparrot_counts.pl` | monitor names -> the shared `counts.txt` keys (`n/c` = not collected, `-` = no such counter, a `*_basis` line each) |
| `ci/blackparrot_same_binary.yml` | standalone workflow for the public test repo: default ELF from `results-cva6-trace`, tools + simulator caches, 355 min, publishes to `results-blackparrot` only when the run wrote files |
| `config/ci_job_way9.yml` | job snippet for `../ci/same_binary_compare.yml` (not wired in) |

## How to run

```
bash 9_blackparrot/run.sh coremark.elf --setup --out /tmp/r/9_blackparrot          # local: src/ + submodules cloned at the pins
bash 9_blackparrot/run.sh coremark.elf --bp-dir black-parrot --out /tmp/r/9_blackparrot   # a checkout with the two submodules
bash 9_blackparrot/run.sh --build-only --config SameBinaryBP16K4W --setup           # build only
perl common/collect.pl /tmp/r
```

PASS = the tohost store committed, its value (seen in the D-cache TV stage) has low word 1, the elaborated shape is the
config's, the counters are present. Counters are the snapshot at the tohost store commit (`*_total` = end of the drain).

## Counter definitions (exact hit / miss table)

Requests = cacheable first-pass lookups in the TV stage of `bp_be_dcache` (wrong path and replays included).
Hit = finished in TV; miss = `e_miss_load` / `e_miss_store` request accepted by the UCE (one line fetch each);
merged = missed while the one MSHR was busy, no request, replayed. `load_identity_check` / `store_identity_check`
verify requests = hits + misses + merged; `fill_check` compares miss requests with `set_tag` fills.

## Known risks (none of this has run)

1. Verilator: never built at `afacb7a`; the monitor's hierarchical reads into `calculator.pipe_mem.dcache` from a bound
   module and the two clock edges (dcache runs on `~clk_i`) are unverified in Verilator.
2. `e_bp_custom_cfg` relies on `` `ifdef`` inside a macro (`bp_aviary_define_override`); `check_shape.pl log` catches a wrong shape.
3. UART: the routing of `0x1000_0000` to the host (tile 16 -> I/O port) and the 0x60 LSR stub are traced in the source only.
   If the CVA6 crt uses a CSR BlackParrot lacks, `trace_exceptions` > 0 and the run may hang (cycle limit = FAIL).
4. DRAM: assumes the L2 DMA address maps byte 0 of `prog.mem` to `0x8000_0000` (as BlackParrot's own flow does).
5. `--x-initial fast`: register start values are not randomised (upstream setting).
