# Way 10: NaxRiscv (SpinalHDL), the ELF on the full out-of-order RV64 core

**Status (2026-12-17): config, scripts and CI written and checked offline; not built, not run yet.** First run:
workflow `ci/naxriscv_same_binary.yml` (standalone, result branch `results-naxriscv`); job snippet
`config/ci_job_way10.yml` for `../ci/same_binary_compare.yml` (not wired in). Not yet in `../run_all.sh`.
This machine has no Java, sbt, Verilator, C++ compiler or RISC-V tools: nothing here has been compiled.

| item | value |
|---|---|
| upstream | https://github.com/SpinalHDL/NaxRiscv (reference copy in `src/`, never changed) |
| commit | `9f452d50560d02fb391bc8039f5453c54e0911af` (default branch head on 2026-12-16; commit date 2026-01-23) = the simulated commit |
| licence | MIT (`src/LICENSES/`) |
| D-cache source | `src/src/main/scala/naxriscv/lsu/DataCache.scala` (+ `DataCachePlugin.scala`) |
| language | SpinalHDL (Scala) -> Verilog |
| L1D shape | **64 KB / 4-way / 64 B** (256 sets, 2 refill slots, 2 writeback slots, write-back, write-allocate, PLRU) |
| core | Gen64 options: RV64IMA + S/U, MMU present (program in M-mode), 2-decode / 2-commit, Lsu2, no RVC, no FPU |
| simulator | NaxRiscv's own Verilator testbench (`src/test/cpp/naxriscv`), Verilator **4.228**, lock-step with SpinalHDL's Spike fork |
| files left out of `src/` | the four git submodules (`ext/*`), fetched at their pinned commits when building (below) |

## How it runs
```
bash run.sh my.elf [--setup] [--config CLASS] [--out DIR] [--home DIR] [--nax-dir DIR] [--tools DIR] [--sim-dir DIR]
               [--rebuild] [--max-cycles N] [--build-only] [--no-lockstep]
```
1. **ELF**: `common/elf_tool.pl check` (entry 0x8000_0000 = NaxRiscv's reset vector, segments inside 256 MB, `tohost`,
   **no compressed instructions**: the core is generated without RVC) + `hash_binary.sh`; flat image (`elf_tool.pl image`).
2. **Simulator**: reused from `<home>/sim/<CONFIG>/VNaxRiscv` when its stamp matches; else built. `--setup` creates
   what is missing: `config/setup_tools.sh` (Verilator 4.228, Spike fork + `package.so`, ELFIO, sbt launcher) and
   `config/setup_naxriscv.sh` (clone at 9f452d5 + `ext/SpinalHDL`, `ext/rvls` at their pins). Then
   `config/build_sim.sh`: copies `config/SameBinaryNax.scala` into the work copy, runs
   `sbt "runMain naxriscv.sbc.SameBinaryGen64 --dcache-bytes 65536 --dcache-ways 4"`, **checks the generated shape**
   (`nax.h` values written from the generated DataCache parameters, the generator's `SBC_SHAPE` line, every probe name in
   `NaxRiscv.v`), copies the testbench, applies `config/overlay.pl` to the copy, runs the upstream
   `make compile TRACE=no`, checks `ldd`.
