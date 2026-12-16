# trace_tb: one testbench for any benchmark (two text files in, cache checked through AXI)

**The testbench reads two text files. The ACCESS file lists the program's loads and stores in program order. The MEM file
says what memory holds at the start. The cache gets every line it misses from an AXI memory model filled from the MEM
file. To test another benchmark you only swap the two files; the testbench stays the same.**

Made 2026-12-16. It does not change the cache (`../../cache_v8/`, read only) or the older CoreMark replay (`../coremark/`).
None of it has been run in a simulator yet: no simulator is installed on the machine where it was written. See
"Not yet checked" at the end.

## The picture

```
 access.txt ──> tb_trace_axi (plays the CPU)          mem.txt ──> axi_mem_slave_file (plays the DRAM)
                 sends loads / stores in order                     line reads, write-backs, NC beats
                 checks every load value                           answered from / written into the table
                        │                                                   ▲
                        ▼                                                   │ one AXI4 port
                 dcache_v7_v14_compat (L2_MODEL = 0) ───────────────────────┘
                 = l1d_top + 4 dummy L2 banks (AXI bridges) + AXI merge
```

Think of a library. The ACCESS file is the list of books a reader asks for, in order. The MEM file is the stock in the
store room on day one. The cache is the small shelf at the desk. When a book is not on the shelf, the clerk fetches it
from the store room over the AXI road. The testbench checks that the reader always gets the right page.

## File 1: the ACCESS file (order of the accesses)

There is one access per line, in program order. Fields are separated by spaces, and numbers are hex unless the table
says otherwise:

```
<L|S> <address> <size> <data> <pc> <cacheable> <check>
```

| field | meaning |
|---|---|
| `L` / `S` | load or store (`l` / `s` also accepted) |
| address | byte address (hex) |
| size | decimal `0` 1 byte, `1` 2 bytes, `2` 4 bytes, `3` 8 bytes; the access must stay inside one 64-byte line |
| data | store: the data (low bytes). Load: the value the load must return (low bytes; the cache zero-extends) |
| pc | the instruction address (trains the prefetchers; any value is fine) |
| cacheable | `1` cacheable, `0` non-cacheable (NC, e.g. a UART) |
| check | `1` compare the load value, `0` do not (e.g. a load to x0) |

Lines starting with `#` and empty lines are skipped. Text after the 7 fields on the same line is ignored. Example:

```
# kind addr     size data             pc       C chk
L 80001010 2 000000000000002a 80000104 1 1
S 8002a830 3 1122334455667788 80000114 1 1
L 8002a834 2 0000000011223344 80000118 1 1
S 10001000 0 0000000000000041 80000120 0 1
```

This is exactly the format `tools/spike2trace.pl` writes (the same file `trace.txt` the older CoreMark replay uses).

## File 2: the MEM file (what memory gives when the cache asks)

There is one 64-byte memory line per text line:

```
<line address hex> <line data hex>
```

- The line address is 64-byte aligned (`80001000`, `80001040`, ...).
- The line data is the 64 bytes written as **one little-endian number, most significant digit first**. Byte 63 of the
  line comes first and byte 0 (the byte AT the line address) comes last. This is the same order as the AXI data bus
  (byte k = bits [8k+7:8k]) and the same as `bin2linehex.pl`. With fewer than 128 digits the missing digits on the left
  are zeros, so `80001000 2a` means "byte 0x80001000 = 0x2a, the rest of the line is 0".
- Lines starting with `#` are comments.

Example (shortened):
```
# MEM file for tb_trace_axi, made by elf2mem.pl from coremark.elf
80000000 00000813000007930000071300000693 ... 0000009300000113 ...
80001000 ... 000000000000002a
```

**What the AXI memory does with it**

