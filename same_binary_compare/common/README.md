# common/: what all four ways share

| File | What it does | Used by |
|---|---|---|
| `elf_tool.pl` | `check <elf>`: ELF64 / little endian / RISC-V, entry 0x8000_0000, PT_LOADs in RAM, `tohost` symbol, no RVC (unless `--allow-rvc`); prints key=value, exit 1 + `reason=` if unusable. `image <elf> <out.bin>`: flat image from 0x8000_0000 (PT_LOAD file bytes; = `objcopy -O binary` for normal links). `symbol <elf> <name>`: value in hex | every way, run_all, CI |
| `hash_binary.sh` | writes `elf_sha256.txt`: `elf_sha256`, `image_sha256`, `image_bytes`; with a RISC-V objcopy on the PATH also `objcopy_image_sha256` and `image_methods_equal` | every way, run_all, CI |
| `install_spike.sh` | builds riscv-isa-sim at the pinned `SPIKE_COMMIT` into a prefix (skips if already built) | you, CI |
| `spike_trace.sh` | Spike `--log-commits` -> `trace.txt` (spike2trace.pl), `ram_image.hex` (bin2linehex.pl), `rom_image.hex`, `trace_summary.txt`; FAILS if a memory access of the log is missing from the trace or lies outside the RAM window, or if Spike reports tohost != 0 | ways 1 / 2, run_all, CI |
| `collect.pl` | reads `<results>/<way>/counts.txt` + `verdict.txt` -> `comparison.md` (binary check, complete table rows 1-26, exact hit / miss table, golden check) and `comparison.csv`; exit 1 if the ways ran different images | run_all, CI |
| `golden.txt` | expected counters of the default binary (image sha256 12b31438...5335), from the earlier published runs | collect.pl |

## The counts.txt keys (same in every way)
`-` = the design has no such counter; `n/c` = not collected.

| Key | Meaning |
|---|---|
| `way`, `label`, `design`, `cache_shape`, `line_bytes`, `prefetch`, `driver`, `simulator`, `verdict` | setup |
| `elf_sha256`, `image_sha256` | the binary that ran |
| `committed_instr`, `committed_loads`, `committed_stores`, `committed_basis` | the program (Spike / CVA6 commit stage / XiangShan rob) |
| `loads_seen`, `stores_seen` (+ `_basis`), `wrongpath_loads`, `uncached_loads`, `read_req` | traffic into the cache |
| `lines_fetched` | primary misses + prefetch fills (lines read from L2) |
| `load_misses`, `store_misses`, `prefetch_fills` | the split of `lines_fetched` |
| `merged`, `merged_loads`, `merged_stores` | secondary misses (CVA6: requests on hold, not split) |
| `loadpipe_hits`, `loadpipe_misses` | XiangShan load-pipe events (with replays) |
| `load_requests`, `load_hits`, `store_requests`, `store_hits`, `exact_basis` | the "exact hit / miss" table |
| `hit_pct_own`, `hit_pct_basis` | hit % in the design's own definition |
| `cycles`, `cycles_note` | time (not comparable across designs) |
| `distinct_lines` (ways 1 / 2) | 64-byte lines the program touches (footprint, row 26) |

## Run alone
```
perl common/elf_tool.pl check my.elf
bash common/hash_binary.sh my.elf elf_sha256.txt
SPIKE=$HOME/spike/bin/spike bash common/spike_trace.sh my.elf out/trace 1_cache_v8_pf_off/src/tools
perl common/collect.pl results/<date_time>
```
