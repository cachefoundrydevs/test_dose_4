# coremark/port_80000000: our CoreMark port linked in the 0x8000_0000 range

**The same bare-metal CoreMark port as `../port` (crt0.S, core_portme.c / .h, unchanged and reused from there), linked
at 0x8000_0000 instead of 0x10000, so our own build exists in both address ranges.**

| | `../port` (ROM build) | this folder (0x8000_0000 build) |
|---|---|---|
| ROM (code, constants, `.data` image) | 0x0001_0000, 32 KB | 0x8000_0000, 32 KB |
| SRAM (`.data`, `.bss`, stack) | 0x0002_0000, 128 KB | 0x8002_0000, 128 KB |
| hit-monitor marker | 0x0003_FFC0 | 0x8003_FFC0 (testbench: `-DMON_MARK_ADDR=64'h0000_0000_8003_FFC0`) |
| UART (non-cacheable) | 0x1000_1000 | 0x1000_1000 (unchanged) |
| Spike memory | `-m0x10000:0x8000,0x20000:0x20000,0x10001000:0x1000 --pc=0x10000` | `-m0x80000000:0x8000,0x80020000:0x20000,0x10001000:0x1000 --pc=0x80000000` |
| trace_tb pair | `../../trace_tb/data/coremark/rom_20000/` | `../../trace_tb/data/coremark/own_80000000/` (after the run) |

| file | what |
|---|---|
| `link_80000000.ld` | `../port/link.ld` with the two ORIGIN values changed (diff: 2 lines + 1 comment) |
| `build_80000000.sh` | made from `../port/build.sh` by substitution: linker script, marker address, source folder (`PORT_DIR`, default `../port`), tools folder (`TOOLS_DIR`, default `../tools`), and a last step that writes `build/mem.txt` (MEM file with line addresses from 0x8000_0000) |
| `../ci/coremark_80000000.yml` | GitHub workflow for the public test repository: build, Spike, ACCESS + MEM pair, pair check, trace_tb on cache_v8 PF 0 / 1, branch `results-coremark-80000000` |

Build by hand (RISC-V gcc on the PATH): `ITERATIONS=1 bash coremark/port_80000000/build_80000000.sh`
