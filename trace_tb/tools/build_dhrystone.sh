#!/usr/bin/env bash
# ======================================================================================================================
# build_dhrystone.sh - build the classic Dhrystone benchmark of riscv-tests as a bare-metal RV64IM ELF for trace_tb
# ======================================================================================================================
# IN SIMPLE WORDS
#   riscv-tests (github.com/riscv-software-src/riscv-tests) carries Dhrystone 2.1 with its own start-up code (crt.S),
#   system calls (syscalls.c: printf, strcpy, strcmp, exit through tohost) and linker script (test.ld: code at
#   0x80000000, tohost / fromhost in their own section). This script builds exactly that program with the flags of the
#   riscv-tests Makefile, but for RV64IM without compressed instructions (spike2trace.pl decodes 32-bit encodings only)
#   and without floating point. The result runs on Spike like the CVA6 CoreMark ELF of data/coremark/cva6_80000000, so the same
#   trace steps (same_binary_compare/common/spike_trace.sh, tools/elf2mem.pl, tools/check_files.pl) make its
#   ACCESS and MEM files.
#
#   Dhrystone does NUMBER_OF_RUNS = 500 runs (riscv-tests default, dhrystone.h). Before the timed loop it prints nothing
#   (debug_printf is empty); the first printf, which is the first store to tohost and the point where spike_trace.sh
#   cuts the log, comes after the loop. So the trace holds the start-up, all 500 runs and the result computation.
#
# USAGE    build_dhrystone.sh <compiler prefix> <output folder> [riscv-tests checkout]
#            compiler prefix: e.g. /opt/xpack/bin/riscv-none-elf-  (gcc, objdump, size are taken from it)
#            without a riscv-tests checkout, the pinned commit is cloned into <output folder>/riscv-tests
# ENV      RISCV_TESTS_COMMIT (default below), MARCH (rv64im_zicsr_zifencei), MABI (lp64),
#          LINK_SCRIPT (default riscv-tests benchmarks/common/test.ld = code at 0x8000_0000; trace_tb/tools/dhrystone_rom_20000.ld =
#          ROM 0x10000 + SRAM 0x20000)
# OUTPUTS  <out>/dhrystone.elf, dhrystone.dump (disassembly), build_info.txt (compiler, commit, flags, size)
# EXAMPLE  bash trace_tb/tools/build_dhrystone.sh $HOME/xpack/bin/riscv-none-elf- out/dhrystone
#          then, as in ci/dhrystone_trace.yml:
#          SPIKE=$HOME/spike/bin/spike bash same_binary_compare/common/spike_trace.sh out/dhrystone/dhrystone.elf out/trace coremark_trace/tools
# ======================================================================================================================
set -euo pipefail
PREFIX=${1:?usage: build_dhrystone.sh <compiler prefix> <output folder> [riscv-tests checkout]}
OUT=${2:?usage: build_dhrystone.sh <compiler prefix> <output folder> [riscv-tests checkout]}
RISCV_TESTS=${3:-}
RISCV_TESTS_COMMIT=${RISCV_TESTS_COMMIT:-61d7d4863db26c864aeeb84c8381b614b762085e}   # riscv-tests master, 2026-12-17
MARCH=${MARCH:-rv64im_zicsr_zifencei}    # no C (32-bit encodings only), no F / D, no A
MABI=${MABI:-lp64}
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)

# ---- the sources (pinned commit; the env submodule holds encoding.h, used by crt.S and util.h) ----
if [ -z "$RISCV_TESTS" ]; then
    RISCV_TESTS="$OUT/riscv-tests"
    rm -rf "$RISCV_TESTS"
    git clone -q https://github.com/riscv-software-src/riscv-tests.git "$RISCV_TESTS"
    git -C "$RISCV_TESTS" checkout -q "$RISCV_TESTS_COMMIT"
    git -C "$RISCV_TESTS" submodule update -q --init env
fi
BENCH="$RISCV_TESTS/benchmarks"
[ -f "$BENCH/dhrystone/dhrystone_main.c" ] || { echo "ERROR: no $BENCH/dhrystone/dhrystone_main.c"; exit 1; }

# ---- compile and link: the flags of benchmarks/Makefile (RISCV_GCC_OPTS, RISCV_LINK_OPTS, incs) ----
GCC_OPTS="-U_FORTIFY_SOURCE -DPREALLOCATE=1 -mcmodel=medany -static -std=gnu99 -O2 -ffast-math -fno-common
          -fno-builtin-printf -fno-tree-loop-distribute-patterns -Wno-implicit-int -Wno-implicit-function-declaration"
LINK_SCRIPT="${LINK_SCRIPT:-$BENCH/common/test.ld}"   # riscv-tests test.ld (0x8000_0000); tools/dhrystone_rom_20000.ld for the SoC map
LINK_OPTS="-static -nostdlib -nostartfiles -lm -lgcc -T $LINK_SCRIPT"
INCS="-I$RISCV_TESTS/env -I$BENCH/common -I$BENCH/dhrystone"
# shellcheck disable=SC2086   (the option lists are meant to split into words)
"${PREFIX}gcc" $INCS $GCC_OPTS -march="$MARCH" -mabi="$MABI" -o "$OUT/dhrystone.elf" \
    "$BENCH"/dhrystone/*.c "$BENCH"/common/*.c "$BENCH"/common/*.S $LINK_OPTS
"${PREFIX}objdump" -d "$OUT/dhrystone.elf" > "$OUT/dhrystone.dump"

# ---- record what was built ----
{
    echo "program      : Dhrystone 2.1 (riscv-tests benchmarks/dhrystone), NUMBER_OF_RUNS 500"
    echo "riscv-tests  : $(git -C "$RISCV_TESTS" rev-parse HEAD 2>/dev/null || echo "$RISCV_TESTS (not a git checkout)")"
    echo "compiler     : $("${PREFIX}gcc" --version | head -1)"
    echo "march / mabi : $MARCH / $MABI"
    echo "gcc options  : $(echo $GCC_OPTS)"
    echo "link options : -static -nostdlib -nostartfiles -lm -lgcc -T $(basename "$LINK_SCRIPT")"
    echo "size         :"
    "${PREFIX}size" "$OUT/dhrystone.elf" | sed 's/^/  /'
    echo "compressed instructions in the disassembly: $(grep -cE '^\s+[0-9a-f]+:\s+[0-9a-f]{4}\s' "$OUT/dhrystone.dump" || true)"
} | tee "$OUT/build_info.txt"