3. **Run**: `VNaxRiscv --load-bin=image.bin,80000000 --seed=1 --timeout=2*MAX_CYCLES --no-stdin` with
   `SBC_TOHOST=<tohost>`. The image (exactly the hashed bytes) goes into the core's memory and Spike's. Every commit is
   checked against Spike (PC, integer / CSR writes). End: the first commit after which `tohost` is non-zero (read from
   Spike's memory), then 2000 drain cycles (the store leaves the store queue, its miss is counted), then `SUCCESS`.
4. **Counts**: `SB key=value` lines printed at the end -> `counts_raw.txt` -> `counts.txt` (`config/nax_counts.pl`).

`<home>` = `$SBC_NAX_HOME` or `$HOME/sbc_naxriscv`: `tools/` (~0.5 GB), `naxriscv/` (work copy ~0.4 GB), `sim/<CONFIG>/`
(VNaxRiscv + nax.h + NaxRiscv.v.gz + logs, ~50 MB). Plus sbt's caches in `~/.sbt`, `~/.cache/coursier` (~0.5 GB).

### Key decisions
| question | decision |
|---|---|
| upstream files | never edited: our generator / probes are a NEW Scala file in the work copy; the testbench is patched in a COPY (`overlay.pl`, every anchor must match exactly once) |
| cache shape | `SameBinaryGen64` = Gen64's first block (no `NaxRiscvSynt.v`) + `case p: DataCachePlugin => p.cacheSize = 65536; p.wayCount = 4` (the mutation `platform/asic/NaxAsicGen.scala` does). `lineSize` stays 64 |
| 16 KB per way > 4 KB page | the D-cache indexes with the pre-translation address; fine here because the program runs in bare M-mode (no translation); no upstream `require` forbids it (checked: DataCache, DataCachePlugin, Lsu2Plugin, MmuPlugin) |
| how the ELF is loaded | `--load-bin` of the `elf_tool.pl` image at 0x8000_0000 (not `--load-elf`, so the hashed bytes are what runs) |
| RAM contents | the testbench fills fresh memory with 0xFF; CVA6's `crt.S` never clears `.bss`. `overlay.pl` makes it 0x00 (same `Memory` class for core and Spike) |
| UART | CVA6 CoreMark prints through a 16550 at 0x1000_0000 and polls LSR (+0x14) before each character. THR (+0x00) is already the testbench's PUTC; `overlay.pl` adds LSR reads = 0x60. Without it the LSR read is a bus error -> trap -> `tohost_exit(1337)` |
| end of test | first commit after which Spike's `tohost` != 0 (counts snapshot there), + DRAIN_CYCLES; the D-cache store-port write to `tohost` is captured too (value cross-check) |
| lock-step | kept on (upstream default): a free correctness check of every committed instruction. `minstret` reads are synced like upstream's `mcycle` (CVA6's crt reads both). `--no-lockstep` = fallback (end on the store-port write) |
| memory model | the testbench's own `DataCached` (1-cycle latency + seeded random stalls); there is no L2: lines fetched = reads on the D-cache memory bus |
| Verilator | 4.228 = NaxRiscv's Makefile pin; `main.cpp` uses `top->NaxRiscv` (4.x layout). Built with g++-12 (2022 Verilator, avoid gcc-13 header changes); `TOOL_CXX=g++` to change |
| Java / sbt | JDK 11 (Makefile pin 11.0.15, upstream CI temurin 11); sbt launcher 1.7.1 (Makefile pin) running sbt 1.6.0 (`project/build.properties`); Scala 2.12.18; SpinalHDL compiled from `ext/SpinalHDL` (version `dev`) |

## Configs (`config/naxriscv.conf`)
| config | D-cache | note |
|---|---|---|
| **`SameBinaryNax64`** (default) | 64 KB / 4 / 64 B, 256 sets | the comparison shape |
| `SameBinaryNax64Default` | 16 KB / 4 / 64 B, 64 sets | Gen64's published shape (untested) |
Everything else is Gen64 default: I-cache 16 KB / 4 ways, LQ / SQ 16, ROB 64, 2 ALUs, BTB 512, GShare 4 KB,
prefetcher off (Lsu2Plugin builds `PrefetchPredictor` with `slotCount = 0` = the dummy predictor).

## Counters -> counts.txt
Probes (`config/SameBinaryNax.scala`, plugin `SameBinaryProbePlugin`): fixed-name, `verilator public` copies of D-cache
signals in the NaxRiscv top module (pattern: `misc/PerfCsrPlugin.scala`, `.pull()` from inside the DataCache). The
testbench counts them once per cycle; nothing drives back into the core.

