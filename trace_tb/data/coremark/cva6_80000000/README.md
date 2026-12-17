# coremark/cva6_80000000: ready-made ACCESS + MEM pair for trace_tb (CoreMark, rv64im)

**Both input files of `tb_trace_axi` for one CoreMark run: `access.txt` (every load and store the program made, in
program order, with address, size, data and PC) and `mem.txt` (memory contents at the start). Copy both into the run
folder and start the simulation. Nothing has to be built.**

| file | lines | what |
|---|---|---|
| `access.txt` | 140 538 | ACCESS file: 110 361 loads + 30 177 stores, all cacheable, every load checked |
| `mem.txt` | 618 data lines (+ 4 comment lines) | MEM file: the ELF's two PT_LOAD segments, 0x80000000 .. 0x8000a83f |

## Where the data comes from

| item | value |
|---|---|
| program | CoreMark built for CVA6 (rv64im, no compressed instructions, soft float), 1 iteration |
| ELF | `elf/coremark.elf` of branch `results-cva6-trace` (public test repository test_dose_4), sha256 `068bdf9e5505dd900ebbe49669c9a7a270db8260d184558f73cd6d5269aa72f5`; loaded image sha256 `12b31438...5335` (40 972 bytes) |
| entry / tohost | 0x80000000 / 0x80001000 (fromhost 0x80001040) |
| ISA simulator | Spike (riscv-isa-sim) at the pinned commit 129eaa19, `--log-commits`; 723 819 instructions committed |
| trace tool | `tools/spike2trace.pl` (Spike commit log to ACCESS file), log cut at the program's `tohost` store |
| MEM tool | `tools/elf2mem.pl program.elf mem.txt` |
| run | test_dose_4 workflow `trace_tb.yml`, run 49783096026, commit a6215f7 (2026-12-16); results branch `results-trace-tb` 2052420 (`files/access.txt.gz`, `files/mem.txt`) |

The MEM file in the results branch has the same data lines as `mem.txt` here; only the first comment line differs (the ELF file name).
The same ELF is the one used by the four-way comparison in `../../../../same_binary_compare/`; its golden counts (110 361 loads,
30 177 stores) match this trace.

## ACCESS file: one line per access

```
<L|S> <address> <size> <data> <pc> <cacheable> <check>
```

| field | example | meaning |
|---|---|---|
| kind | `L` | `L` load, `S` store |
| address | `80009194` | byte address, hex |
| size | `2` | decimal: 0 = 1 byte, 1 = 2 bytes, 2 = 4 bytes, 3 = 8 bytes (always inside one 64-byte line) |
| data | `00000000ffffcedc` | 64-bit hex. Store: the data written (low `size` bytes are used). Load: the value Spike loaded (low bytes, zero-extended); the testbench compares the cache answer with it |
| pc | `80006058` | address of the load / store instruction (trains the prefetchers) |
| cacheable | `1` | 1 cacheable, 0 non-cacheable (this trace has no NC access) |
| check | `1` | 1 compare the load value, 0 do not (all 110 361 loads are checked) |

First lines of the file (the stack set-up of `main`, then the first table reads):
```
S 8002a830 3 0000000000000000 800080a4 1 1
S 8002a828 3 0000000000000000 800080ac 1 1
...
L 80009194 2 00000000ffffcedc 80006058 1 1
L 8000a014 2 0000000000000000 8000606c 1 1
```
The last line is the program's end: `S 80001000 3 0000000000000001 80007880 1 1` (store of 1 to `tohost` = exit code 0).

### Contents in numbers

| | 1 byte | 2 bytes | 4 bytes | 8 bytes | total |
|---|---|---|---|---|---|
| loads | 19 074 | 35 707 | 9 657 | 45 923 | 110 361 |
| stores | 880 | 2 715 | 8 919 | 17 663 | 30 177 |

- Addresses: 0x80001000 .. 0x8002a838, 1 315 different addresses, 54 different 64-byte lines (195 different 16-byte blocks).
- Stack lines (around 0x8002a800) are not in the ELF, so they are not in `mem.txt`: the AXI memory answers them with
  zeros (a WARNING, not an error; Spike's memory also starts at zero). One load reads such bytes before any store
  (line 23, 0x8002a700, reads 0, as in Spike).

## Checks done on this pair

`perl ../../../tools/check_files.pl access.txt mem.txt` (2026-12-17, on this machine): `status=OK (with gaps: they read 0,
as in Spike)`: 140 538 accesses, 110 361 loads checked, 0 value mismatches, 1 gap load.

Simulation in the run that produced it (Icarus, cache_v7_freeze copy of the cache, L2 latency 7, AXI read / write latency 1):

| | prefetch off | prefetch on |
|---|---|---|
| result | TEST PASSED | TEST PASSED |
| loads checked / mismatches | 110 361 / 0 | 110 361 / 0 |
| cycles after reset | 207 172 | 206 961 |
| miss ratio (merged + miss) | 0.073 % | 0.053 % |
| AXI line reads | 54 | 59 |
| reads of lines not in mem.txt (zeros) | 12 | 17 |

### Run on cache_v8 (victim-slot fix), 2026-12-17

test_dose_4 run 49976907866 (`trace_tb.yml`, input cache_dir = cache_v8, commit 5c9c852; branch results-trace-tb):
**TEST PASSED** with PF 0 and PF 1: 110 361 loads checked, 0 mismatches, 0 AXI protocol errors, mem_err 0; 207 172 / 206 961
cycles and miss ratio 0.073 / 0.053 %, the same as the cache_v7_freeze run above. Victim-cache hits are 0 % in this trace
(only 54 lines are used), so CoreMark does not exercise the victim-slot path that the fix changes; it shows the fix
changes nothing on this traffic.

## Using it

From `trace_tb/` (full commands for Icarus, Verilator and xsim in `../../../README.md`):
```
mkdir -p run && cp data/coremark/cva6_80000000/access.txt data/coremark/cva6_80000000/mem.txt run/
cd run && vvp -n ../tb.vvp +ACCESS_FILE=access.txt +MEM_FILE=mem.txt
```
For another program, make the two files the same way (README section "Making the two files for any benchmark").
