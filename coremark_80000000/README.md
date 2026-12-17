# coremark/port_80000000: our CoreMark port in ONE RAM window from 0x8000_0000

**The same bare-metal CoreMark port as `../port` (crt0.S, core_portme.c / .h, unchanged and reused from there), with
everything in one RAM window from 0x8000_0000: the layout of the usual RISC-V benchmarks (CVA6's CoreMark), built with
our flow (same compiler, flags and CoreMark commit as the ROM build).**

| | `../port` (ROM build) | this folder |
|---|---|---|
| code, constants | ROM 0x0001_0000, 32 KB | RAM 0x8000_0000 (one window, 256 KB) |
| `.data`, `.bss`, stack | SRAM 0x0002_0000, 128 KB (`.data` copied from ROM by crt0.S) | the same RAM window (`.data` linked in place: crt0.S copies it onto itself) |
| hit-monitor marker | 0x0003_FFC0 | 0x8003_FFC0 (testbench: `-DMON_MARK_ADDR=64'h0000_0000_8003_FFC0`, or `tb_defines.txt` with run_xsim.tcl) |
| UART (non-cacheable) | 0x1000_1000 | 0x1000_1000 (unchanged) |
| Spike memory | `-m0x10000:0x8000,0x20000:0x20000,0x10001000:0x1000 --pc=0x10000` | `-m0x80000000:0x40000,0x10001000:0x1000 --pc=0x80000000` |
| trace_tb pair | `../../trace_tb/data/coremark/rom_20000/` | `../../trace_tb/data/coremark/rom_80000000/` |

Until 2026-12-17 (afternoon) this folder used ROM 0x8000_0000 + SRAM 0x8002_0000; changed to one RAM window on the
user's word ("make the rom_80000000 as one RAM window from 0x8000_0000").

| file | what |
|---|---|
| `link_80000000.ld` | one MEMORY region RAM 0x8000_0000, 256 KB - 128; sections as `../port/link.ld`, all in RAM |
| `build_80000000.sh` | made from `../port/build.sh` by substitution: linker script, marker address, source folder (`PORT_DIR`, default `../port`), tools folder (`TOOLS_DIR`, default `../tools`), image limit (the RAM window), and a last step that writes `build/mem.txt` (MEM file with line addresses from 0x8000_0000) |
| `../ci/coremark_80000000.yml` | GitHub workflow for the public test repository: build, Spike, ACCESS + MEM pair, pair check, trace_tb on cache_v8 PF 0 / 1, branch `results-coremark-80000000` |

Build by hand (RISC-V gcc on the PATH): `ITERATIONS=1 bash coremark/port_80000000/build_80000000.sh`
