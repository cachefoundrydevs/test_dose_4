# coremark/rom_20000: ACCESS + MEM pair for trace_tb in the SoC memory map (ROM 0x10000, SRAM 0x20000, UART 0x10001000)

**The same benchmark as `../cva6_80000000/`, but built for the bare-metal SoC memory map: the program runs from a ROM at
0x10000, its data and stack live in an SRAM at 0x20000, and it prints over a UART at 0x10001000 (non-cacheable
stores). Copy `access.txt` and `mem.txt` into the run folder; nothing has to be built.**

| file | lines | what |
|---|---|---|
| `access.txt` | 74 926 | ACCESS file: 57 443 loads + 17 483 stores (511 of them non-cacheable UART stores), every load checked |
| `mem.txt` | 221 data lines (+ 3 comment lines) | MEM file: the ROM image, 0x10000 .. 0x1373f (14 144 bytes). The SRAM is not listed: it starts at zero, as on the hardware |

## Memory map of this build

| region | range | in this pair |
|---|---|---|
| ROM | 0x10000 .. 0x17fff (32 KB) | code + read-only data + the initial `.data` values; in `mem.txt`; read by loads (constant tables) |
| SRAM | 0x20000 .. 0x3ffff (128 KB) | `.data` (copied from the ROM by `crt0.S`, first lines of `access.txt`), `.bss`, stack (top near 0x3ff08) |
| hit-monitor marker | 0x3ffc0 (top of the SRAM) | stores of 1 / 2 / 3 = timed window start / stop / END (testbench default `MON_MARK_ADDR`) |
| UART | 0x10001000 | 511 non-cacheable 4-byte stores (the CoreMark report text) |

## Where the data comes from

| item | value |
|---|---|
| program | CoreMark (EEMBC sources at commit 96a71e47), port `coremark_trace/port/` of the public test repository test_dose_4: `crt0.S`, `link.ld`, `core_portme.c/.h`; rv64im_zicsr, `-O2`, 1 iteration; text 14 092, data 16, bss 2 096 bytes |
| ISA simulator | Spike, `--isa=rv64im_zicsr -m0x10000:0x8000,0x20000:0x20000,0x10001000:0x1000 --pc=0x10000 --log-commits` (385 000 log lines) |
| ACCESS file | `coremark_trace/tools/spike2trace.pl spike.log trace.txt`, used unchanged as `access.txt` |
| MEM file | `rom_image.hex` (`bin2linehex.pl`: one 64-byte line per text line, no address, line i = ROM address 0x10000 + 64 i) with the line address put in front of each line (2026-12-17) |
| run | test_dose_4 workflow `coremark_trace.yml`, run 49974061338, commit ec6b645 (2026-12-17): artifact `trace` (`trace.txt`, `port/build/rom_image.hex`, `out/`) |

## ACCESS file

Same format as `../cva6_80000000/README.md` (`<L|S> <address> <size> <data> <pc> <cacheable> <check>`). Here the
addresses are short, because the program sits low in memory:

```
L 13710 3 0000000100000001 1006c 1 1      crt0: read an initial .data word from the ROM
S 20000 3 0000000100000001 10070 1 1      ... and write it to the SRAM
...
S 10001000 2 0000000000000032 121bc 0 1  a UART character ("2"): non-cacheable (field 6 = 0)
...
S 3ffc0 3 0000000000000003 100ac 1 1      END marker for the hit monitor
```

### Contents in numbers

| | 1 byte | 2 bytes | 4 bytes | 8 bytes | total |
|---|---|---|---|---|---|
| loads (all cacheable) | 11 181 | 17 894 | 4 890 | 23 478 | 57 443 |
| stores, cacheable | 1 329 | 1 592 | 4 527 | 9 524 | 16 972 |
| stores, non-cacheable (UART) | | | 511 | | 511 |

- Cacheable addresses 0x12f28 .. 0x3ffc0: 1 945 different addresses (incl. the UART address) in 74 different 64-byte lines.
- Marker stores to 0x3ffc0: data 1 at line 3 288 (timed window starts), data 2 at line 72 073 (stops), data 3 at lines
  74 917 and 74 925 (END). The hit monitor therefore counts the timed CoreMark loop separately from start-up and report printing.
- Differences from `../cva6_80000000`: NC accesses (exercises the non-cacheable path through the AXI memory and
  `uart_out.txt`), a 32 KB code area + 128 KB data area instead of one RAM window, about half the accesses.

## Checks done on this pair

`perl ../../../tools/check_files.pl access.txt mem.txt` (2026-12-17, on this machine): `status=OK (with gaps: they read 0,
as in Spike)`: 74 926 accesses, 57 443 loads checked, 0 value mismatches, 511 non-cacheable, 1 gap load (line 281,
stack 0x3fe60, read before any store: 0, as in Spike).

The same trace (same CoreMark commit, same counts, identical first lines; dummy L2 line model instead of the AXI memory) passed the older replay
`coremark_trace/tb/tb_coremark_trace.v` in test_dose_4 (results-coremark 680c539, 2026-12-14: Icarus and Verilator, prefetch off and on). It has **not yet been run in trace_tb**.

## Using it

From `trace_tb/` (full commands in `../../../README.md`):
```
mkdir -p run && cp data/coremark/rom_20000/access.txt data/coremark/rom_20000/mem.txt run/
cd run && vvp -n ../tb.vvp +ACCESS_FILE=access.txt +MEM_FILE=mem.txt
```
`+UART_ADDR=10001000` is the default, so the CoreMark report appears in `run/uart_out.txt`. Expect "unknown-line" warnings
for SRAM lines read before they are written (stack, `.bss`): zeros, as on the hardware.