| key | source |
|---|---|
| `committed_instr` / `_loads` / `_stores` (+ `committed_amos`, `_lr`, `_sc`) | commit loop (`commit_mask`), instruction of the ROB entry decoded from the whitebox (opcodes 0x03 / 0x07 load, 0x23 / 0x27 store, 0x2F: LR load, SC store, rest AMO), PC in 0x8000_0000 + 256 MB, **up to and including the tohost commit**; `retired_instr_total` = all to the end |
| `lines_fetched` | `DataCachePlugin_mem_read_cmd` fires (one per 64-byte line); `fill_check` compares with refill pushes and read beats / 8 |
| `load_misses` / `store_misses` | refill slots taken (`refill.push.valid`), split by `refill.push.unique`: 0 = load pipeline, 1 = store pipeline (DataCache.scala: load `unique := NEED_UNIQUE`, store `unique := True`). LR / AMO loads ask unique: they would count as store misses (no atomics in the default binary) |
| `prefetch_fills` | 0 when no store-port command carries `prefetch` (expected); else n/c |
| `merged` | n/c: an access to a line already in refill redoes and waits for that refill slot (nothing fetched); not counted apart (inside `dc_load_redo` / `dc_store_redo`) |
| `loads_seen` | D-cache load-port command fires (LSU loads incl. redo re-sends and wrong path; MMU walks: none in M-mode) |
| `stores_seen` | store-port command fires without IO / prefetch / flush (store queue writebacks after commit, incl. redo re-sends) |
| `wrongpath_loads` | n/c (`wrongpath_note` gives loads_seen - committed = re-sends + wrong path) |
| `uncached_loads` / `uncached_stores` | `LsuPlugin_peripheralBus` reads / writes (16550 LSR polls / THR writes); `dc_uart_chars` = THR writes |
| `loadpipe_hits` / `_misses` | load responses without / with redo |
| `load_hits`, `store_hits`, `hit_pct_own` | basis = committed loads / stores; miss = a refill slot taken by that pipeline |
| `writebacks` | writeback slots taken; `writeback_lines_on_bus` from the write beats |
| `cycles` | core cycles from reset release to the tohost commit (no boot ROM: the program starts at cycle ~1); `program_cycles` from the first program commit |
| `dc_*`, `dc_*_at_end` | all raw counts after the drain, and at the tohost commit |

`verdict.txt`: `PASS 10_naxriscv (64 KB / 4 / 64 B): tohost = 1 (exit code 0), lock-step with Spike clean; N instructions ...`
= `SUCCESS` printed, end on tohost, tohost low word 1, the store seen on the D-cache port with low word 1, counters present.
RAN = tohost 1 but the store-port write not seen / counters missing. FAIL = lock-step mismatch (`*** ... DUT= REF= ***`),
`NO PROGRESS`, simulation timeout, wall-clock timeout, crash, odd tohost > 1, even tohost (HTIF syscall), build or shape
check failure. The simulator's exit code is always 0 upstream (`cleanup()`), so it is never used for the verdict.

## Pins (looked up 2026-12-17)
| what | pin | note |
|---|---|---|
| NaxRiscv | `9f452d50560d02fb391bc8039f5453c54e0911af` | = `src/` |
| ext/SpinalHDL | `c362657003fa178350d6955055867e9ab363c44a` (2026-01-23) | compiled from source by sbt; its `cocotblib` submodule not fetched |
| ext/rvls | `db0e5acbc941e4bef416c151dc19c47574a80f3b` (2026-01-23) | only `bindings/jni` Scala sources (build.sbt); not built |
| ext/riscv-isa-sim | `5b37ab699f6176ea7f2d2b3187f75625eca7e511` (SpinalHDL fork, 2024-12-09) | built from a tarball into the tools prefix, linked by the testbench |
| ext/NaxSoftware | `865b8c1465cb24c78423d16fd6dd74d12f643bda` | NOT fetched (test programs) |
| Verilator | `v4.228` = `746c7ea8f786e1183f15c28727cbc0c44e9b556e` | NaxRiscv Makefile `VERILATOR_VERSION_NAX` |
| ELFIO | `d251da09a07dff40af0b63b8f6c8ae71d2d1938d` | Makefile `ELFIO_VERSION` (headers) |
| sbt launcher | 1.7.1, sha256 `8a183afd...3fe4` | Makefile `SBT_VERSION`; runs sbt 1.6.0 |
| Java | temurin 11 | Makefile `OPENJDK_VERSION` 11.0.15, upstream CI JDK 11 |
| C++ | g++-12 (Ubuntu 24.04 apt) | `TOOL_CXX` |
| apt | `libsdl2-dev libboost-regex-dev libboost-system-dev device-tree-compiler flex bison autoconf help2man libfl-dev zlib1g-dev` | testbench links `-lSDL2 -lboost_regex -lboost_system` |

