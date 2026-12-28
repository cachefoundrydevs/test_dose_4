# cache_for_vivado: the NC-free cache (cache_v8_NC_unsupport) with the whole v6 / v7 test set, for Vivado xsim and Icarus (2026-12-21)

**What this folder is.** The test set of `cache_v6/cache_for_vivado` (whole-cache benches, test lists, run scripts with a full
failure dump), set up for the cache **without non-cacheable support** in `../rtl` (top `l1d_top`), its single-port wrapper
`../wrapper`, and `../L2_port_arbiter`. It follows the v6 folder layout and script names. The benches come from
`../../cache_v7_freeze/cache_for_vivado`, which already moved the v6 benches onto the four document-packet L2 ports
(588-bit request, 522-bit response, 65-bit snoop, 516-bit snoop answer) that this cache still has. One more script runs the
test material that already exists for this cache (`../trace_tb_nc_free`, `../sim_ci/public`), and `run_everything.sh` runs all of it with one command. A new bench, `tb_keep_bit`,
checks the Keep bit.

**Status (read this first).** This folder was assembled on a machine **without any simulator** (no Vivado, Icarus or
Verilator). **No test has been compiled or run from here.** What was checked without a simulator is in section 10. The
first run on the workstation is the real check. Expect a few fixes: script options, and the new `tb_keep_bit.v`.

Only this folder was written. `../rtl`, `../wrapper`, `../L2_port_arbiter`, `../trace_tb_nc_free`, `../sim_ci`, `../../cache_v8`,
`../../cache_v7_freeze` and `../../cache_v6` were only read.

## 1. What is under test

| Part | Where | How it is used |
|---|---|---|
| the cache, top `l1d_top` | `../rtl` (59 `.v` + 3 headers) | read in place, NOT copied (`filelists/rtl_nc_free.f`, section 3) |
| single-port wrapper `l1d_top_single_port` | `../wrapper/l1d_top_single_port.v` | under `test_tops/l1d_top_single_port_axi.v` (`-d L1D_SINGLE_PORT_TOP`) |
| L2 port arbiter, `l1d_top_single_l2` | `../L2_port_arbiter/` | compiled (in `test_side.f`); the benches here do not use it; the trace runs do (`single_l2`, section 9) |
| dummy L2 (`l2_doc_bank`: packet -> AXI bridge) and AXI merge | `../../cache_v8/dummy_l2`, `../../cache_v8/wrapper/l2_bank_axi_merge.v`, `l2_axi_id_retag.v` | read in place; the NC-free folder has no dummy L2 of its own. These files are identical to cache_v7_freeze's |

The `l1d_top` pins differ from cache_v8 / cache_v7_freeze in only 12 pins and 2 parameters:
`cpu_request_cacheable_0..3`, `l1_dcache_req_nc_b0..b3` and `l1_dcache_req_mask_b0..b3` are removed, and so are
`MSHR_NC_ENTRIES` and `HAS_NC`. The macros `L1D_MSHR_NC_ENTRIES` and `L1D_HAS_NC` are gone from `l1d_defines.vh`. The packets
are unchanged.

## 2. Folder layout

