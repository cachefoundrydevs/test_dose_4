# Way 8: Rocket (Berkeley / SiFive / CHIPS Alliance), the ELF on the full in-order core in Chipyard

**Status (2026-12-18): runs, PASS.** GitHub run 50021383246 (workflow `ci/rocket_same_binary.yml`, branch `results-rocket` e4ab95b): tohost = 1, 723 819 instructions to cycle 911 042, committed loads / stores 110 361 / 30 177 (= golden), 61 lines fetched (15 load + 46 store misses), image sha256 equal to the other ways. Job `way8` is now wired into `../ci/same_binary_compare.yml` (2026-12-18; not yet run inside the combined workflow). Not in `../run_all.sh` (a Chipyard build is a CI job).

| item | value |
|---|---|
| upstream | https://github.com/chipsalliance/rocket-chip (reference copy in `src/`) |
| `src/` commit | `052ab7b5bfc43d21022399bdb3561874286a3eaa` (default branch head on 2026-12-16) |
| simulated commit | **`ece7b9ad544b07df39cd13b6fd7236562a26355d`** = Chipyard 1.15.0's `generators/rocket-chip` (see below) |
| licence | Apache 2.0 and BSD (`src/LICENSE.SiFive`, `src/LICENSE.Berkeley`) |
| D-cache source | `src/src/main/scala/rocket/DCache.scala` (blocking, used), `NBDcache.scala` (non-blocking) |
| language | Chisel (Scala) |
| L1D shape | **64 KB / 4-way / 64 B** (256 sets), blocking `DCache`, VM off (see "Cache shape") |
| simulator | Chipyard 1.15.0 `sims/verilator` (TestHarness, SimDRAM + DRAMSim2, fesvr over TSI), Verilator 5.022 |
| files left out of `src/` | none; rocket-chip's own submodules (hardfloat, cde, chisel, diplomacy) are not needed: Chipyard brings its own |

## How it runs
```
bash run.sh my.elf [--setup] [--config CLASS] [--out DIR] [--home DIR] [--cy-dir DIR] [--tools DIR] [--sim-dir DIR]
               [--rebuild] [--max-cycles N]
```
Everything is done by `../common/chipyard/way_run.sh` (shared with way 7; details in `../common/chipyard/README.md`):
1. **ELF**: `common/elf_tool.pl check` (entry 0x8000_0000 = Chipyard's DRAM base, segments inside its 256 MB, `tohost`;
   compressed instructions allowed) + `hash_binary.sh`.
