# trace_tb_nc_free: trace test bed for the cache without non-cacheable support

**The cache in `../rtl` (cache_v8_NC_unsupport) takes only cacheable requests. This test bed runs any program trace
(ACCESS + MEM files of `trace_tb`) on it and sends every non-cacheable (NC) access of the load / store unit straight to
AXI, beside the cache. Two L2 setups: four independent L2 banks, or one single-bank L2 behind the L2 port arbiter.
No RTL file is changed: all new files are test-only (bypass model, two test tops, a testbench copy, scripts).**

Made 2026-12-17. Checked so far: every source of the four builds exists; static port check 0 errors on all four builds
(every instance in the new files fully connected). **Not yet compiled or simulated** (no simulator on the machine
where it was written).

## The two setups

```
 4bank (config_4bank/ncf_soc_4bank.v)
   access.txt -> tb_trace_axi_ncf --cacheable--> l1d_top_single_port --b0--> l2_doc_bank 0 --AXI 0--+
   (the CPU)                     |                (NC-free cache)    --b1--> l2_doc_bank 1 --AXI 1--+
                                 |                                   --b2--> l2_doc_bank 2 --AXI 2--+
                                 |                                   --b3--> l2_doc_bank 3 --AXI 3--+
                                 +--NC--------> ncf_nc_axi_bypass -----------------------AXI 4------+--> l2_bank_axi_merge --> axi_mem_slave_file <- mem.txt
                                                                                    (AXI 5..7 tied off: BANKS = 8)       (one AXI4 port)

 single_l2 (config_single_l2/ncf_soc_single_l2.v)
   access.txt -> tb_trace_axi_ncf --cacheable--> l1d_top_single_port --b0..b3--> l2_port_arbiter --1 port--> l2_doc_bank --AXI 0--+
                                 +--NC--------> ncf_nc_axi_bypass --------------------------------------------------AXI 1--+--> l2_bank_axi_merge (BANKS = 2) --> axi_mem_slave_file
```

In simple words: the cache is a shop that no longer has a "special orders" desk. The test bed puts a courier beside it:
every special order (a UART character, a device register) goes by courier directly to the warehouse (AXI memory),
but only after every normal order placed before it has been delivered, as an MMIO bridge of a real core does.

| | 4bank | single_l2 |
|---|---|---|
| cache to L2 | 4 L2 bank ports, each to its own dummy L2 bank (4 AXI bridges, 16 requests each) | 4 L2 bank ports -> `l2_port_arbiter` (round robin, 64 L2 tags) -> ONE dummy L2 bank (1 AXI bridge, 16 requests) |
| AXI merge | `l2_bank_axi_merge` BANKS = 8: banks 0..3, NC bypass 4, 5..7 tied off (the merge needs a power of two) | `l2_bank_axi_merge` BANKS = 2: L2 bank 0, NC bypass 1 |
| AXI port ids | read 6 bits (re-tagged), write 9 bits = {master 3, TRID 6} | read 6 bits (re-tagged), write 9 bits = {0 pad, master 1, TRID 6} |
| define | (none) | `NCF_SINGLE_L2` |

`l1d_top_single_port` + `l2_port_arbiter` is the structure of `../L2_port_arbiter/l1d_top_single_l2.v` (l1d_top + the
arbiter), but with the ONE load / store port the trace testbench drives; both are instantiated unchanged.

**Reference build** (define `NCF_REF`, argument `ref` of the scripts): the same setup around cache_v8 (`../../cache_v8`,
WITH NC support; its `cpu_request_cacheable` tied to 1, its nc / mask side pins only checked; single_l2 uses the cache_v8
`l2_port_arbiter`). Same traffic, so a `new` and a `ref` run must give the same answers, and for cacheable traffic the
same cycles and hit / miss report (the NC-free cache is cycle-equivalent for cacheable traffic, nc_free_sim).

## Folder layout

