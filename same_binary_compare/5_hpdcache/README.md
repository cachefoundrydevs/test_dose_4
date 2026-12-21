# 5_hpdcache - HPDcache (OpenHW / CEA), standalone L1 D-cache, trace replay

**Status (2026-12-17): built and run on GitHub Actions: PASS with the prefetcher off and on** (test_dose_4 run 50004105295,
workflow `ci/hpdcache_trace.yml`, Verilator 5.020, CVA6 CoreMark pair `trace_tb/data/coremark/cva6_80000000`): 140 538
accesses, 110 361 loads checked, 0 mismatches; 54 lines fetched (9 load + 45 store misses, the same as our cache with
the prefetcher off and XiangShan), 74 requests on hold, hit 99.909 % (way 3 definition), 161 171 cycles (AXI read
latency 1, no L2 latency: not comparable with our replay cycles). Prefetch on: hwpf_stride armed 8 times, 4 prefetch
requests, same misses. First run 50003699335 failed on a comment in trace_tb/tb/axi_mem_slave_file.v that Verilator
read as a directive (fixed). Part of `../run_all.sh` (`--ways ... 5`) and `../ci/same_binary_compare.yml` (job way5) since
2026-12-17.**

HPDcache runs here as a **cache only**, in the same way as our ways 1 and 2. It is not a full core like ways 3 (CVA6)
and 4 (XiangShan). It reads the **same two input files** as our generic testbench `../../trace_tb/`: the ACCESS file
(loads and stores in program order) and the MEM file (memory at the start). Its memory side is served by the **same AXI
memory model** (`../../trace_tb/tb/axi_mem_slave_file.v`, unchanged).

| item | value |
|---|---|
| upstream | https://github.com/openhwgroup/cv-hpdcache |
| commit | `963b0870c3d92d18a6a7477a6ad2db2a1f41ebc7` (default branch head on 2026-12-16) |
| licence | Solderpad Hardware License 2.1 (see `src/` licence file) |
| D-cache source | `src/rtl/src/` (top `hpdcache.sv`), file list `src/rtl/hpdcache.Flist` |
| language | SystemVerilog, built with Verilator 5 (`--binary --timing`) |
| git submodules NOT included | none |

`src/` holds the repository's tracked files at that commit, without `.git`. **`src/` is never edited.** To get the same
tree again:
`git clone https://github.com/openhwgroup/cv-hpdcache && git -C cv-hpdcache checkout 963b0870c3d92d18a6a7477a6ad2db2a1f41ebc7`.

## Files