## CI (GitHub ubuntu-24.04, estimates, not measured)
| step | first run | with caches |
|---|---|---|
| tools (Verilator 4.228 ~10-15 min, Spike fork ~5-10 min, ELFIO, sbt launcher) | ~20-25 min | restored (~1 min) |
| clone NaxRiscv + SpinalHDL + rvls | ~2-4 min | skipped when the simulator is cached |
| sbt: sbt 1.6.0 + dependencies, compile SpinalHDL (core, lib, sim, plugin) + NaxRiscv, generate | ~20-40 min, JVM heap 4 GB | skipped |
| Verilator (4.228) + C++ -O3, 4 jobs | ~15-40 min, ~4-8 GB | skipped |
| run of the default binary (~0.5-0.7 M cycles, Spike lock-step) | ~1-5 min (guess: 20-100 kHz) | same |
About 1-2 h for a first run, well inside the 355-min job limit; 16 GB swap is added. CI order: build step
(`run.sh --build-only --setup`, 270 min) -> simulator cache saved -> run step (50 min, `SIM_TIMEOUT` 2700 s). Both
caches use fixed absolute paths (`/home/runner/sbc_naxriscv`): the simulator links `tools/spike/build/package.so` by path.

## Checked offline (2026-12-17)
- `bash -n` of every script, `perl -c` of the perl scripts; LF endings and no tabs in every file; no `${{ }}` inside a
  `{ }` YAML flow mapping (YAML not parsed by a YAML parser: none installed here).
- `overlay.pl check` on copies of `src/.../main.cpp` and `memory.h`: all 7 anchors (1 in memory.h, 6 in main.cpp) match
  exactly once, diff reviewed; a second run on an already patched copy is refused.
- `run.sh` end to end with a FAKE simulator (a script printing `SUCCESS` + `SB` lines): ELF check, hash, image,
  arguments, environment, verdicts PASS / FAIL (lock-step mismatch) / FAIL (even tohost) / RAN (store not seen),
  `--no-lockstep`; `common/collect.pl` on its `counts.txt` gives the full table.
- Every upstream name used was read at the pinned commit: `Config.plugins` parameters and Gen64 options (Gen.scala),
  DataCachePlugin vars / `setup.dataCacheParameters`, DataCache `refill.push` (`unique`), `writeback.push`, `io.load` /
  `io.store` fields, PerfCsrPlugin's `.pull()` pattern, `Verilator.public` (SpinalHDL c362657 `Attribute.scala` +
  `SpinalTag.apply`), testbench signals (`DataCachePlugin_mem_*`, `LsuPlugin_peripheralBus_*`, `commit_mask`, whitebox
  `opCtx` / `robCtx`), options (`--load-bin`, `--seed`, `--timeout`, `--no-stdin`, `--spike-disabled`), makefile target
  `compile` and variables `NAXRISCV_GEN_FOLDER SPIKE TRACE THREAD_COUNT`, Spike fork API (`processor_t`, `cfg_t`,
  `last_inst`, `wide_counter_csr_t::unlogged_write` decrement, `CSR_MINSTRET` / `CSR_INSTRET` in encoding.h),
  submodule commits (GitHub API), sbt launcher sha256 (downloaded), SpinalHDL `exportJars` + version `dev`.
- Upstream facts: no RVC in Gen64 by default; `PrefetchPredictor` slotCount 0; IO range 0x1xxx_xxxx, memory = bit 31;
  NaxRiscv boots at 0x8000_0000; the testbench always exits 0; unknown peripheral reads answer a bus error.