2. **Simulator**: reused from `<home>/sim/<CONFIG>/` when its stamp matches; else built: `--setup` creates the tools
   (`setup_tools.sh`: Verilator 5.022, firtool 1.75.0, Spike libraries) and the Chipyard work copy
   (`setup_chipyard.sh`: tag 1.15.0 + Chipyard's minimal submodule init), then `build_sim.sh` installs
   `config/SameBinaryRocketConfigs.scala` + `../common/chipyard/scala/SameBinaryMonitors.scala`, runs `make verilog`,
   **checks the generated DTS for 256 sets / 65536 bytes / 64 B lines** and builds the Verilator simulator.
3. **Run**: `simulator +permissive +dramsim ... +loadmem=<elf> ... +permissive-off <elf>`; ends when the program
   writes `tohost`.
4. **Counts**: the monitors print `SB key=value` lines at the end -> `counts_raw.txt` -> `counts.txt`.

`<home>` = `$SBC_CY_HOME` or `$HOME/sbc_chipyard` (Chipyard work copy ~4 GB, tools ~1 GB, one simulator ~100 MB).

## Config (`config/SameBinaryRocketConfigs.scala`, `config/rocket.conf`)
| class | what | shape (checked in the DTS) |
|---|---|---|
| **`SameBinaryRocketConfig`** (default) | Chipyard's `RocketConfig` (`WithNHugeCores(1)` + `AbstractConfig`) + `WithL1DCacheSets(256)` + `WithL1DCacheWays(4)` + `WithoutVM` + measurement | 64 KB / 4 / 64 B, blocking |
| `SameBinaryRocketNBConfig` | the same + `WithL1DCacheNonblocking(2)` (NBDcache, as Chipyard's PrefetchingRocketConfig) | 64 KB / 4 / 64 B, 2 MSHRs (untested) |
| `SameBinaryRocket16WayConfig` | VM kept, `WithL1DCacheSets(64)` + `WithL1DCacheWays(16)` | 64 KB / 16 / 64 B (untested) |

**Blocking or non-blocking:** Chipyard's default Rocket (`WithNHugeCores`) sets `DCacheParams(nSets = 64, nWays = 8,
nMSHRs = 0)` (32 KB), and `nMSHRs = 0` selects rocket's **blocking `DCache`** (`HellaCache.scala`: `nMSHRs == 0 ->
new DCache`). The default way-8 config keeps the blocking cache, as the default Chipyard config does.

### Cache shape: 64 KB / 4 / 64 B needs VM off
`rocket/DCache.scala`: `require(!usingVM || tagLSB <= pgIdxBits, "D$ set size must not exceed 4 KiB")`. 256 sets x 64 B
= 16 KB per way, so the exact shape is only legal with `useVM = false` (`WithoutVM`: no Sv39 translation, no TLB walk;
M-mode programs like the default binary are not affected; it never writes `satp`). If VM must stay, use
`SameBinaryRocket16WayConfig` (4 KB per way). Everything else is Chipyard default: I-cache 32 KB / 8, L2 = SiFive
InclusiveCache with `WithInclusiveCache` defaults, 1 DRAM channel, no L1 prefetcher.

Additions every config gets (`WithSameBinaryMeasurement`): the trace port (`WithTraceIO`) with a trace monitor, a
TileLink monitor on the tile master port, and an **NS16550 stub at 0x1000_0000** (the default binary prints through a
16550 there; Chipyard has none). See `../common/chipyard/README.md`.

## Counters -> counts.txt
| key | source |
|---|---|
| `committed_instr` / `_loads` / `_stores` (+ `committed_amos`) | trace port, valid && !exception, PC in 0x8000_0000 + 256 MB, **snapshot at the last committed store (= the tohost store)**; `retired_instr_total` = all to the end |
| `lines_fetched` | TL **GrantData** to the "Core 0 DCache" client at the tile master port |
| `load_misses` / `store_misses` / `store_upgrades` | TL Acquire of the D-cache by grow param NtoB / NtoT / BtoT; `fill_check` compares NtoB + NtoT with GrantData |
| `uncached_loads` / `uncached_stores` | TL Get / Put of "Core 0 DCache MMIO" (the UART LSR polls / THR writes) |
| `merged` | 0: the blocking cache has no secondary misses (a miss nacks and replays) |
| `load_requests` / `load_hits`, `store_requests` / `store_hits`, `hit_pct_own` | basis = committed loads / stores; hit = committed access minus its D-cache Acquires |
| `loads_seen`, `stores_seen`, `wrongpath_loads` | n/c: the core-to-D-cache request port is inside the tile and not probed (Rocket is in-order; wrong-path D-cache accesses are killed before they miss) |
| `writebacks`, `dc_*`, `icache_get` | raw TL counts (ReleaseData, Release, Probe, ProbeAck, GrantAck, I-cache Gets) |
| `cycles` | core cycles from reset to the last committed store (boot-ROM wait included); `program_cycles` from the first program instruction |

`verdict.txt`: `PASS 8_rocket (64 KB / 4 / 64 B): tohost = 1 (exit code 0); N instructions ...`; FAIL on a non-zero exit
(`*** FAILED *** (exit code = N)`, `(timeout)`, an assertion), on timeout or a build / DTS-check failure; RAN when the
simulator ended with tohost = 1 but the counters are missing.

## CI (GitHub ubuntu-24.04, estimates, not measured)
| step | first run | with caches |
|---|---|---|
| tools (Verilator 5.022, Spike libs, firtool) | ~20-25 min | restored (~1 min) |
| Chipyard clone + minimal submodules | ~5-15 min | skipped when the simulator is cached |
| sbt assembly (chipyard + tapeout jars), generator, firtool | ~20-35 min, Java heap 8 GB | skipped |
| Verilator + C++ (Rocket, -O3, -j4) | ~15-30 min, ~4-8 GB | skipped |
| run of the default binary (~1 M cycles) | a few minutes | same |
Well inside the 355-min job limit; 16 GB swap is added. `JAVA_HEAP_SIZE` (env) can be lowered if sbt is killed.
CI order: build step (`run.sh --build-only`, 270 min) -> simulator cache saved -> run step (50 min, `SIM_TIMEOUT` 2700 s).
The Rocket workflow also triggers on `common/chipyard/**`: it is the cheap way to validate the shared Scala first.

## Checked offline vs not
Checked: script syntax, the run path with a fake simulator, `collect.pl` on its output, the DTS check, every class /
fragment / file named (rocket-chip `rocket/Configs.scala`, `HellaCache.scala`, `DCache.scala`, `RocketTile.scala` are
byte-identical at ece7b9a and in `src/`). **Not checked:** Scala compile, elaboration, Verilator build, the run and all
numbers. Expected for the default binary if everything works: committed loads / stores 110 361 / 30 177 (= golden),
about 723 8xx instructions up to the tohost store, `uncached_loads` = the 374 LSR polls, `lines_fetched` near the
54 distinct lines of ways 1 / 4 (CoreMark fits in 64 KB: cold misses only; a blocking cache fetches each line once).

## Likely first CI failures
1. Scala compile error in `../common/chipyard/scala/SameBinaryMonitors.scala` (nothing could be compiled here).
2. `WithoutVM` side effects at elaboration (e.g. a fragment that expects VM), or the stub address overlapping a device.
3. Spike library build or a missing apt package.
4. At run time: the default binary touching another CVA6-specific address (it would show as a hang or
   `*** FAILED ***`), or fesvr not finding `fromhost`.

`src/` = the repository's tracked files at 052ab7b, without `.git`. Get the same tree again:
`git clone https://github.com/chipsalliance/rocket-chip && git -C rocket-chip checkout 052ab7b5bfc43d21022399bdb3561874286a3eaa`.
