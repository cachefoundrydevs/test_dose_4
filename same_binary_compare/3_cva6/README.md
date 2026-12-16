# Way 3: CVA6 (HPDcache), the ELF on the full core

**What it is.** The open-source CVA6 core at commit `2b5dbdf`, target `profile_perf64_axi` (RV64, AXI, write-back
HPDcache), in its Verilator TestHarness (Verilator 5.050, CVA6's own CI version). The HPDcache is shaped like ours by
default (64 KB, 4-way, 64-byte lines: a copy `profile_perf64_axi_ours` of the target); `--shape published` keeps the
target as published (32 KB, 8-way, 16-byte lines). A measurement-only patch counts the HPDcache events, the load port
and the committed instructions. The GIVEN ELF is run by calling the harness binary directly with the arguments cook.py
uses for a non-pk test (cook's run recipe only accepts programs built by cook's sw-compile).

## Inside
| Path | What |
|---|---|
| `run.sh` | the entry: ELF check, CVA6 tree, tools, config, harness build, run, counts |
| `config/cva6.conf` | commit, target, Verilator version, shape values, timeout |
| `config/dcache_shape.pl` | sets DcacheByteSize / SetAssoc / LineWidth in the target copy (each must match once) |
| `config/measurement.patch` | `git apply` patch (made from the test_dose_4 cva6_coremark.yml edits, checked to apply and reverse on 2b5dbdf): HPDcache event counters (`HPDCACHE-COUNTS`), load-port split (`HPDCACHE-LOADS`), commit counters (`COMMIT-COUNTS`), `top->final()` in the harness. Behaviour unchanged |
| `src/` | CVA6 2b5dbdf tree (reference copy, unchanged; see its own copy README) |
| `results/` | default output folder (`results/<date_time>/`), git-ignored; `work/` = clone and tools (git-ignored) |

## Run it alone
```
bash run.sh my.elf [--out DIR] [--shape ours|published] [--install-tools] [--source clone|src] [--cva6-dir DIR] [--rebuild]
```
Needs: git, python3 (+ venv; cook.py's packages are installed into `<tree>/.venv`), perl, make, a C++ compiler, and
for `--install-tools` the packages of CVA6's setup action:
`autoconf automake autotools-dev curl git libmpc-dev libmpfr-dev libgmp-dev gawk build-essential bison flex libfl-dev
texinfo gperf libtool patchutils bc zlib1g-dev device-tree-compiler libboost-regex-dev libboost-system-dev help2man`.
Source: by default a pinned clone in `work/cva6` (cook.py's git-dependencies and CVA6's vendored Spike need git; `src/`
has no `.git` and no `verif/core-v-verif`); the clone is compared with `src/` (`src_compare.txt`). `--source src` builds
from a copy of `src/` without git-dependencies (needs the CVA6 Spike libraries via `SPIKE_LIB_DIR`; untested).
The harness build takes ~30-60 min; it is reused while patch and shape are unchanged.

## Outputs
`verdict.txt` (`PASS 3_cva6 (64 KB / 4 / 64 B): *** SUCCESS *** (tohost = 0) after N cycles`; FAIL on FAILED, on a
non-zero exit code and on the timeout exit 124: a SIGTERM still prints SUCCESS), `counts.txt`, `elf_sha256.txt`,
`log.txt` (harness output), `counts_raw.txt` (the three `final` counter lines), `dcache_config.txt`, `build_info.txt`.

## Expected for the default binary (CVA6 CoreMark rv64im)
Our shape: SUCCESS after **556 613** cycles; COMMIT-COUNTS instr 723 827, loads 110 361, stores 30 177;
HPDCACHE-COUNTS read_req 111 488, read_miss **54**, write_req 30 177, write_miss **44**, on_hold 1, uncached 374;
HPDCACHE-LOADS ld_sent 111 818, ld_killed 0, ld_cacheable 111 444. **98 lines fetched.**
Published shape: 556 650 cycles, read_req 111 607, read_miss 195, write_miss 163: **358 lines** (`results-cva6` 5ff5587).
