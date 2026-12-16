# Way 4: XiangShan (L1D 64 KB 4-way 64 B), the ELF on the full core

**What it is.** XiangShan at commit `ab70188`: the minimal core (`MinimalConfig`, because `DefaultConfig` needs ~128 GB
to build) with the L1 D-cache shape of `DefaultConfig` (64 KB, 4-way, 64-byte lines, set-PLRU): config class
`MinimalL1D64Config`, appended to `src/main/scala/top/Configs.scala` of the work copy. XiangShan's Verilator simulator
(`emu`) runs the ELF as a flat image at 0x8000_0000 with `--no-diff`; the run ends at a cycle limit and
`--force-dump-result` prints the XSPerf counters.

**Exit detection: none.** XiangShan stops by itself only on its own trap instruction, which a CVA6-style program does
not contain. The default binary ends in `j .` (no memory access), so its D-cache counts are complete at the limit and
the committed loads / stores equal Spike's. With `--ref` (run_all passes Spike's counts) the committed loads / stores
are compared: equal = PASS; more = the program kept accessing memory after its end (inflated counts) = FAIL; fewer =
raise `--max-cycles` = FAIL. Without `--ref` the verdict is RAN.

## Inside
| Path | What |
|---|---|
| `run.sh` | the entry: ELF check, flat image (perl), emu (given / cached / built), run, counters |
| `config/xiangshan.conf` | commit, config, container image, **MAX_CYCLES 1 500 000**, build flags, timeouts |
| `config/MinimalL1D64Config.scala` | the config class (byte-identical to what the earlier CI runs appended) |
| `src/` | XiangShan ab70188 tree with the submodules `make init` checks out (reference copy, unchanged) |
| `results/` | default output folder (`results/<date_time>/`), git-ignored; `work/` = build copy and cached emu (git-ignored) |

## Run it alone
```
bash run.sh my.elf [--out DIR] [--emu PATH] [--max-cycles N] [--ref trace_summary.txt] [--source src|clone] [--xs-dir DIR]
```
Building the emu needs Java, mill, Verilator, clang, ~12 GB memory (+ swap) and ~40 min; easiest in XiangShan's tool
container:
```
docker run --rm -it -v "$PWD/..:/w" -w /w/4_xiangshan ghcr.io/openxiangshan/xs-env:ubuntu-24.04 bash run.sh /w/my.elf
```
The built emu is kept in `work/emu_cached/` and reused. Source: by default a copy of `src/` in `work/xs` (`src/` itself
is never changed); `--source clone` clones the pinned commit and runs `make init-force` (as the CI).

## Outputs
`verdict.txt`, `counts.txt`, `elf_sha256.txt`, `log.txt` (emu output without `[PERF]` lines), `perf_core.txt` (all
counters, prefix stripped), `perf_dcache_nonzero.txt`, `image_info.txt`, `build_info.txt`.
Counters used: `missQueue: miss_req_allocate / miss_req_load_allocate / miss_req_store_allocate / miss_req_merge_load`,
`missQueue.entries_*: miss_req_merged / miss_req_primary`, `ldu_*: load_req / load_hit / load_miss`,
`sbuffer: sbuffer_req_fire / dcache_req_fire`, `rob: commitInstr / commitInstrLoad / commitInstrStore`.

## Expected for the default binary (CVA6 CoreMark rv64im)
1 500 000 cycles (limit), 1 133 431 committed instructions (723 827 of the program + the final loop), committed loads /
stores **110 361 / 30 177** (= Spike); **54 lines fetched** (11 load + 43 store allocations, 0 prefetch), 42 merged
(30 load); load pipe 116 511 requests, 114 724 hits, 782 misses; store buffer 30 177 stores in, 13 749 line writes
(`results-xiangshan-cva6` e66525c).