## NOT verified (needs a first run)
- That `SameBinaryNax.scala` compiles (reflective access to `cache.refill.push.payload.unique`, `.pull()` of DataCache
  internals) and that SpinalHDL emits the probes with fixed names readable as `topInternal-><name>`.
- That 64 KB / 4 ways elaborates and simulates (only 16 KB is exercised upstream).
- That Verilator 4.228 builds with g++-12 on Ubuntu 24.04, the Spike fork builds, and the testbench compiles with the
  overlay (no C++ compiler here).
- That the CVA6 CoreMark runs in lock-step without a mismatch (CSR reads, `mstatus` FS/XS writes on a core without FPU,
  the 16550 polls) and that the tohost store reaches the store port within 2000 cycles.
- All numbers. Expected if it works: committed loads / stores 110 361 / 30 177 (= golden), ~723 819 instructions up to
  the tohost commit (CVA6's 723 827 includes the final loop), `uncached_loads` = 374 LSR polls, `lines_fetched` near
  the 54 distinct lines of ways 1 / 4 plus wrong-path lines (CoreMark fits in 64 KB: cold misses only).

## Likely first CI failures
1. sbt: compile error in `SameBinaryNax.scala` (an import, the reflective field access, `.pull()` on a Flow payload
   field) or a SpinalHDL elaboration error with 64 KB / 4 ways.
2. Verilator 4.228 or the Spike fork failing to build with g++-12 (try `TOOL_CXX=g++`), or a missing apt library.
3. C++ compile of the patched testbench: a probe not public / not named as expected (`shape_check.txt` lists them).
4. Lock-step `*** ... DUT= REF= ***` at a CSR read of CVA6's crt (then retry with `--no-lockstep` to separate it from
   the D-cache numbers), or `NO PROGRESS` / a trap loop at the first UART access.
5. RAN: tohost store not seen on the store port within the drain (raise `DRAIN_CYCLES`).

## Known gaps
- The memory behind the D-cache is the testbench's C++ model (no L2, 1-cycle latency, random stalls): cycles are not
  comparable with the other ways; line counts are.
- `merged` and wrong-path loads are not separable with these probes.
- 16550: only THR and LSR; `init_uart` (IER / FCR / LCR / MCR) would collide with the testbench's own registers
  (FCR = `PUT_HEX`, MCR = machine external interrupt). CoreMark does not call it.
- HTIF syscalls (printf through `fromhost`) are not served: such a program ends with FAIL.
- sbt's dependency caches are not saved in CI (only needed when the simulator is rebuilt).

## Inside
| path | what |
|---|---|
| `run.sh` | the entry (above) |
| `config/naxriscv.conf` | pins, limits, configs (`nax_config_info`) |
| `config/SameBinaryNax.scala` | `SameBinaryGen64` (generator) + `SameBinaryProbePlugin` (probes), copied into the work copy |
| `config/overlay.pl` | testbench edits on a copy (`patch`), offline test (`check`) |
| `config/setup_tools.sh` | Verilator 4.228, Spike fork + package.so, ELFIO, sbt launcher -> `<home>/tools` |
| `config/setup_naxriscv.sh` | clone + submodules at the pins -> `<home>/naxriscv`, `src_compare.txt` vs `src/` |
| `config/build_sim.sh` | generation, shape check, patched testbench, Verilator model -> `<home>/sim/<CONFIG>` |
| `config/nax_counts.pl` | `SB` lines -> counts.txt keys |
| `config/ci_job_way10.yml` | job snippet for `../ci/same_binary_compare.yml` (not wired in) |
| `ci/naxriscv_same_binary.yml` | standalone workflow, result branch `results-naxriscv` |
| `src/` | NaxRiscv 9f452d5 (reference copy, never changed) |
| `results/` | default output folder |

`src/` = the repository's tracked files at that commit, without `.git` and without the submodules. Get the same tree again:
`git clone https://github.com/SpinalHDL/NaxRiscv && git -C NaxRiscv checkout 9f452d50560d02fb391bc8039f5453c54e0911af`.
