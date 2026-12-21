# Way 7: SonicBOOM v3 (UC Berkeley), the ELF on the full out-of-order core in Chipyard

**Status (2026-12-18): runs, PASS.** GitHub run 50021731832 (workflow `ci/boom_same_binary.yml`, branch `results-boom` 39eb4ce): tohost = 1, 723 819 instructions to cycle 511 032, committed loads / stores 110 361 / 30 177 (= golden), 59 lines fetched (13 load + 46 store misses), image sha256 equal to the other ways. Job `way7` is now wired into `../ci/same_binary_compare.yml` (2026-12-18; not yet run inside the combined workflow). Not in `../run_all.sh` (a Chipyard build is a CI job).

| item | value |
|---|---|
| upstream | https://github.com/riscv-boom/riscv-boom (reference copy in `src/`) |
| `src/` commit | `53cf7ac2fff66e1e658fca1d40b783e6c45704ba` (default branch head on 2026-12-16) |
| simulated commit | **`ba03175e0a3cf5c0d5a7f14d385ac1c8998c4428`** = Chipyard 1.15.0's `generators/boom` (see below) |
| licence | BSD-3-Clause (`src/LICENSE`) |
| D-cache source | `src/src/main/scala/v3/lsu/dcache.scala` (BoomNonBlockingDCache), MSHRs in `v3/lsu/mshrs.scala` |
| language | Chisel (Scala) |
| L1D shape | **64 KB / 4-way / 64 B** (256 sets), non-blocking, 2 MSHRs (Medium BOOM default) |
| simulator | Chipyard 1.15.0 `sims/verilator` (TestHarness, SimDRAM + DRAMSim2, fesvr over TSI), Verilator 5.022 |
| files left out of `src/` | none |

## How it runs
```
bash run.sh my.elf [--setup] [--config CLASS] [--out DIR] [--home DIR] [--cy-dir DIR] [--tools DIR] [--sim-dir DIR]
               [--rebuild] [--max-cycles N]
```
Same engine as way 8 (`../common/chipyard/way_run.sh`, details in `../common/chipyard/README.md`): ELF check + hash;
simulator reused from `<home>/sim/<CONFIG>/` or built (`--setup`: tools + Chipyard work copy; then
`config/SameBinaryBoomConfigs.scala` + the shared monitors are installed, `make verilog`, **DTS check: 256 sets /
65536 bytes / 64 B lines**, Verilator build); run with `+loadmem=<elf>` until `tohost`; `SB` lines -> `counts.txt`.

## Config (`config/SameBinaryBoomConfigs.scala`, `config/boom.conf`)
| class | what | shape (checked in the DTS) |
|---|---|---|
| **`SameBinaryMediumBoomConfig`** (default) | Chipyard's `MediumBoomV3Config` (`boom.v3.common.WithNMediumBooms(1)` + `AbstractConfig`) + `WithBoomV3L1DShape(256, 4)` + measurement | 64 KB / 4 / 64 B, 2 MSHRs |
| `SameBinarySmallBoomConfig` | Small BOOM (1-wide), same L1D: **CI fallback** (smaller model, faster compile) | 64 KB / 4 / 64 B |
| `SameBinaryLargeBoomConfig` | Large BOOM (3-wide, 128-bit system bus, 4 MSHRs) | 64 KB / 4 / 64 B (untested) |
| `SameBinaryMediumBoom16WayConfig` | Medium, `WithBoomV3L1DShape(64, 16)` | 64 KB / 16 / 64 B (untested) |

`WithBoomV3L1DShape` is our own fragment (the rocket `WithL1DCacheSets` / `-Ways` fragments only match Rocket tiles):
it copies `nSets` / `nWays` into every `BoomTileAttachParams` dcache, the same form Chipyard's `TileFragments.scala`
uses. Medium BOOM upstream: `DCacheParams(rowBits = 64, nSets = 64, nWays = 4, nMSHRs = 2, nTLBWays = 8)` = 16 KB;
only sets and ways change. BOOM v3 = Chipyard's "performant, stable baseline" (v4 configs exist, not used).

