#!/usr/bin/env bash
# build_80000000.sh - the same CoreMark port (../port: crt0.S, core_portme.c/.h), linked in the 0x8000_0000 range:
# ROM 0x8000_0000 32 KB, SRAM 0x8002_0000 128 KB, marker 0x8003_FFC0, UART 0x10001000 (non-cacheable, unchanged).
# Made from ../port/build.sh by substitution: only the linker script, the marker address, the source folder and the
# MEM file step at the end differ.
# Writes build/coremark.elf, .dump, .bin and build/rom_image.hex (512-bit lines for the dummy L2 line memory).
# Variables: RISCV_PREFIX (riscv64-unknown-elf-), ITERATIONS (1), MARCH (rv64im_zicsr), OPT (-O2), PORT_DIR (../port), TOOLS_DIR (../tools)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PORT="$(cd "${PORT_DIR:-$HERE/../port}" && pwd)"     # crt0.S, core_portme.c / .h of the original port (env PORT_DIR overrides)
TOOLS="$(cd "${TOOLS_DIR:-$HERE/../tools}" && pwd)" # bin2linehex.pl (env TOOLS_DIR overrides)
ROM_BASE=0x80000000
BUILD="$HERE/build"
RISCV_PREFIX="${RISCV_PREFIX:-riscv64-unknown-elf-}"
ITERATIONS="${ITERATIONS:-1}"
MARCH="${MARCH:-rv64im_zicsr}"
OPT="${OPT:--O2}"
CC="${RISCV_PREFIX}gcc"
mkdir -p "$BUILD"
[ -d "$BUILD/coremark/.git" ] || git clone --quiet https://github.com/eembc/coremark.git "$BUILD/coremark"
echo "CoreMark sources: $(cd "$BUILD/coremark" && git rev-parse HEAD)" | tee "$BUILD/coremark_commit.txt"
cp "$BUILD/coremark/barebones/ee_printf.c" "$BUILD/ee_printf.c"
perl -0pi -e 's/#error "You must implement the method uart_send_char to use this file!\\n";/soc_uart_putc(c);/' "$BUILD/ee_printf.c"
grep -q "soc_uart_putc(c);" "$BUILD/ee_printf.c" || { echo "ERROR: could not patch ee_printf.c"; exit 1; }
{ echo "void soc_uart_putc(char c);"; cat "$BUILD/ee_printf.c"; } > "$BUILD/ee_printf.tmp" && mv "$BUILD/ee_printf.tmp" "$BUILD/ee_printf.c"
FLAGS="-march=$MARCH -mabi=lp64 -mcmodel=medany $OPT -ffreestanding -fno-builtin-printf -nostdlib -nostartfiles -static -ffunction-sections -fdata-sections -Wl,--gc-sections -fno-tree-loop-distribute-patterns"
DEFS="-DITERATIONS=$ITERATIONS -DSIM_CONSOLE=1 -DUART_BASE=0x10001000UL -DMARK_ADDR=0x8003FFC0UL -DEE_TICKS_PER_SEC=25000000UL -DPERFORMANCE_RUN=1"
FLAGS_STR="\"$OPT -march=$MARCH ITERATIONS=$ITERATIONS\""
SRC_C="$BUILD/coremark/core_list_join.c $BUILD/coremark/core_main.c $BUILD/coremark/core_matrix.c $BUILD/coremark/core_state.c $BUILD/coremark/core_util.c $PORT/core_portme.c $BUILD/ee_printf.c"
"$CC" $FLAGS $DEFS -DFLAGS_STR="$FLAGS_STR" -I"$PORT" -I"$BUILD/coremark" -DMARK_ADDR_ASM=0x8003FFC0 -DUART_BASE_ASM=0x10001000 \
    -T "$HERE/link_80000000.ld" "$PORT/crt0.S" $SRC_C -o "$BUILD/coremark.elf"
"${RISCV_PREFIX}objdump" -d "$BUILD/coremark.elf" > "$BUILD/coremark.dump"
"${RISCV_PREFIX}objcopy" -O binary "$BUILD/coremark.elf" "$BUILD/coremark.bin"
"${RISCV_PREFIX}size" "$BUILD/coremark.elf"
if grep -E "\s(amo[a-z]+|lr|sc)\.(w|d)" "$BUILD/coremark.dump" >/dev/null; then echo "ERROR: atomic instructions in the code"; exit 1; fi
BIN_BYTES=$(stat -c %s "$BUILD/coremark.bin")
[ "$BIN_BYTES" -le 32768 ] || { echo "ERROR: image is $BIN_BYTES bytes, the ROM holds 32768"; exit 1; }
perl "$TOOLS/bin2linehex.pl" "$BUILD/coremark.bin" "$BUILD/rom_image.hex"
# MEM file for trace_tb: line address (ROM_BASE + 64 x line) in front of each 512-bit line
perl -ne 'BEGIN { $a = hex(shift) } s/\r?\n//; next unless /\S/; printf "%x %s\n", $a + 64 * $n++, lc $_' "$ROM_BASE" "$BUILD/rom_image.hex" > "$BUILD/mem.txt"
echo "done: $BIN_BYTES bytes, mem.txt $(wc -l < "$BUILD/mem.txt") lines from $ROM_BASE"
