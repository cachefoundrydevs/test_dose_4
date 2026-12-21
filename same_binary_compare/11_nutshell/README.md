# Way 11: NutShell (UCAS OSCPU), the ELF on the full in-order RV64 core with its L1 caches

**Status (2026-12-17): config, scripts and CI written and checked offline; not built, not run yet.** First run:
workflow `ci/nutshell_same_binary.yml` (standalone, result branch `results-nutshell`); job snippet
`config/ci_job_way11.yml` for `../ci/same_binary_compare.yml` (not wired in). Not yet in `../run_all.sh`.

| item | value |
|---|---|
| upstream | https://github.com/OSCPU/NutShell (reference copy in `src/`) |
| commit (`src/` and simulated) | `aa012afae711e2a496c13a17f49eaba380715a37` (default branch head on 2026-12-16; upstream CI green on it) |
| difftest (submodule, NOT in `src/`) | OpenXiangShan/difftest `29e80f8525735d1cb77f30fd2a3ea5eff3e6528c` (the gitlink of aa012af; no submodules of its own) |
| licence | Mulan PSL v2 (`src/LICENSE`) |
| D-cache source | `src/src/main/scala/nutcore/mem/Cache.scala` (3-stage pipeline s1 / s2 / s3, blocking: one miss at a time in s3) |
| language / build | Chisel 7.11.0, Scala 2.13.14, mill 0.12.17 (`src/.mill-version`), firtool from Chisel's resolver |
| L1D shape | **64 KB / 4-way / 64 B** (256 sets), write-back, write-allocate, random victim (LFSR) after invalid ways |
| simulator | difftest `emu` (Verilator), `--no-diff` (no NEMU reference library) |
| tool container | `ghcr.io/openxiangshan/xs-env@sha256:8cd1632fc1f4927e08cca25af0c2016c44cc6c453f2dfc22455f57c53192dd9d` (tag `ubuntu-24.04` on 2026-12-17; the container NutShell's own CI uses: GraalVM JDK 21, mill launcher 1.0.4 which fetches the `.mill-version` mill, Verilator v5.054 by its install script: expected, not verified for this digest) |
| files left out of `src/` | `fpga/boot/pynq/RV_BOOT.bin`, `ready-to-run/linux.bin` (> 5 MB, not needed; listed in `.skipped`) |

## How it runs
```
bash run.sh my.elf [--out DIR] [--config CLASS] [--home DIR] [--nutshell-dir DIR] [--emu PATH] [--setup]
               [--rebuild] [--max-cycles N] [--build-only] [--print-stamp]
```
1. **ELF**: `common/elf_tool.pl check` (entry 0x8000_0000 = NutShell's reset vector, segments inside its 2 GB AXI4RAM,
   `tohost`; RVC allowed) + `hash_binary.sh` + flat image from 0x8000_0000 (`elf_tool.pl image`; the image is loaded by
   the emu at RAM index 0 = 0x8000_0000).
2. **emu**: reused from `<home>/emu/<CONFIG>/` when its stamp matches; else built: fresh work copy of the NutShell tree
   (`--nutshell-dir`, e.g. a checkout with `submodules: recursive`, or `src/` + difftest cloned at the pin by
   `--setup`), `config/overlay.pl`, `make sim-verilog BOARD=sim CORE=inorder` (mill + Chisel), **`config/check_shape.pl`**
   (the analogue of way 8's DTS check), `make emu` (difftest + Verilator, `WITH_CHISELDB=0 WITH_CONSTANTIN=0`, `-j4`).
3. **Run**: `emu -i image.bin --no-diff -s 0 -b 0 -e 0 -C 20000000` (no `+plusargs`: the emu's getopt treats any unknown
   argument as "print help and exit 0"). The run ends at the first committed self-loop (below).
4. **Counts**: `SB key=value` lines -> `counts_raw.txt` -> `counts.txt` (`config/nutshell_counts.pl`).

`<home>` = `$SBC_NS_HOME` or `$HOME/sbc_nutshell`. Locally the easiest is the same container:
`docker run --rm -v $PWD:/w -w /w ghcr.io/openxiangshan/xs-env@sha256:8cd1632f... bash same_binary_compare/11_nutshell/run.sh coremark.elf --setup`.

## Configs (`config/nutshell.conf`)
| class | D-cache | note |
|---|---|---|
| **`SameBinaryNutShellConfig`** (default) | 64 KB / 4 / 64 B, 256 sets | the comparison shape |
| `NutShellDefaultDCacheConfig` | 32 KB / 4 / 64 B, 128 sets | upstream default size (untested) |

NutShell's `Cache`: line = XLEN bytes = 64 B, `Sets = totalSize * 1024 / 64 / ways`; the refill way choice
(`refillInvalidWaymask`) is written for exactly 4 ways, so only the size is a parameter. The dcache is physically
indexed (after the D-TLB), so 16 KB per way is legal (no 4 KB VIPT limit as on Rocket). Everything else is the
upstream default: I-cache 32 KB / 4 / 64 B, **L2 128 KB / 4 / 64 B with its next-line prefetcher (L2 only; the L1D has
none)**, VM hardware present (the M-mode program never enables it), CLINT / PLIC, AXI4RAM with 0 delay.

## The work-copy overlay (`config/overlay.pl`; `src/` is never changed)
Exact-anchor edits (each anchor must match exactly once, else nothing is written), all marked `same_binary_compare`:

| file (work copy) | change | why |
|---|---|---|
| `nutcore/NutCore.scala` | `AddressSpace.mmio` += (0x1000_0000, 4 KB) | the default binary prints through a 16550 at 0x1000_0000 and polls LSR; NutShell treats that address as DRAM (cached: the poll would never see "THR empty") |
| `nutcore/NutCore.scala` | in-order dcache `CacheConfig(ro = false, name = "dcache")` -> `samebinary.SameBinaryShape.dcacheConfig` (totalSize = KB, ways = 4) | the cache shape |
| `system/NutShell.scala` | MMIO crossbar region 3 = (0x1000_0000, 4 KB) -> `SameBinaryUart16550Stub` | without the route `SimpleBusCrossbar1toN` asserts "address decode error" |
| `nutcore/mem/Cache.scala` | `class Cache`, dcache instance only: one call `SameBinaryTaps.dcache(...)` | passive BoringUtils taps (request port, s2 -> s3 decision, s3 memory port, coherence port), same pattern as the file's own `"lsuMMIO"` / `perfCntCondM<cache>Hit` sources |
| `nutcore/backend/seq/WBU.scala` | one call `SameBinaryTaps.commit(valid && !exception, pc, instr)` | committed instructions (minstret rule) |
| `nutcore/backend/seq/EXU.scala` | difftest trap event: `hasTrap := nutcoretrap \|\| sbEnd`, `code := Mux(sbEnd, 0, src1)` | the monitor ends the run -> "HIT GOOD TRAP", emu exit 0 |
| `sim/NutShellSim.scala` | one `SameBinaryMonitor` | the counters and the SB lines |
| new `samebinary/SameBinary.scala`, `samebinary/SameBinaryShape.scala` | = `config/SameBinary.scala`; generated shape object | |

Checked here: the overlay applied to a scratch copy of `src/` gives exactly the 8 edits above (diff read), and a second
run on the same tree refuses (no double patching).

### How the run ends and how the UART is handled
- **End**: NutShell's own programs end with its `trap` instruction (0x6b); the CVA6 ELF ends with a store of 1 to
  `tohost`, a `nop` and `j .` (checked in the CVA6 CoreMark image of `../../trace_tb/data/coremark/cva6_80000000`:
  `sd` at 0x8000_7880, `nop`, `jal x0, 0` at 0x8000_7888; that image rebuilt from its `mem.txt` has sha256
  12b31438...5335 = **the default binary's loadable image**). The monitor ends the run at the **first committed
  self-loop** (a jump to itself, `jal x0, 0` = 0x0000006f or `c.j 0` = 0xa001, committed twice in a row). No runtime
  parameter is needed (the tohost address is not known to the hardware; the emu takes no plusargs).
- **Cycle cap**: difftest's `-C` compares with the trap event's cycle count, which the C++ side only receives at a
  trap, so it would not stop a hang. The monitor therefore also ends the run at `SameBinaryLimits.maxCycles`
  (20 000 000, in `config/SameBinary.scala`, part of the build stamp) with `end_reason=cycle_limit`, trap code 1
  ("HIT BAD TRAP") and all SB lines (FAIL, but the counts, `end_pc`, `last_store_addr` and `uart_chars` show where it
  hung). `-C` (= `MAX_CYCLES`) stays as a second line; the wall-clock `SIM_TIMEOUT` is the last.
- **tohost value**: the monitor records the address / data / byte mask of the last store sent to the D-cache and
  snapshots the committed counts at every committed store. `run.sh` compares the last store's address with the ELF's
  `tohost` and reads the low word from the data lanes: PASS needs address = tohost and value 1 (odd > 1 = FAIL with the
  exit code, even = FAIL "HTIF syscall").
- **UART**: `SameBinaryUart16550Stub` at 0x1000_0000 (registers 4 bytes apart, as CVA6's `uart.h` and the way 7 / 8 stub):
  LSR (+0x14) reads 0x60 always (one poll per character, as on CVA6), replicated on all 8 byte lanes so the LSU's lane
  select finds it; THR (+0x00) writes print the character (`printf("%c")`, DLAB from LCR +0x0c respected); everything
  else reads 0. These accesses are uncached (MMIO) and counted apart (`uncached_loads` / `uncached_stores`).

## Counters -> counts.txt
| key | source |
|---|---|
| `committed_instr` / `_loads` / `_stores` (+ `committed_amos`) | WBU commits (`valid && !exception`, the minstret rule), opcode decode incl. RVC forms (LR = load, SC = store, AMOs apart), **snapshot at the last committed store** (= tohost store); `retired_instr_total` = to the end |
| `loads_seen` / `stores_seen` | cacheable read / write requests accepted at the dcache request port (core LSU; page walks would also pass here, none in M-mode) |
| `uncached_loads` / `uncached_stores` | requests to `AddressSpace.isMMIO` addresses at the same port (UART LSR polls / THR writes) |
| `wrongpath_loads` | (cacheable + uncached reads seen) - committed loads (measured, not assumed 0) |
| `lines_fetched` | `readBurst` requests of s3 to the L2 (one 64-byte line each) |
| `load_misses` / `store_misses` | the same, split by the request held in s3 (blocking: exactly one) |
| `merged`, `prefetch_fills` | 0 (blocking L1D, no L1 prefetcher) |
| `load_hits` / `store_hits`, `hit_pct_own` | requests seen minus fills (basis = cacheable requests at the port) |
| `fill_check`, `lookup_check` | s2 misses = readBurst = readLast responses; s2 lookups = requests seen |
| `writebacks` | `writeLast` requests (dirty victims) |
| `dc_probes` / `dc_probe_hits` | coherence probes from the I-cache CoherenceManager (one per I-cache miss), apart |
| `uart_chars` | THR writes of the stub |
| `cycles` | cycles from reset release to the commit of the last store; `program_cycles` from the first commit |
| `trace_exceptions`, `end_reason` | WBU commits with exception = 1 (traps taken: expected 0 for CoreMark; a CSR or instruction NutShell lacks shows here); self_loop / cycle_limit |

`verdict.txt`: `PASS 11_nutshell (64 KB / 4 / 64 B): tohost = 1 (exit code 0); N instructions up to the tohost store at
cycle C`; FAIL on no end (cycle limit, abort, assertion), timeout, a last store that is not tohost, a tohost value other
than 1, a non-zero emu exit or a build / shape-check failure; RAN when tohost = 1 but counters are missing or tohost is
not 8-byte aligned.

## CI (GitHub ubuntu-24.04 + xs-env container, estimates, not measured)
| step | first run | with the emu cache |
|---|---|---|
| container pull (xs-env, several GB) | ~2-5 min | same |
| mill 0.12.17 + Scala / Chisel / firtool downloads, Scala compile | ~5-10 min | skipped |
| elaboration + firtool (NutShell is small) | ~1-3 min | skipped |
| Verilator + C++ (-O3, -j4) | ~5-15 min, ~2-4 GB | skipped |
| run of the default binary (~1-2 M cycles expected for an in-order core) | ~1-3 min | same |
About 20-35 min first, ~10 min with the cache; memory well under the 16 GB of the runner (16 GB swap added when the
container allows it). Upstream's own CI on aa012af (same container, larger runner) did `make clean; make emu` plus a
microbench run in 61 s. CI order as ways 7 / 8: build step (`run.sh --build-only`, 150 min) -> emu cache saved -> run
step (60 min, `SIM_TIMEOUT` 3000 s).

## Checked offline vs not
Checked here: `bash -n` / `perl -c` of every script; LF endings, no tabs in the YAML, no `${{ }}` inside a YAML flow
mapping; the overlay on a scratch copy of `src/` (all 8 anchors exactly once, diff read); `run.sh` end to end with a
fake emu printing SB lines (PASS, wrong tohost value, store to another address, no end, 32-bit tohost store, monitor cycle cap) and
`collect.pl` on its output; `--print-stamp`, `--build-only` without tools (clean FAIL); every file / class / make
target named exists at the pins (NutShell `Makefile` sim-verilog / emu, `NutShellSim.scala`, `NutCore.scala`,
`Cache.scala`, `WBU.scala`, `EXU.scala`, `AXI4Slave.scala`, `SimpleBus.scala`; difftest `Makefile`, `emu.mk`,
`verilator.mk` (+define+PRINTF_COND=1), `args.cpp` (`--no-diff`, `-i`, `-C`, `-s`, `-b`, `-e`), `emu.cpp` /
`difftest.h` (trap code 0 = GOOD TRAP)); the CSRs of the CVA6 CoreMark image (mtvec, mepc, mstatus, mcycle, minstret,
mhartid, mret; read from the default image) exist in NutShell's CSR file; `--no-diff` creates no reference proxy and no
golden memory (difftest.cpp `difftest_init(enabled = false)`; `REF_HOME` / `NEMU_HOME` are only read when the
reference library is loaded at run time), as way 4 already used it with the same emu flow.
**Not checked:** Scala compile (nothing could be compiled here), elaboration, the shape check on real RTL, the
Verilator build, the run and all numbers; the container's real Verilator / mill versions; the CI YAML on GitHub.
Expected for the default binary if everything works: committed loads / stores 110 361 / 30 177 (= golden),
723 827 instructions up to the tohost store, `uncached_loads` = 374 LSR polls, `lines_fetched` near the 54 distinct
lines of ways 1 / 4 (CoreMark fits: cold misses only; a blocking cache fetches each line once).

## Likely first CI failures
1. Scala compile errors in `SameBinary.scala` or the hooks (e.g. a BoringUtils signature detail in Chisel 7.11, a
   width mismatch between a tap and its sink, reading a child port).
2. firtool / BoringUtils wiring of the new sources ("sbEnd", "sbUartChars", the taps), or dedup of the dcache / icache.
3. The shape check: the `SB_SHAPE` line not reaching `build_verilog.log` (mill output buffering) or the overlay modules
   renamed by firtool (`module_..._MISSING`).
4. At run time: the UART stub lane / offset wrong (a hang in the LSR poll -> `end_reason=cycle_limit`, `uart_chars=0`),
   a trap the CVA6 program does not expect (`trace_exceptions` > 0, committed counts off golden), or the program
   touching another CVA6-specific address.
5. Container: the digest garbage-collected on ghcr (use the `xs_env_image` input with the tag), or `swapon` refused.

`src/` = the repository's tracked files at aa012af, without `.git` and without the difftest submodule. Get the same
tree again: `git clone https://github.com/OSCPU/NutShell && git -C NutShell checkout aa012afae711e2a496c13a17f49eaba380715a37`
(then `git submodule update --init --recursive` for difftest 29e80f8).
