# coremark_trace

CoreMark (EEMBC) data accesses replayed into the D-cache SoC wrapper `cache_v7_freeze/wrapper/dcache_v7_v14_compat.v`
(cache + four dummy L2 banks with the L2 line model + AXI merge), with Verilator. No processor RTL is used.

1. `port/build.sh` builds CoreMark for a bare-metal RV64IM core (ROM 0x10000, SRAM 0x20000, UART 0x10001000) and the
   ROM image for the L2 line model (`tools/bin2linehex.pl`).
2. The Spike ISA simulator runs it with `--log-commits`; `tools/spike2trace.pl` turns the log into `trace.txt`
   (one load / store per line: address, size, data, PC, cacheable, check).
3. `tb/tb_coremark_trace.v` sends the accesses in program order (up to 8 in flight, obeys `stop`) and checks every
   answer: the idx must be waiting, load answer for a load and store acknowledge for a store, load data equal to the
   value Spike loaded. A request without an answer for 20000 cycles ends the run as a hang with the waiting requests.
   `tb/l1d_hit_monitor.v` counts hits, victim-cache hits, merged misses and misses per request.
4. Workflow `.github/workflows/coremark_trace.yml`, prefetcher off and on; results on branch `results-coremark`.
