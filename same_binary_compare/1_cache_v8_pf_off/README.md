# Way 1: cache_v8, prefetcher OFF (Spike trace replay)

**What it is.** The ELF runs once on the Spike ISA simulator; every committed load and store (address, size, data, PC)
becomes one line of `trace.txt`. The replay bench `tb_coremark_trace` plays the core's load/store unit: it sends the
accesses in program order (up to 8 in flight, obeys `stop`) into the cache_v8 SoC wrapper (`dcache_v7_v14_compat`:
cache + 4 dummy L2 banks with the L2 line model + AXI merge) and checks every answer (right idx, right kind, load data
= Spike's value). The L2 line model holds a RAM window at 0x8000_0000 (1 MB) preloaded with the program image. The hit
monitor counts every cacheable request once: hit / victim-cache hit / merged / miss. Way 2 is the same with PF=1.

## Inside
| Path | What |
|---|---|
| `run.sh` | the entry (identical file in way 2) |
| `config/replay.conf` | **PF=0**, L2 latency 7, 8 in flight, hang / cycle limits, RAM window, END marker, simulator |
| `src/rtl/`, `src/dummy_l2/`, `src/wrapper/` | byte-identical copies of the parent folder's `rtl/`, `dummy_l2/`, `wrapper/` (= cache_v8) |
| `src/sim/l1d_hit_monitor.v` | copy of the parent folder's hit monitor (with prefetch counters) |
| `src/tb/tb_coremark_trace.v` | the public replay bench + wiring of the monitor's 4 prefetch inputs under `HITMON_PF_PORTS` (set by run.sh when the monitor has them) |
| `src/tb/l2_doc_line_memory_ramwin.v` | `dummy_l2/l2_doc_line_memory.v` + the 3 define hooks of the public copy (RAM base / size / preload file); compiled instead of the original; without the defines identical behaviour |
| `src/tb/axi_mem_model.v` | AXI memory model for non-cacheable accesses (copy of the cache bench model) |
| `src/tools/spike2trace.pl`, `bin2linehex.pl` | Spike log -> trace; image -> 512-bit lines (LF copies of the public tools) |
| `results/` | default output folder of run.sh (`results/<date_time>/`), git-ignored |

## Run it alone
```
SPIKE=$HOME/spike/bin/spike bash run.sh my.elf [--out DIR] [--sim icarus|verilator] [--trace DIR] [--src DIR]
```
`--trace` reuses a trace folder made by `common/spike_trace.sh` (checked: same image sha256). `--src` selects another
source folder in the same layout (the CI passes the public copy; `files_sim.f` at its top is accepted). Needs perl,
Icarus >= 11 (or Verilator >= 5), Spike (`common/install_spike.sh`).

## Outputs
`verdict.txt` (`PASS 1_cache_v8_pf_off (icarus, pf=0): summary: N accesses sent, N answers, L loads checked ...`),
`counts.txt`, `elf_sha256.txt`, `log.txt` (simulation output), `v8_hit_miss_report.txt` (monitor report),
`build.log`, `build_info.txt`, `replay_defines.vh` (every setting), `trace_summary.txt`.

## Expected for the default binary (CVA6 CoreMark rv64im)
PASS; 110 361 loads / 30 177 stores (Spike), monitor: loads 110 356 (hit 110 335, merged 12, miss 9), stores 30 176
(hit 30 094, merged 37, miss 45): **54 lines fetched**, hit 99.927 %, 206 854 replay cycles (earlier public run,
Icarus, `results-cva6-trace` df12739).