| cache asks (AXI) | memory answers |
|---|---|
| line read (AR len 3, size 4, 4 beats of 16 bytes) | the 64 bytes of that line, beat 0 = bytes 0..15, after `MEM_READ_LATENCY` cycles |
| write-back (AW len 3 + 4 W beats) | writes the bytes whose strobe is 1; a later read sees the new bytes |
| NC read / write (len 0, one beat) | the 16-byte block holding the address; the bytes sit on the lanes of the address |
| NC store to the UART address (`+UART_ADDR`, default 0x10001000) | also written to memory, and the byte is appended to `uart_out.txt` |
| a line that the MEM file does not have and nothing has written yet | zeros. It is counted ("unknown-line read bursts") and the first 10 are printed as a WARNING |

Unknown lines are a warning, not an error. Spike's memory also starts at zero, so the data still matches. For
CoreMark you WILL see some: the stack (around 0x8002a800) is not in the ELF. `+STRICT_MEM` turns them into a failure.
`elf2mem.pl --fill 0x80000000:0x100000` writes zero lines for a whole window, if you want them gone.

How addresses map: the model keeps a table of `MEM_LINES` slots (default 65536 lines = 4 MiB). The slot is found from a
hash of the line address; the full line address is stored with each slot, so any 64-bit address works. A write to a
new line takes a new slot. If the table is full, the run stops with a message; compile with `-DMEM_LINES=262144` or
another power of two.

## Making the two files for any benchmark

1. **MEM file from the ELF** (pure perl, no RISC-V tools):
   ```
   perl tools/elf2mem.pl program.elf mem.txt
   ```
   It writes every PT_LOAD segment (file bytes, then zeros up to the memory size = BSS), aligned to 64-byte lines,
   sorted by address. RV64 or RV32, little endian.