| path | what |
|---|---|
| `common/ncf_nc_axi_bypass.v` | NC access -> one single-beat AXI4 transfer (AR or AW + W, len 0, size = access size, bytes on the lanes of the address); fence: sent only after every older cacheable request is answered; one transfer at a time; answer back to the LSU |
| `config_4bank/ncf_soc_4bank.v` | test top, four dummy L2 banks (made from `../sim_ci/public/tb/nc_free_soc.v`: cache, banks and perf counters connected as there; MMIO model -> AXI bypass; merge with 8 inputs) |
| `config_single_l2/ncf_soc_single_l2.v` | test top, L2 port arbiter + one dummy L2 bank |
| `config_4bank/ncf_soc_4bank_block.svg` | block diagram of the 4-bank setup |
| `config_4bank/ncf_soc_4bank_vs_cache_v8.svg` | where an NC access goes: cache_v8 wrapper (through the cache) vs this wrapper (beside it), with a difference table |
| `config_single_l2/ncf_soc_single_l2_block.svg` | block diagram of the single-L2 setup |
| `config_single_l2/ncf_soc_single_l2_vs_4bank.svg` | L2 side: four independent banks vs arbiter + one bank, with a difference table |
| `tb/tb_trace_axi_ncf.v` | copy of `trace_tb/tb/tb_trace_axi.v`: DUT = one of the two tops (define), hit monitor `s2_cacheable` input tied to 1 (the signal is gone; only cacheable requests enter the cache) |
| `scripts/ncf_tb_lists.sh` | compile lists of the four builds (`ncf_files <4bank|single_l2> <new|ref>`), include folder, defines |
| `scripts/run_icarus.sh` | build + run with Icarus |
| `scripts/port_check.pl` | static check: every instance port / parameter exists, ports left open |
| `vivado/run_xsim.tcl` | the same in Vivado xsim (workstation, Linux or Windows) |

Used from elsewhere, unchanged (by path, not copied): `../rtl`, `../wrapper/l1d_top_single_port.v`,
`../L2_port_arbiter/l2_port_arbiter.v` (the NC-free cache); `../../cache_v8/dummy_l2/*.v`, `../../cache_v8/wrapper/
{l2_axi_id_retag,l2_bank_axi_merge}.v` (dummy L2, merge); `../../cache_v8_simulation_test/trace_tb/tb/{axi_mem_slave_file,
l1d_hit_monitor}.v` (AXI memory, monitor) and `.../trace_tb/data/*` (ACCESS + MEM pairs).

## Running

Data pairs (folder with `access.txt` + `mem.txt`) in `../../cache_v8_simulation_test/trace_tb/data/`:
`coremark/rom_20000` (SoC map ROM 0x10000 / SRAM 0x20000, **511 NC UART stores**: the one that exercises the bypass),
`coremark/cva6_80000000` (0x80000000, no NC), `dhrystone/riscvtests_80000000`, `dhrystone/rom_20000` (when its run has finished).

**Icarus** (from this folder):
```
D=../../cache_v8_simulation_test/trace_tb/data
bash scripts/run_icarus.sh 4bank     $D/coremark/rom_20000 1          # four L2 banks, prefetch on, NC-free cache
bash scripts/run_icarus.sh single_l2 $D/coremark/rom_20000 1          # single L2 through the arbiter
bash scripts/run_icarus.sh single_l2 $D/coremark/rom_20000 1 ref      # same setup, cache_v8 (reference)
bash scripts/run_icarus.sh 4bank     $D/coremark/cva6_80000000 0 new MEM_READ_LATENCY=100
```
Results in `run/<config>_<data>_pf<pf>_<which>/` (git-ignored): `verdict.txt`, `run.log`, `v8_hit_miss_report.txt`,
`uart_out.txt` (the CoreMark report text, printed through the NC bypass).

**Vivado xsim** (workstation):
```
vivado -mode batch -source vivado/run_xsim.tcl -tclargs 4bank
vivado -mode batch -source vivado/run_xsim.tcl -tclargs single_l2 ../../cache_v8_simulation_test/trace_tb/data/coremark/rom_20000 1 ref
```
Results in `run_xsim/<config>_<data>_pf<pf>_<which>/`.

**Static check** (no simulator):
```
. scripts/ncf_tb_lists.sh
perl scripts/port_check.pl -D NCF_SINGLE_L2 $(ncf_files single_l2 new)
```

## What is checked in a run
Everything `tb_trace_axi` checks (every answer: idx, kind, load value against the ACCESS file; hangs; AXI rules seen by
the memory; the cache's `mem_err`), now with NC loads / stores answered through the bypass. The bypass prints
`ERROR ncf_nc_axi_bypass` on an AXI error response, a missing RLAST, or an NC access while its queue is full.

## Limits and assumptions
- NC accesses are naturally aligned and inside one 16-byte AXI beat (true for RISC-V traces).
- The fence orders an NC access after OLDER cacheable requests; a younger cacheable request may finish before an older
  NC access (as with the MMIO model of nc_free_soc; a trace never reads a device address cacheably).
- The single-L2 setup uses one dummy L2 bank with 16 open requests (the same bridge as one bank of the 4-bank setup), so
  it has a quarter of the 4-bank setup's open-miss room at the L2.
- The tied-off merge inputs (4bank: 5..7) are never valid; the merge's round robin skips them.