| Path | Content |
|---|---|
| `test_tops/` | the four v6 test tops, NC-free copies of `cache_v7_freeze/cache_for_vivado/test_tops`: `l1d_top_axi_ports` (4 CPU ports), `l1d_top_axi` (1 port on top of it), `l1d_top_single_port_axi` (`../wrapper/l1d_top_single_port`), `l1d_top_soc` (old SoC pin names on `l1d_top_axi`, unchanged) |
| `tb/common/` | `axi_mem_model.v`, `snoop_gen.v`, `tb_l2_doc_hub.v` + `tb_l2_doc_adapter.v` (the four dummy L2 banks + merge behind the old AXI / snoop pins), `tb_*_common.vh`, `tb_top_select.vh`, `dump_vcd.v` (failure re-run only). Copied unchanged from cache_v7_freeze |
| `tb/tests/` | 37 benches: 35 from cache_v7_freeze (= the v6 benches; 12 adapted, section 7) and the new `tb_keep_bit.v` and `tb_evict.v` (section 6b) |
| `filelists/` | `rtl_nc_free.f` (the cache), `test_side.f` (dummy L2, merge, wrapper, arbiter, test tops, models) |
| `sim/` | test lists `tests_quick.txt`, `tests_all.txt`, `tests_long.txt`, `tests_spec.txt`, `tests_hard.txt`; run lists `v8_trace_runs.list`, `v8_equiv_runs.list` for `run_v8_suites.sh` |
| `scripts/` | run scripts (section 8) and `check_test_side.pl` (static check, section 10) |
| `sim_out/`, `sim_out_icarus/`, `sim_runs/`, `sim_reports/`, `sim_v8_suites/`, `debug_runs/` | made by a run (git-ignored) |

Every file here has LF line endings, and `.gitattributes` keeps them LF (`*.sh *.pl *.f *.txt *.list *.tcl *.v *.vh *.sv *.md`).
CRLF in a script breaks bash on Linux.

## 3. File lists: read in place, never stale

`filelists/rtl_nc_free.f` lists `${NCF}/rtl/...` and `test_side.f` lists `${V8}/...` and `${NCF}/...`. `scripts/make_filelist.sh`
replaces the variables (defaults: `NCF=..`, `V8=../../cache_v8`; set them in the environment to test another copy). It writes
`sim/files_sim.f` (or `--out FILE`), and it **stops** in either of these cases:
- a listed file or include folder is missing;
- `rtl_nc_free.f` does not name exactly the Verilog files of `${NCF}/rtl/files.f`, in the same order.

