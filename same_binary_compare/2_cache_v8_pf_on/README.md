# Way 2: cache_v8, prefetcher ON (Spike trace replay)

**What it is.** Exactly way 1 (see `../1_cache_v8_pf_off/README.md`) with the prefetcher built and enabled
(`ENABLE_PF 1` on the SoC wrapper). `run.sh` and `src/` are identical to way 1; the ONLY difference is **PF=1** in
`config/replay.conf`. Prefetch fills are counted apart ("fetches issued" in the monitor report) and added to the lines
fetched; the monitor also reports useful / late prefetches and accuracy / coverage.

## Inside
| Path | What |
|---|---|
| `run.sh` | the entry (identical to way 1) |
| `config/replay.conf` | **PF=1**, everything else as way 1 |
| `src/` | identical to way 1's `src/` (cache_v8 copies, hit monitor, bench, line-model overlay, tools) |
| `results/` | default output folder of run.sh (`results/<date_time>/`), git-ignored |

## Run it alone
```
SPIKE=$HOME/spike/bin/spike bash run.sh my.elf [--out DIR] [--sim icarus|verilator] [--trace DIR] [--src DIR]
```

## Outputs
Same files as way 1: `verdict.txt`, `counts.txt`, `elf_sha256.txt`, `log.txt`, `v8_hit_miss_report.txt`, `build.log`,
`build_info.txt`, `replay_defines.vh`, `trace_summary.txt`.

## Expected for the default binary (CVA6 CoreMark rv64im)
PASS; monitor: loads 110 356 (hit 110 336, merged 11, miss 9), stores 30 176 (hit 30 123, merged 25, miss 28):
**37 demand + 22 prefetch = 59 lines fetched**, hit 99.948 %, 206 683 replay cycles (`results-cva6-trace` df12739).