2. **ACCESS file from Spike** (the RISC-V ISA simulator runs the program and logs every load and store):
   ```
   bash ../same_binary_compare/common/install_spike.sh $HOME/spike      # pinned commit 129eaa19 (once)
   $HOME/spike/bin/spike --isa=rv64imafdc_zicsr_zifencei -m0x80000000:0x10000000 \
         --log-commits --log=spike.log program.elf                     # for ELFs linked at 0x80000000
   perl tools/spike2trace.pl spike.log access.txt
   ```
   The program must be built without compressed instructions (no `c` in `-march`), because `spike2trace.pl` decodes
   32-bit encodings only. A better route that does the same plus safety checks is
   `bash ../same_binary_compare/common/spike_trace.sh program.elf out tools`. It cuts the log at the program's
   `tohost` store and checks that no memory access was lost. Its `out/trace.txt` is an ACCESS file, but delete its
   last line (`S 800fffc0 3 0000000000000003 0 1 1`, the old bench's END marker); this testbench adds its own.
   For the original bare-metal CoreMark port (ROM 0x10000) the Spike memory flags are in `../coremark/README.md`.
3. **Check the pair before a long run**:
   ```
   perl tools/check_files.pl access.txt mem.txt
   ```
   It checks the format of both files, then replays the accesses on a byte memory in perl: MEM file first, stores in
   order, and every checked load must read its value. If this fails, the files do not belong together (wrong ELF,
   wrong byte order) and the simulation would fail for a reason that is not the cache. It also lists "gaps": loads of
   bytes that are neither in MEM nor stored earlier. They read 0. Exit code 0 means usable, 1 means errors.

A trace from another source (another ISA simulator, a hand-written test) works the same way. Write the two files in
the formats above.

Ready-made data: `data/coremark_cva6/mem.txt`, the MEM file of CVA6's CoreMark (rv64im) used in the four-way comparison
(`../same_binary_compare/`). It has 618 lines, from 0x80000000 to 0x8000a83f. The rebuilt image has sha256
12b31438...5335, the same value `hash_binary.sh` gives. Its ACCESS file needs Spike, so it is not stored here; the
workflow `ci/trace_tb.yml` makes it. Golden counts of that trace: 110 361 loads and 30 177 stores.

## Running it

Run the commands from this folder (`trace_tb/`). They compile the cache from `../../cache_v8` (list `wrapper/files.f`):

```
V=../../cache_v8
FILES=$(perl -ne 's/\r//; s/\s*\/\/.*//; s/^\s+|\s+$//g; print "'$V'/$_\n" if m{^(rtl|dummy_l2|wrapper)/\S+\.v$}' $V/wrapper/files.f)
TB="tb/axi_mem_slave_file.v tb/l1d_hit_monitor.v tb/tb_trace_axi.v"
mkdir -p run && cp access.txt data/coremark_cva6/mem.txt run/
```

**Icarus** (version 11 or newer):
```
iverilog -g2012 -I$V/rtl/include -DHITMON_NO_STOP -DPF=1 -s tb_trace_axi -o tb.vvp $FILES $TB
cd run && vvp -n ../tb.vvp +ACCESS_FILE=access.txt +MEM_FILE=mem.txt
```

**Verilator** (5.x):
```
verilator --binary --timing -j 2 -Wno-fatal -Wno-lint -Wno-style -Wno-UNOPTFLAT -Wno-MULTIDRIVEN -Wno-BLKANDNBLK \
    -I$V/rtl/include +define+HITMON_NO_STOP +define+PF=1 --top-module tb_trace_axi -Mdir obj_dir $FILES $TB
cd run && ../obj_dir/Vtb_trace_axi +ACCESS_FILE=access.txt +MEM_FILE=mem.txt
```

**Vivado xsim** (run inside `run/` with the same `$FILES` list, so nothing is written into the read-only `cache_v8/`):
```
cd run
xvlog -i ../$V/rtl/include -d HITMON_NO_STOP -d PF=1 $(echo $FILES | sed "s#$V#../$V#g") $(echo $TB | sed "s#tb/#../tb/#g")
xelab tb_trace_axi --timescale 1ns/1ps -s tb_trace_axi_sim
xsim tb_trace_axi_sim -R -testplusarg ACCESS_FILE=access.txt -testplusarg MEM_FILE=mem.txt
```
(`xvlog -i` is the include folder. Do not compile with `-f $V/wrapper/files.f` from inside `cache_v8/`: xsim would write
`xsim.dir`, logs and the result files there.)

### Settings

| setting | how | default | meaning |
|---|---|---|---|
| `PF` | define (`-DPF=0`) | 1 | 1 = prefetch unit built and on, 0 = not built |
| `L2LAT` | define | 7 | latency of the dummy L2 banks (`L2_LATENCY`) |
| `MEM_LINES` | define | 65536 | slots of the AXI memory table (power of two) |
| `MON_MARK_ADDR` | define, or parameter `MON_MARK` | 0x3FFC0 | hit monitor marker address (data 1 = timed window start, 2 = stop, 3 = END) |
| `HITMON_NO_STOP` | define | must be set | else the hit monitor stops the run before the summary |
| `+ACCESS_FILE=` / `+MEM_FILE=` | plusarg | access.txt / mem.txt | the two files |
| `+MAX_INFLIGHT=` | plusarg | 8 | requests in flight (1..8, one idx each) |
| `+MEM_READ_LATENCY=` / `+MEM_WRITE_LATENCY=` | plusarg | 1 / 1 | AXI memory: AR to first R beat, last W to B |
| `+HANG_CYCLES=` / `+MAX_CYCLES=` | plusarg | 20000 / 200000000 | hang detection, run limit |
| `+STRICT_MEM` | plusarg | off | unknown-line reads fail the test |
| `+UART_ADDR=` / `+UART_FILE=` | plusarg | 10001000 / uart_out.txt | UART byte address, output file |
| `+PROGRESS_EVERY=` / `+MEM_WARN_LIMIT=` | plusarg | 20000 / 10 | progress print, unknown-line warnings printed |

Latency of a miss: the dummy L2 bank holds a line answer at least `L2LAT` cycles. The path bridge, merge, AXI memory
and back takes its own cycles plus `MEM_READ_LATENCY`. The cache sees about the larger of the two. To model a DRAM,
set for example `+MEM_READ_LATENCY=100`.

## What is checked

| check | result if wrong |
|---|---|
| every answer carries the idx of a waiting request | `ERROR EXTRA ANSWER` |
| load answer for a load, store acknowledge for a store | `ERROR KIND` |
| load value (check = 1) = value in the ACCESS file (low bytes of the size) | `ERROR DATA` |
| every request is answered; no answer for `HANG_CYCLES` while requests wait | `ERROR HANG` with the waiting list |
| ACCESS file lines are well formed | `ERROR ACCESS FILE` |
| MEM file opens and is well formed | `ERROR MEM FILE`, the run stops before reset ends |
| AXI rules seen by the memory: INCR bursts, size not wider than the bus, WLAST on the last beat | `ERROR AXI PROTOCOL` |
| the cache's sticky AXI error (`mem_err`) stays 0 | counted in the verdict |

At the end the testbench prints the AXI memory summary (bursts, beats and bytes read and written, lines from the file
and lines made by writes, unknown-line reads, UART characters). Then it prints its own summary (accesses, loads checked,
mismatches, cycles), then `TEST PASSED` or `TEST FAILED: <reason>` as the last line. The hit monitor writes
`v8_hit_miss_report.txt`, with hit, victim-cache hit, merged and miss counts for loads and stores. If the ACCESS file
has no END marker store (data 3 to `MON_MARK`), the testbench sends one after the last answer, so the counts cover
every access. It is sent as a non-cacheable store, so it causes no line read and no unknown-line warning. The summary says "1 END marker store added".

## Files

| path | what |
|---|---|
| `tb/tb_trace_axi.v` | the top: CPU driver and checker, DUT, AXI memory, hit monitor |
| `tb/axi_mem_slave_file.v` | AXI4 slave memory loaded from the MEM file (reads in order, one write at a time, UART log) |
| `tb/l1d_hit_monitor.v` | byte copy of `../coremark/tb/l1d_hit_monitor.v` |
| `tools/elf2mem.pl` | ELF to MEM file |
| `tools/spike2trace.pl` | byte copy of `../coremark/tools/spike2trace.pl` (Spike log to ACCESS file) |
| `tools/check_files.pl` | format check and perl replay of an ACCESS + MEM pair |
| `data/coremark_cva6/mem.txt` | MEM file of CVA6's CoreMark rv64im (from branch results-cva6-trace, ELF sha256 068bdf9e...) |
| `ci/trace_tb.yml` | GitHub workflow for the public test repository: Spike, ACCESS + MEM files, pair check, Icarus PF 0 / 1 |

## Limits

- At most 8 requests in flight (3-bit idx of the wrapper). Plain loads and stores only: no atomics, flush or clean.
- The AXI memory answers reads in the order it took them and takes one write at a time. It has no random gaps and
  never answers with an error, so it does not stress the merge's out-of-order or backpressure paths. A read that
  overlaps a write the cache has not finished (no B yet) gets the bytes present when its beat is sent.
- NC accesses are memory as well, so a load from the UART address returns the last byte stored there. Spike also
  treats that range as RAM when run with the flags above.
- The CI workflow uses the public `cache_v7_freeze` copy. It equals cache_v8 except for `l1d_mshr_entry.v`
  (`../README.md`).
- ACCESS and MEM lines are read with `$fgetc` / `$fscanf`. The MEM data is read with `%h` into a 512-bit register.
  File names can be at most 256 characters.

## Not yet checked (needs a simulator)

The Verilog was written and checked only by reading and by perl scripts: modules defined once, every instance port
exists, `begin`/`end` and bracket balance. Things only a simulator can show:
1. Whether Verilator and xsim accept `$fscanf("%h")` into the 512-bit register, `$ungetc`, and `$fgetc` at the end of
   the file (Icarus is the most likely to work first).
2. The real compile warnings, for example widths and the missing `timescale` in the cache files.
3. The first run of CoreMark: PASS, the hit rates and the unknown-line count (expected: the stack lines only). For comparison, the older line-model replay of the same CVA6 CoreMark trace (branch
   results-cva6-trace, Icarus) gave 99.927 % hits with the prefetcher off and 99.948 % with it on, at 206 854 / 206 683
   cycles. Hits should be about the same; cycles will differ, because every miss now goes over AXI.