### Cache shape: 256 sets with VM on
BOOM's LSU sends **physical** addresses to the D-cache (`lsu.scala`: `dmem_req.bits.addr := exe_tlb_paddr`), so more
than 4 KB per way creates no virtual-alias problem, and `lsu/dcache.scala` has no set-count `require` (the "nSets
2-64" note in `config-mixins.scala` is a comment of the CS152 configs; the hard `nSets <= 64` require is for the
I-cache). Not proven by a run: if elaboration or the run fails because of 256 sets, use
`SameBinaryMediumBoom16WayConfig` (4 KB per way).

### How `src/` relates to what is simulated
The generator uses Chipyard's `generators/boom` = ba03175. Our `src/` (53cf7ac) is 9 commits newer; one of them changes
**`lsu/mshrs.scala` functionally** (`req_pri_rdy_next`: an MSHR accepts a new primary miss a cycle earlier), the others
touch `tile.scala`, `core.scala`, `tlb.scala`. So the simulated MSHR is the version just before that change. To build
from 53cf7ac instead: `CY_BOOM_OVERRIDE=53cf7ac2fff66e1e658fca1d40b783e6c45704ba` (untested).

## Counters -> counts.txt
Same monitors and keys as way 8 (`../8_rocket/README.md`, "Counters"), with two differences:
- `merged` = **n/c**: BOOM merges secondary misses in its MSHRs inside the tile; the TileLink port shows only the line
  requests. Merged accesses therefore count as hits in `load_hits` / `store_hits` (basis = committed accesses).
- BOOM is out of order: wrong-path loads that miss DO reach the TileLink port, so `load_misses` / `lines_fetched` may
  include lines only a wrong path touched (as on CVA6 / C910); `committed_*` stay architectural (2 retire slots).

## CI (GitHub ubuntu-24.04, estimates, not measured)
| step | first run | with caches |
|---|---|---|
| tools (Verilator 5.022, Spike libs, firtool) | ~20-25 min | restored |
| Chipyard clone + minimal submodules | ~5-15 min | skipped when the simulator is cached |
| sbt assembly, generator, firtool (Medium BOOM) | ~25-45 min, Java heap 8 GB | skipped |
| Verilator + C++ (Medium BOOM, -O3, -j4) | **~60-150 min, 8-14 GB** (+16 GB swap) | skipped |
| run of the default binary (~0.6-1 M cycles, ~2-5 kHz) | ~5-20 min | same |

**Risk: the first Medium BOOM run may come close to the 355-min limit or run out of memory in the C++ compile.**
Fallbacks, in this order: (1) re-run: the tools cache from run 1 saves ~25 min; (2) workflow input `cxx_opt=-O1`
(compile much faster and smaller; the simulator runs slower, still minutes); (3) `JOBS=2` against OOM;
(4) `config=SameBinarySmallBoomConfig` (smaller model, same L1D shape and D-cache code; label says Small).
Once one build succeeds the simulator is cached (key = config + stamp), and later runs only run the ELF.
The CI build step (`run.sh --build-only`, 270 min) saves the simulator cache BEFORE the run step (50 min, `SIM_TIMEOUT`
2700 s), so a hanging first run cannot lose the build. The BOOM workflow does not trigger on `common/chipyard/**`:
validate shared changes on Rocket (way 8) first.

## Checked offline vs not
Checked: script syntax, the run path with a fake simulator, `collect.pl`, the DTS check; `BoomTileParams` /
`BoomTileAttachParams` fields, `WithNMediumBooms` / `WithNSmallBooms` / `WithNLargeBooms`, the BOOM trace port
(`trace = true` set by `chipyard.config.WithTraceIO`, valid = ROB arch commit) read at ba03175. **Not checked:**
Scala compile, elaboration with 256 sets, Verilator build time / memory, the run and all numbers.

## Likely first CI failures
1. Scala compile error (shared monitors file or `WithBoomV3L1DShape`).
2. Elaboration `requirement failed` caused by 256 sets (then: `SameBinaryMediumBoom16WayConfig`).
3. C++ compile killed (OOM) or the job hitting 355 min (fallbacks above).
4. At run time: a hang or `*** FAILED ***` from a CVA6-specific device access of the default binary.

`src/` = the repository's tracked files at 53cf7ac, without `.git`. Get the same tree again:
`git clone https://github.com/riscv-boom/riscv-boom && git -C riscv-boom checkout 53cf7ac2fff66e1e658fca1d40b783e6c45704ba`.