| path | what |
|---|---|
| `config/hpdcache_trace.conf` | all settings (bash key=value): the HPDcache shape (`CONF_HPDCACHE_*`, passed as `+define+`), the prefetcher and run settings |
| `config/axi_pkg.sv` | byte copy of pulp-platform/axi `axi_pkg.sv` (from way 3's vendored copy, rev 697f13ff), with an origin header added. HPDcache's AXI adapters need it, but cv-hpdcache does not ship it |
| `tb/tb_hpdcache_trace.sv` | the top: reads the ACCESS file, drives HPDcache port 0, checks every load, counts events, AXI adapters + AXI memory; with `--pf 1` the hwpf_stride engines + hwpf_stride_arb on port 1 (not the upstream wrapper, see "Prefetcher") |
| `run.sh` | pair check, Verilator build (reused while the inputs are unchanged), run, `counts.txt`, `verdict.txt` |

## Running it

```
cd src_development/cache_v8_simulation_test/same_binary_compare
bash 5_hpdcache/run.sh <access.txt> <mem.txt> --out /tmp/r/5_hpdcache                 # prefetcher off (default)
bash 5_hpdcache/run.sh <access.txt> <mem.txt> --out /tmp/r/5_hpdcache_pf --pf 1       # prefetcher on
# optional: --elf coremark.elf (same-binary hashes for collect.pl), --trace-summary <spike_trace out>/trace_summary.txt,
#           --inflight N (default 8), --mem-latency N (default 1), --rebuild, --no-check
perl common/collect.pl /tmp/r          # comparison table with the other ways
```

The ACCESS file and the MEM file are made as described in `../../trace_tb/README.md`. That README covers
`common/spike_trace.sh` (then delete the END-marker last line, or leave it: here it is just one more store) and
`trace_tb/tools/elf2mem.pl`. The CoreMark MEM file is `../../trace_tb/data/coremark/cva6_80000000/mem.txt`. `run.sh` first runs
`trace_tb/tools/check_files.pl` on the pair and stops if the files do not belong together. It works from absolute
paths only, so it can be started from any folder.

Outputs in `--out`:

| file | contents |
|---|---|
| `verdict.txt` | the verdict |
| `counts.txt` | the keys of `common/collect.pl`, plus `access_sha256`, `mem_sha256` and `writebacks` |
| `log.txt` | the simulation output; the last line is `TEST PASSED` or `TEST FAILED` |
| `hpdcache_counts.txt` | raw counters |
| `build.log`, `build_info.txt` | the build: exact defines and file list |
| `check_files.txt` | the result of the pair check |

Needs: bash, perl, sha256sum, Verilator 5.x, a C++ compiler, make.

## Configuration chosen vs ours

| item | ours (cache_v8) | HPDcache here | same? |
|---|---|---|---|
| size / ways / line | 64 KB / 4 / 64 B | 256 sets x 4 ways x 64 B = 64 KB | **yes** |
| organisation | 4 banks x 64 sets, 4 request ports | 1 pipeline, 256 sets, **1 requester port** used | no (HPDcache has N ports into one pipeline; one is used, like one LSU) |
| replacement | PLRU | PLRU (`HPDCACHE_VICTIM_PLRU`; CVA6 uses RANDOM) | yes (both pseudo-LRU; the trees may differ) |
| write policy | write-back, write-allocate | write-back only (`WT_ENABLE=0`, `WB_ENABLE=1`, `cfg_default_wb=1`, hint WB). A store miss allocates the line (MSHR + coalesce buffer) | yes |
| MSHR | 8 per bank x 4 = 32, plus 8 victim-cache slots | 8 (1 set x 8 ways, flip-flops, as CVA6) | no: fewer, but at most 8 requests are in flight anyway |
| victim cache | 8 slots | none | no |
| request / load data | 64 bit | 64 bit (`REQ_WORDS=1`) | yes |
| memory bus | 128-bit AXI4, line = 4 beats | 128-bit (`MEM_DATA_WIDTH=128`) through HPDcache's own AXI adapters; line = AR/AW len 3, size 4 | yes |
| memory model | `axi_mem_slave_file.v`, read latency 1 | the same file, the same latency | **yes** |
| L2 between cache and memory | dummy L2 banks (`L2LAT` 7) on the AXI path | none: HPDcache talks to the AXI memory directly | no, so miss latency is shorter here. See "Latency" |
| non-cacheable | NC queue, in order | HPDcache uncached unit: it waits until no transaction is pending, one at a time | similar |
| snoops / coherence | snoop port | none (`mem_resp_read_inval_i = 0`) | n/a: the trace has no snoops |
| prefetcher | trained stream / stride prefetcher (way 2) | off by default; `--pf 1` = hwpf_stride, armed by the bench (see below) | **no** |
| ECC | - | off | - |
| load pipeline | 4-cycle load-to-use at the bank pins | `LOW_LATENCY=1` (CVA6 setting) | timing not comparable (not the same clock target) |

Things that cannot be matched: our 4 banks with 4 ports, the victim cache, the L2 in front of memory, and our trained
prefetcher.

### Configuration check (every `$fatal` of `src/rtl/src/hpdcache.sv` 1280-1336 and the sub-modules, by hand)

| condition | values | ok |
|---|---|---|
| wordWidth in {32, 64} | 64 | yes |
| reqWords <= accessWords <= clWords, clWords > 1 | 1 <= 2 <= 8 | yes |
| clWidth >= memDataWidth >= reqDataWidth | 512 >= 128 >= 64 | yes |
| 2^memIdWidth - 1 >= MSHR entries | 63 >= 8 | yes |
| WB only: 2^memIdWidth - 1 >= flushEntries; 2^(memIdWidth-1) >= flushEntries + 1 | 63 >= 4; 32 >= 5 | yes |
| WT conditions (wbuf ids / widths) | WT off: no write buffer is built (`gen_no_wbuf`) | n/a |
| reqSrcIdWidth >= clog2(nRequesters) | 1 >= clog2(1 or 2) | yes |
| miss handler: max(memDataWidth/64, accessWords) x refillFifoDepth >= clWords | 2 x 8 = 16 >= 8 | yes |
| hwpf_stride_wrapper: engines <= 16 | wrapper not used; 4 engines + hwpf_stride_arb (no limit check there) | n/a |
| ECC: lowLatency if eccEn | ECC off | n/a |

## How requests, answers and memory are handled

**Requests (port 0).** The fields are set as follows (from `docs/source/interface.rst` and `hpdcache_ctrl*.sv`):

| field | value | why |
|---|---|---|
| `phys_indexed` | 1 | The full address and PMA go in the first cycle, so the second-cycle inputs `core_req_abort_i`, `core_req_tag_i` and `core_req_pma_i` are ignored (`st1_req_abort = abort & ~phys_indexed`) and are tied to 0. No TLB here, so there is nothing to abort |
| `addr_offset`, `addr_tag` | low 14 / high 42 bits of the size-aligned address | `reqOffsetWidth` = set (8) + line offset (6); PA width 56 |
| `op` | `HPDCACHE_REQ_LOAD` / `HPDCACHE_REQ_STORE` | only plain loads and stores are in the trace |
| `size` | log2(bytes), the size code of the ACCESS file | HPDcache needs the address aligned to the size; for a misaligned access see below |
| `wdata`, `be` | data and byte enables on the byte lanes of the address in the 64-bit word | HPDcache wants naturally aligned lanes; the ACCESS file gives the low bytes |
| `sid` | 0 | must equal the port number |
| `tid` | slot 0..MAX_INFLIGHT-1 (default 8) | matches the out-of-order answers; one tid per request in flight, like our idx |
| `need_rsp` | 1, for stores too | the store acknowledge frees the slot; without it, in-flight stores could not be counted |
| `pma.uncacheable` | `!cacheable` | NC accesses go to HPDcache's uncached unit |
| `pma.io` | 0 | "for future use" in HPDcache |
| `pma.wr_policy_hint` | WB | write-back (with WT disabled, HPDcache would force WB anyway) |

`valid` and the payload are held until a rising edge sees `core_req_ready = 1`. In HPDcache that signal is
combinational on `valid` and stays 0 for about 256 cycles after reset while the directory is cleared. Up to 8 requests
are in flight, in program order, like ours.

A **misaligned** access is sent with the smallest larger size whose aligned block (at most 8 bytes) holds it. A store
enables only its own bytes; a load takes only its own bytes. An access that crosses an 8-byte word, or whose address is
above 2^56, fails the run with `ERROR UNSUPPORTED` (none is expected in CoreMark).

**Answers.** An answer has `rdata`, `sid`, `tid`, `error` and `aborted`. There is no ready signal, so the bench takes an
answer every cycle. Each answer must carry a waiting tid. `sid` must be 0, and `error` and `aborted` must be 0. A
checked load must return the ACCESS file value; the load's own bytes are taken from its lanes. There is no
load/store bit in the answer, so the "wrong kind" check of `tb_trace_axi` cannot be done here.

**Memory.** HPDcache's read and write memory channels go through `hpdcache_mem_to_axi_read` and
`hpdcache_mem_to_axi_write` (`src/rtl/src/utils`, unchanged) to `axi_mem_slave_file`:
- Line refills come as AR len 3, size 4.
- Dirty write-backs (HPDcache flush unit) go as AW len 3 + 4 W beats.
- Uncached accesses are one beat, with data and strobes on the lanes of the address. This is what the model expects.

**End.** When the ACCESS file is done, every request is answered and 200 quiet cycles have passed, the bench prints the
AXI memory summary and its own summary, writes `hpdcache_counts.txt`, then prints `TEST PASSED` or `TEST FAILED`. A
hang (no answer for `HANG_CYCLES` while requests wait, or `valid` held without `ready` for that long) fails the run.

## Counts and how they map to `counts.txt`

HPDcache's event outputs (`hpdcache_ctrl_pe.sv`) are counted every cycle. Some of them overlap:

| event | counts |
|---|---|
| `evt_cache_read_miss` | one per **MSHR allocation that is not a prefetch**. That is load misses **and** write-allocate store misses: a store miss also allocates an MSHR, at stage 2 |
| `evt_cache_write_miss` | one per store miss |
| `evt_read_req` | one per cacheable load (hit, or MSHR allocation) plus one per store-miss MSHR allocation |
| `evt_write_req` | one per store |
| `evt_req_on_hold` | requests put in the replay table for any reason: same line already missing, MSHR full, etc. |

So: `load_misses = read_miss - write_miss`, `store_misses = write_miss`. Loads that join a line already being fetched
wait in the replay table and are then counted as hits (the event is `on_hold`, not split by load / store; it goes
to `merged`, as in way 3).

Counted from the AXI wires as a cross-check:
- `lines_fetched` = AR of 64 bytes.
- `writebacks` = AW of 64 bytes.
- `prefetch_fills` = line ARs - `read_miss`.

`load_requests` / `store_requests` = cacheable loads / stores of the ACCESS file. `hit_pct_own` = (requests - misses -
on hold) / requests, as in way 3. `cycles` = first request TAKEN (first `ready`) to last answer, so the directory clear after reset (about 256 cycles, `ready` = 0) is excluded; `first_send_cycle` / `first_ready_cycle` in `hpdcache_counts.txt` show it.

Known limits of these counts (read from `hpdcache_ctrl_pe.sv`, to be confirmed by the first run):
- A store miss that finds the coalesce buffer full raises `write_miss` AND goes to the replay table (`on_hold`), and
  `write_req` is 0 for it. `hit_pct_own` then subtracts that store twice; the error is the number of such cases.
- `evt_read_req` is set by stage 2 (MSHR allocation) and by stage 1 in the same cycle; the stage-1 value wins, so
  `read_req` can be a little low. It is shown for information only (row 13), nothing is derived from it.
- Way 3 maps `load_misses = read_miss` directly; here `load_misses = read_miss - write_miss`, because a write-allocate
  store miss also counts in `read_miss`. Compare rows 15 / 16 with that in mind.

`elf_sha256` / `image_sha256`: `collect.pl` compares them across ways. They are filled only with `--elf`. Without it
they are `n/c`, and collect.pl will then report "different images"; give `--elf` for a mixed table.

## Prefetcher (`--pf 1`): what it is and is not

HPDcache's prefetcher (`src/rtl/src/hwpf_stride/`) does **not train itself**. Each engine is armed through CSRs: base
line, stride, number of lines and blocks, throttle. It fires when a request on a snooped port touches the base line;
in CVA6, software writes those CSRs. Here the bench plays that software, with this fixed policy:
- Trigger: on a taken cacheable access to line L whose line L-1 is among the last 8 lines touched (an ascending stream).
- Skip if any engine already waits on a line in [L, L+4].
- Otherwise arm an engine with base = L+1, nlines = 4 (`PF_LINES`), nblocks = 0, stride = 3, rearm = 1, no throttle.
- When the program touches L+1, the engine fetches L+2..L+5 and moves its base on by 4. It keeps following the stream.
- With no free engine, the next engine in turn is disarmed and then re-armed.
- 4 engines (`PF_ENGINES`). The prefetches use port 1.

**This is not comparable to our trained prefetcher (way 2)**; it shows what HPDcache's engines do when armed by a
simple stream rule.

Why the bench does NOT use `hwpf_stride_wrapper.sv` (upstream, at 963b0870) and instantiates the engines
(`hwpf_stride.sv`) and the arbiter (`hwpf_stride_arb.sv`) directly, both unchanged:
1. The wrapper forces `addr_tag = 0` and `pma = 0` on every prefetch request (around line 245), while the engine sends
   `phys_indexed = 1`. HPDcache would then prefetch line {tag 0, set}: addresses 0x0..0x3FC0, never the stream.
2. Its snoop compare (line 202) takes `{snoop tag, snoop offset}` (the byte address) cut to the line-number width
   (address bits 49:0, not 55:6), so a real access never matches the engine base line.

So the bench does the wrapper job itself: engine tag kept, `pma = {cacheable, io 0, WB}`, `sid = 1`, `tid = engine
number` (the arbiter sends an answer to the engine named by its tid), snoop match = "the port-0 request taken this
cycle is on the engine base line". The cache itself is not affected. HPDcache core arbiter (`hpdcache_fxarb`, priority encoder on bit 0) gives a new
grant to port 0 first, but a grant already held by port 1 while `ready` is 0 is kept until taken, so a prefetch can
delay a trace request by a few cycles. With `--pf 1`, `evt_on_hold` also counts prefetches put in the replay table,
which raises `merged` and lowers `hit_pct_own` in that mode only.

## Equal, and different, compared with the other ways

- **Equal to ways 1 and 2 (ours):**
  - The same ACCESS + MEM files, in program order, with up to 8 in flight.
  - Committed accesses only, with no wrong path.
  - The same AXI memory model with the same latency.
  - The same line size and capacity, and every load checked.
- **Different from ours:**
  - One requester port instead of 4.
  - No victim cache and no snoops.
  - Fewer MSHRs (8 vs 32).
  - No L2 between the cache and the AXI memory.
  - Its cycle count is "cache + memory model", not "cache + dummy L2 + memory".
- **Different from ways 3 / 4 (full cores):**
  - There is no core here: no wrong-path loads and no instruction fetch.
  - The pipeline effects of the core are absent.
  - Way 3 runs the same HPDcache inside CVA6, in a different configuration: RANDOM replacement, CVA6's ports and its
    own memory system. Compare its hit / miss numbers with this way to see how much the core changes them.

### Latency

For ours, a miss crosses the dummy L2 (at least `L2LAT` = 7 cycles) and then the AXI memory. For HPDcache, a miss goes
straight to the AXI memory, which answers after `MEM_READ_LATENCY` cycles (1 by default). Cycle counts are therefore
**not** comparable at equal settings. To compare miss cost, raise `--mem-latency` here; to compare the cache alone, look
at the hit, miss and line counts.

## Offline checks done (2026-12-16, no simulator)

| check | how | result |
|---|---|---|
| shell syntax | `bash -n run.sh`; `bash -n config/hpdcache_trace.conf`; conf sourced under `set -u` | pass |
| file list | the run.sh list (hpdcache.Flist + `$SRC` lines of tb/hpdcache.vlt.Flist + AXI adapters + axi_mem_slave_file.v + tb), 64 files | all exist; hpdcache_pkg first, axi_pkg second |
| module and port names | perl script: for each `#(...)` instance in the tb, the module exists in src/ (or trace_tb) and every `.param` / `.port` name is in its header | pass: hpdcache 57/57 ports, hpdcache_mem_to_axi_read 12/12, hpdcache_mem_to_axi_write 18/18, axi_mem_slave_file 36/36, hwpf_stride 19/19, hwpf_stride_arb 12/12; no port left open |
| every `#(` instance of the 64 files resolves to a module of the set | perl | pass |
| configuration keys | every `CONF_HPDCACHE_*` of the conf == every `ifndef CONF_HPDCACHE_*` of the tb (36) | pass |
| typedef macros / struct fields | `hpdcache_typedef.svh` argument order, `hpdcache_user_cfg_t` field names, `hpdcache_pma_t`, `hwpf_stride_pkg` CSR structs, AXI struct field names used by the adapters | match, by reading |
| HPDcache `$fatal` / `assert` on the request | table "Configuration check"; request size <= 8 bytes and BE aligned to the request offset (`hpdcache_ctrl.sv` 1745-1777): the bench sends size-aligned addresses and BE shifted by the byte offset | pass by hand |
| config/axi_pkg.sv | body compared with `3_cva6/src/vendor/pulp-platform/axi/src/axi_pkg.sv`, line endings ignored | identical |
| tb structure | begin/end, ( ), { }, function, task counts | balanced |

## Not yet checked (needs a simulator / CI)

1. The Verilator compile. Possible problems:
   - the struct-typed parameters and the HPDcache typedef macros in a module body;
   - unpacked port arrays driven per element (port 1 by the prefetcher);
   - `--assert` assertions of HPDcache.
   - several `always` blocks writing elements of the same unpacked arrays (`core_req_*[0]` by assign, `[1]` by the
     arbiter instance): legal, may warn (MULTIDRIVEN is waived in run.sh).
2. `$fscanf("%h")` into 64-bit registers and the 512-bit MEM line read under Verilator. This is the same code as
   `trace_tb`, which has not been run under Verilator either.
3. The first CoreMark run: PASS, hit rate, AXI line reads == `read_miss` (prefetch off), and no `ERROR UNSUPPORTED`.
4. `--pf 1`: whether the arming policy produces useful prefetches. `prefetch_fills` > 0 and `pf_arms` show it.
5. Run time: about 140 k accesses with Verilator should take seconds to minutes; the build takes a few minutes.