So the RTL is never copied, and a file added to or removed from the cache is noticed at the next run. Compile order is the order
of `../rtl/files.f`: include folder `rtl/include` first (`l1d_defines.vh`, `l1d_encodings.vh`, `l1d_fields.vh` are pulled in by
`` `include ``), then leaf modules, then their users, `l1d_top` last. The test side follows. To regenerate the cache list after a
change of `../rtl/files.f`:
```
( sed -n '1,4p' filelists/rtl_nc_free.f; echo '-i ${NCF}/rtl/include'
  tr -d '\r' < ../rtl/files.f | sed -e 's#//.*##' -e 's/^[[:space:]]*//;s/[[:space:]]*$//' | grep -E '^rtl/.+\.v$' | sed 's#^#${NCF}/#' ) > /tmp/f && mv /tmp/f filelists/rtl_nc_free.f
```

## 4. Quick start (Linux workstation)

```
cd src_development/cache_v8_NC_unsupport/cache_for_vivado
source /path/to/Vivado/settings64.sh                        # or: export VIVADO_SETTINGS=/path/to/settings64.sh
perl scripts/check_test_side.pl                             # static check, seconds (needs ../../cache_v7/scripts)
bash scripts/run_vivado_sim.sh                              # sim/tests_quick.txt in xsim
bash scripts/run_vivado_sim.sh "tb_keep_bit"                # one test line (quote it)
bash scripts/run_vivado_sim.sh file sim/tests_all.txt       # the complete list (72 lines)
bash scripts/run_icarus_sim.sh file sim/tests_quick.txt     # Icarus instead of xsim
bash scripts/sim_all.sh xsim sim/tests_all.txt              # one-liner: results + failure bundle in sim_reports/
bash scripts/run_vivado_16.sh sim/tests_spec.txt            # 16 at a time (JOBS=n)
bash scripts/run_v8_suites.sh xsim trace                    # the CoreMark trace runs of ../trace_tb_nc_free (section 9)
bash scripts/run_v8_suites.sh icarus trace equiv            # trace runs + the 11 old-vs-new equivalence runs (Icarus)
bash scripts/run_everything.sh xsim                         # ALL of it in a row (section 9), one summary
```
How a test runs:
- **xsim:** `xvlog` (every list file, then the bench; `-sv` for `.sv`), then `xelab -debug off -timescale 1ns/1ps <test>`, then `xsim snap -runall`.
- **Icarus:** `iverilog -g2012 -s <test>`, then `vvp -n`.

Each test gets its own folder. `JOBS` (default 16 for xsim, all CPUs for Icarus) sets how many tests run at the same time.
`TIMEOUT` (default 14400 s) is the limit per test.

## 5. Test lists (`sim/`)

A line is `<test module> [-d NAME[=VALUE]]...`. The bench is `tb/tests/<test module>.v` (or `.sv`), and `-d` becomes a define.

| List | Lines | Use |
|---|---|---|
| `tests_quick.txt` | 26 | first run: one or two short tests of every family, plus `tb_keep_bit` and `tb_evict` (both test tops) |
| `tests_all.txt` | 72 | the cache_v6 CI list as ported by cache_v7_freeze, without the 5 compat-wrapper lines, plus 2 `tb_keep_bit` and 2 `tb_evict` lines |
| `tests_long.txt` | 6 | the long random runs (6000 to 10000 operations): hours on xsim |
| `tests_spec.txt` | 97 | the spec cases, one per line (the 100 of v6 without TC58..TC60, which are NC cases) |
| `tests_hard.txt` | 204 | hard corner cases TC101 - TC304 (section 5b), needs the v9 RTL signal names |
| `v8_trace_runs.list`, `v8_equiv_runs.list` | 4 (+2 commented), 11 | NOT test lists: run lists of `run_v8_suites.sh` (section 9) |

The benches keep their lines unchanged. The NC share of the random benches is set to 0 inside the bench, so `SEED=` lines still
work, but their random streams differ from v7 wherever an NC draw used to change the choice.

## 5b. The 204 hard cases (`tb_hard_*`, TC101 - TC304)

| Bench | Cases | Aim |
|---|---|---|
| `tb_hard_evict` | 101 - 120 | victim cache full, swaps and write-backs with stalled memory channels |
| `tb_hard_snoop` | 121 - 140 | snoops swept over stores, AMOs, swaps, refills, write-backs, flush, clean |
| `tb_hard_order` | 141 - 160 | held ports, response FIFO limits, tracker order, late stop, starvation |
| `tb_hard_lrsc` | 161 - 180 | LR/SC against evictions, snoops, other atomics, maintenance |
| `tb_hard_amo` | 181 - 200 | AMO corner values, AMOs in pipeline races |
| `tb_hard_vpu` | 201 - 220 | whole-line loads / stores, both vector-store slots busy |
| `tb_hard_maint` | 221 - 240 | flush, clean, reset at bad moments |
| `tb_hard_ecc` | 241 - 260 | flipped SRAM bits: hits, evict, flush, clean, snoop, wrong tag bits |
| `tb_hard_buserr` | 261 - 280 | L2 answers with an error |
| `tb_hard_storm` | 281 - 300 | long random mixes |
| `tb_hard_ports` | 301 - 304 | one port takes no answers: hits and miss answers of the other ports of its bank go on |

The shared part is `tb/common/tb_hard_common.vh`. On top of the data check of the other benches it looks into the arrays when the
cache is quiet (no line twice, clean copies equal memory, no miss entry / tracker seat / vector-store slot left in use) and reports
an answer that is pushed into a full response FIFO. Fast run: `bash scripts/run_hard.sh` (each bench is compiled once), for example
`bash scripts/run_hard.sh ecc` or `bash scripts/run_hard.sh snoop -- 121 125`. A line of `tests_hard.txt` also works with the usual
run scripts, but then every case is compiled again.

## 6. The Keep bit (packet bit [0]) and `tb_keep_bit`

Bit [0] of the 588-bit request packet (`../README.md`, "Keep bit"; `../rtl/l2/l1d_l2_port.v` header):

| Request | RW [523] | PD [1] | bit [0] |
|---|---|---|---|
| Read (load miss, prefetch) | 0 | 0 | RU = 0 |
| ReadUnique (store miss, LR, SC, AMO) | 0 | 0 | RU = 1 |
| write-back, clean walk (`clean_request`): line stays in L1D | 1 | 1 | Keep = 1 |
| write-back, flush / eviction / victim-cache drain: line leaves | 1 | 1 | Keep = 0 |
| evict of a clean line (`REPORT_CLEAN_EVICT` = 1, default): line leaves | 1 | 0 | 0 |

**Before this folder, no test checked bit [0].** The equivalence bench masks it on writes, because cache_v8 always sent 0
there. `tb/tests/tb_keep_bit.v` (plain Verilog, new) checks it. It is built on `tb/common/tb_dir_common.vh` (the kit of
`tb_l1d_atomic`: the single-port test top, a 4-set x 2-way cache with 2 victim slots, the hub with the cache_v8 dummy L2 banks,
the AXI memory). It logs every packet taken (valid && ready) on the four request ports, **at the test top's own buses**:
- `dut.u_ports.{l1_dcache_req_valid_bus, s0_dcache_req_ready_bus, l1_dcache_req_bus}` with `l1d_top_axi`;
- `dut.{...}` with `-d L1D_SINGLE_PORT_TOP`.

No probe inside the RTL is used, except what `tb_dir_common.vh` already reads.

| Step | Stimulus | Checked |
|---|---|---|
| T1 | load miss | read packet of the line, bit [0] = 0 |
| T2 | store miss | read packet of the line, bit [0] = 1 (ReadUnique) |
| T3 | store miss to a 2nd line, then `clean_request` pulse, wait `clean_complete` | write-backs of both dirty lines with PD = 1, Keep = 1; no Keep = 0 write-back in the clean window; memory holds the value; line still valid |
| T4 | store to the same line again, then `flush_request` | write-back PD = 1, Keep = 0; no Keep = 1 write-back in the flush window; memory updated; line invalid |
| T5 | stores to 8 lines of one set (2 ways + 2 victim slots) | at least one eviction write-back, every write-back PD = 1, Keep = 0; all 8 values read back |
| always | every packet | the line's bank `address[7:6]` = the port that carried it; a read has PD 0; an evict (RW 1, PD 0) has Keep 0 and appears only with `REPORT_CLEAN_EVICT` = 1 (evict adaptation, was "PD = RW") |

Evict adaptation (2026-12-21): the Keep / PD checks of T3 .. T5 look at write-backs (PD = 1) only; an evict is accepted
everywhere (in T4 the flush also evicts the clean lines of T1 and T3).

## 6b. The clean evict (RW 1, PD 0) and `tb_evict`

`../README.md`, "Clean evict": with `REPORT_CLEAN_EVICT` = 1 (default) every clean line L1D gives up is reported with an
evict packet (document rule 11). The dummy L2 turns it into an AXI write of the unchanged (clean) line, so the evict
carries the line, not zeros (a deviation from the document). New bench `tb/tests/tb_evict.v` (plain Verilog, same kit and
same packet monitor as `tb_keep_bit`; both test tops):

| Step | Stimulus | Checked |
|---|---|---|
| A | 5 clean lines into one set (2 ways + 2 victim slots + 1) | at least one evict (RW 1, PD 0, Keep 0) of one of them, the evicted line absent from L1D, no write-back |
| B | load a line, `flush_request` | exactly one evict of it, no write-back, line gone |
| C | load a line, `clean_request` (fence.i) | no packet at all for that line, no write-back, line still valid |
| D | 3 clean lines into one set (one goes to a victim slot, checked VALID clean), `flush_request` | each of the 3 evicted exactly once (the victim-cache one by the drain), none written back, all gone |
| E | after A .. D | memory of every line unchanged (`mem64` = initial pattern) and every line reads back right through the cache |
| F | store to a line, `flush_request` | exactly one write-back PD 1 Keep 0 with the stored value in memory, no evict of it, every victim cache empty |
| always | every packet / cycle | bank = port; a read has PD 0; an evict has Keep 0; in every bank the offered victim-cache slot (`wb_active`) is WBPEND |

With `-d L1D_REPORT_CLEAN_EVICT=0` the same bench checks the cache_v8 behaviour (no evict at all). Not compiled or run here.

Benches adapted for evict packets (each marked `// evict adaptation:`), because the dummy L2 turns an evict into an AXI
write: `tb_keep_bit` (above); `tb/common/snoop_gen.v` C3 (an AW burst of a line not given out unique is an error, except
the AW of an evict packet seen first on the request ports: counted per pool line; connected in `tb_ports_common.vh` and
`tb_l1d_coh.v`); `tb/common/tb_spec_common.vh` (new packet counters `l2_writeback_count` / `l2_evict_count` on the test
top's request buses); `tb_spec_assoc` TC26 and `tb_spec_coh` TC64 (was "no AXI write"; now: no write-back PD 1, evicts
present, memory unchanged; the old check is kept at `REPORT_CLEAN_EVICT` = 0); `tb_vc_lookup_flags` (new output port left
open). Reviewed, not changed (expected unaffected): `tb_latency` (victim cache never full in its scenarios), `tb_l1d_soc`
(counts AW bursts only for coverage), `tb_ecc` (no memory compare after an evict), `tb_l1d_snoop` (S7 / S8 put the newest
line in the victim cache; an evict takes the oldest). The equivalence runs, the CoreMark replay and the trace runs against
cache_v8 build the new cache with `REPORT_CLEAN_EVICT` = 0.

## 7. Every v6 bench: ported, adapted or skipped

Every adaptation is marked in the file with `// NC-free adaptation:`. In **every** bench that used it, `` `L1D_MSHR_NC_ENTRIES ``
became the literal 2. It only feeds the test tops' unused `MSHR_NC_ENTRIES` parameter (26 benches, one line each).

| Bench (v6 names) | Status | Change |
|---|---|---|
| `tb_smoke`, `tb_l1d_snoop`, `tb_ports_amo`, `tb_ports_stall`, `tb_tracker`, `tb_ecc`, `tb_prefetch`, `tb_cb10_store_be`, `tb_spec_basic`, `tb_spec_assoc`, `tb_spec_coh`, the 12 `tb_s0_*` | ported (23) | none, or the macro literal only |
| `tb_l1d_random` | adapted | NC share 8 % -> 0; the probe `u_bank.nc_allocate` is removed (the signal no longer exists); `ev_nc == 0` is removed from the coverage gate |
| `tb_l1d_coh`, `tb_ports` | adapted | NC share 6 % -> 0 |
| `tb_ports_coh`, `tb_ports_vpu`, `tb_ports_order` | adapted | `nc = (r >= 94/95)` -> 0 (those draws become cacheable accesses) |
| `tb_l1d_atomic` | adapted | T14 (NC SC / LR / AMO) removed |
| `tb_latency` | adapted | scenarios 10 and 11 (NC load / store) removed |
| `tb_l1d_soc` | adapted | NC share 10 % -> 0; the `-d L1D_V14_COMPAT_TOP` branch only prints `TEST FAILED` (wrapper not carried over) |
| `tb_spec_atomic` | adapted | TC58..TC60 (NC cases) not run, prints "skipped" |
| `tb_spec_vpu` | adapted | the rare NC branch of the random mix sends nothing |
| `tb_vc_lookup_flags` | adapted | new input `insert_keep` of `l1d_victim_cache` tied to 0 |
| `tb_cb10_meta_early` | skipped | already disabled in cache_v7_freeze (`l1d_meta_flops` lost `READ_EARLY`) |
| lines `tb_l1d_soc -d L1D_V14_COMPAT_TOP` (2) | skipped | needs `dcache_v7_v14_compat`, not carried over (`../README.md` R1: its UART traffic is NC) |
| v7-only benches `tb_v7_compat_soc`, `tb_v7_uart_nc`, `tb_v7_boot_xmodem` | not copied | SoC compat wrapper / NC UART traffic |
| v7-only `tb_v7_batch` (1000-case batches), `tb_v7_write_alloc` | not copied | not v6 tests; could be ported later (batch 14 is NC) |

The test tops keep all their pins and parameters, so the benches compile as they are:
- `cpu_request_cacheable` / `vpu_req_cacheable` are only checked: a valid request with cacheable = 0 prints `L1D-TB ERROR`, and the test fails;
- `MSHR_NC_ENTRIES` / `HAS_NC` are accepted and unused;
- the hub's dummy L2 banks get nc = 0 and mask = all ones.

This is the same edit as `../sim_ci/public/tb/nc_free_ports_harness.v`.

Not used from v6, by design:
- the v6 DUT and its AXI-style test side (`l2_pkt_axi_bridge`, 643-bit packet, old snoop pins): replaced by cache_v7_freeze's hub;
- the several RTL sets (`rtl_frozen`, `--rtl frozen|nostep1|pfopt`) and the crossbank / timing scripts (`sim_cb*`, `test_cb*`, `timing_cb*`, `run_vivado_4.sh --bisect`, `refresh_rtl.sh`, `vivado_*timing*`).

## 8. Scripts, pass rule, failure dump (same behaviour as v6 / v7)

| Script | Job |
|---|---|
| `run_vivado_sim.sh`, `run_icarus_sim.sh` | `run_sim.sh xsim ...` / `run_sim.sh icarus ...` |
| `run_sim.sh` | runs a list (`file LIST`) or one line in parallel, `--out DIR` (`--rtl ncf` accepted, the only set). Writes `DIR/<test>/` and `DIR/summary.txt`, prints `[k/N] PASS/FAIL` with ETA and a heartbeat, and dumps every failure |
| `run_vivado_16.sh` | xsim, 16 at a time |
| `rerun_debug.sh` | one test again with waveforms: `bash scripts/rerun_debug.sh ncf xsim "<line>"` |
| `sim_all.sh` | `[xsim\|icarus] [LIST] [push]`: saves `sim_reports/RUN_.../` (summary, failed dumps without waves, `errors.txt`, `coverage.txt`) and `debug_bundle.tgz` |
| `make_filelist.sh` | the compile list and its checks (section 3) |
| `run_v8_suites.sh` | the existing v8 material (section 9) |
| `run_everything.sh` | `[xsim\|icarus] [LIST]`: steps check_test_side, sim_all, trace, equiv in a row, one summary |
| `check_test_side.pl` | static check (section 10) |
| `common.sh` | test-line parser, pass rule, `dump_failure` |

**Pass rule.** A test passes when `run.log` holds `TEST PASSED` and no line matches `L1D.*ERROR`, `TEST FAILED`, `FATAL_ERROR`
or `Fatal:`. `L1D.*ERROR` covers the RTL self-checks and the hub / test top `L1D-TB ERROR` lines. Each of these is also a
failure, with the reason in `result.txt`: a compile or elaboration error, an empty `run.log` (a hang or crash), and a timeout.

**Failure dump.** For every failed test, `DIR/<test>/debug/` holds:
- `result.txt`, `test_line.txt`;
- `first_error.txt`: the first error line with 40 lines before and 15 after. **Start here.**
- `errors_all.txt`, `run_head600.log`, `run_tail400.log`, and the complete logs `*.log.gz`;
- `test_report_lines.txt`, `last_time_seen.txt`;
- `files_sim.f`, `sources.tgz` (every file of the run; the `../` prefix is stripped inside the archive);
- `env.txt`, `repro.sh`;
- `waves/`: a re-run with waveforms (`waves.wdb` from xsim, `waves.vcd` from Icarus).

`DEBUG_RERUN=0` switches the waveform re-run off. `DEBUG_VCD=1`, `DUMP_START=<ns>` and `DUMP_LIMIT_MB` control the dump.
Hierarchy:
- `<test>.dut.u_ports.u_dcache.g_bank[b].u_bank...` for single-port tests, or `<test>.dut.u_dcache...` for `tb_ports*`, `tb_s0*` and `tb_spec*`;
- L2 side: `...u_l2_hub.g_bank[N].{u_adapter,u_l2_bank}` and `...u_l2_hub.u_axi_merge`.

## 9. The test material that already exists for this cache (reused, not copied)

| Material | What it covers | Run from here |
|---|---|---|
| `../trace_tb_nc_free` | CoreMark (or any ACCESS + MEM trace) replayed into `l1d_top_single_port`. Two L2 setups: 4 dummy L2 banks, or `l2_port_arbiter` + one bank. NC accesses go to an AXI bypass beside the cache. Every load value is checked. `ref` = cache_v8 in the same setup | `run_v8_suites.sh [xsim\|icarus] trace`: calls `vivado/run_xsim.tcl` / `scripts/run_icarus.sh` for each line of `sim/v8_trace_runs.list` (4bank and single_l2, pf 0 and 1). If a `ref` line is enabled, compares the hit / miss reports |
| `../sim_ci/public` | `tb_nc_free_equiv`: seeded random cacheable traffic (AMO, LR / SC, vector, snoops, ECC flips, flush / clean) into cache_v8 and into the NC-free cache, with every `l1d_top` output compared cycle by cycle (11 runs, as CI `nc_free_sim`). Also a Verilator lint, and a CoreMark replay from a Spike trace | `run_v8_suites.sh icarus equiv` (Icarus only) and `... lint` (if verilator is found). The public scripts expect the public repo layout, so the script builds a folder of symbolic links (`sim_v8_suites/RUN_.../stage/`). The Spike-trace CoreMark job is not run (no `trace.txt` here); `trace` above is the local CoreMark run |
| `../../cache_v8/dummy_l2` | `l2_doc_bank` (packet -> AXI bridge, latency, optional line model) | compiled through `filelists/test_side.f` |
| `../../cache_v8_simulation_test` | Vishwa + cache_v8 CoreMark SoC sim, `trace_tb` (data pairs `trace_tb/data/coremark/*`, `dhrystone/*`, AXI memory model, hit monitor) | its data and models are used by the trace runs; the Vishwa SoC sim targets cache_v8 (with NC), not this cache |

One command for everything on the workstation (static check, benches, trace runs, equivalence runs if Icarus is installed; a failing
step does not stop the next; one summary in `sim_reports/EVERYTHING_<date>.txt`):
```
bash scripts/run_everything.sh xsim sim/tests_all.txt
```

## 10. Checks done here (no simulator)

- `perl scripts/check_test_side.pl`: **RESULT PASS**.
  - 1 FILES: rtl 59, dummy_l2 7, wrapper 5, test side 8, 36 benches, 5 includes; every test in `sim/*.txt` has its bench.
  - 2 MODULES: every instantiated module is defined.
  - 3 PORTS: 2766 named connections all exist on the child.
  - 4 PATHS: 1688 hierarchical names resolve, by name, in the NC-free RTL and the test tops.
  - Before the adaptations it found `u_bank.nc_allocate` and the compat wrapper; both are fixed.
- `perl ../trace_tb_nc_free/scripts/port_check.pl` on the whole compile list + `tb_keep_bit.v`: 143 instances, 0 errors.
- `bash scripts/make_filelist.sh`: 79 files, all exist; `rtl_nc_free.f` = `../rtl/files.f`.
- A grep check over the whole compile list: every module is defined exactly once, and every instantiated module is defined.
- `bash -n` on every script, `perl -c` on the Perl script.
- `run_sim.sh` and `rerun_debug.sh` were run with **mock** `iverilog` / `vvp` / `xvlog` / `xelab` / `xsim` (fake tools that print `TEST PASSED` or an error). The list run, the one-line run, the failure dump, `repro.sh` and `sources.tgz` (95 files) all worked. This checks only the scripts, not a real simulator.
- No CR byte in any file here.
- The Verilog of `tb_keep_bit.v` and of the edited lines was checked **by eye only**.
- Clean evict change (2026-12-21): `check_test_side.pl` again **RESULT PASS** (rtl 59, dummy_l2 7, wrapper 5, test side 8,
  37 benches, 5 includes; 2775 named connections; 1808 hierarchical names). `../sim_ci/tools/static_check.pl` PASS for
  `tb_evict`, `tb_keep_bit`, `tb_l1d_coh`, `tb_spec_assoc`, `tb_ports_coh`, `tb_ports_vpu`, `tb_ports`, `tb_vc_lookup_flags`
  on both test tops (`tb_spec_coh`: the 2 known false positives of a named fork block `traffic_thread`, also before the
  change). `tb_evict.v` and the adapted lines: checked by eye only, never compiled.

## 11. Known gaps (nothing hidden)

- **Nothing compiled or simulated.** The likely first fixes are a script option of `xvlog` / `xelab` / `xsim`, and `tb_keep_bit.v`.
- **The test side itself comes from cache_v7_freeze, also built without a simulator.** Evidence that it compiles: the cache_v7_freeze 1000-case batch bench (`tb_v7_batch`, through `l1d_top_axi_ports` + `tb_l2_doc_hub` + adapter, compiled with the same test-side list) ran on Icarus in CI, 979 / 1000 pass (`../../cache_v7_freeze/FAILING_CASES_v7_freeze.md`). The v6 benches themselves were never run on the v7 side, so a first-run failure may be a v7 test-side problem, not an NC-free one.
- Names removed from the headers (`L1D_MSHR_NC_ENTRIES`, `L1D_HAS_NC`, `ACTION_WAIT_NC`, `SEAT_WAIT_NC`, `AXI_CACHE_DEVICE`, `NC_ID_WIDTH`): grep finds no use left in `tb/` or `test_tops/` (`AXI_ID_MIN_WIDTH`, whose value changed, is not used either).
- **tb_keep_bit assumptions:**
  - the packet field positions are copied from `l1d_l2_port.v` (address [587:524], RW 523, PD 1, bit 0), not included from it;
  - the clean walk's write-backs leave within 2000 cycles of `clean_complete`;
  - T5 needs at least one eviction write-back within 2000 cycles of the last store. By capacity (2 ways + 2 slots < 8 lines) at least 4 must happen.
- **Probes resolve by name only.** `tb_vc_lookup_flags` drives `l1d_victim_cache` directly. That module gained the V1 victim-slot fix (`slot_inserted_now`) and `insert_keep`. If the bench's reference model does not know the fix, it may report a mismatch that is not an RTL bug.
- **`tb_latency`:** the miss latencies were set from a cache_v7 run. The NC removal keeps cacheable timing (by design, checked by the equivalence runs), but it has not been re-measured here.
- **The random benches' sequences differ from v7** where an NC draw changed the choice (section 5). A failing seed is not comparable to a v7 seed.
- **`run_v8_suites.sh`:**
  - the equivalence runs and lint run only with Icarus / Verilator; xsim has no equivalence flow;
  - `run_xsim.tcl` limits data paths to 250 characters without spaces;
  - the trace runs also write into `../trace_tb_nc_free/run*/` (git-ignored there).
- **No test checks an NC access against the cache** beyond the test top's `L1D-TB ERROR` (LSU contract R2 of `../README.md`).
- `tb_l1d_soc` still runs on `l1d_top_soc` (old SoC names); the real SoC wrapper (R1) does not exist for this cache.
