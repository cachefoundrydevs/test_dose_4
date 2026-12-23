#!/usr/bin/env bash
set -uo pipefail
V9=$(cd "$(dirname "$0")/.." && pwd)
SRC=$(cd "$V9/../cache_v8_nc_free" && pwd)
export V8; V8=$(cd "$V9/../cache_v8" && pwd)
MODE=${1:?first argument: before or after}
case "$MODE" in
    before) RTL=$SRC/rtl; LIST=$V9/sim/tests_f1_before.txt;;
    after)  RTL=$V9/rtl;  LIST=$V9/sim/tests_f1.txt;;
    *) echo "first argument must be before or after"; exit 2;;
esac
OUT=${OUT:-$V9/sim_out}
mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd)
export DEBUG_RERUN=0 TIMEOUT=${TIMEOUT:-1800}
unset NCF                                     # the overlay itself is the default NCF ("..")
command -v iverilog >/dev/null || { echo "iverilog not found"; exit 1; }
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
TREE=$WORK/f1_$MODE; RES=$OUT/f1_$MODE
mkdir -p "$TREE"
cp -r "$SRC/cache_for_vivado" "$SRC/wrapper" "$SRC/L2_port_arbiter" "$TREE/" || exit 1
cp -r "$RTL" "$TREE/rtl" || exit 1
cp "$V9"/tb/tests/*.v "$TREE/cache_for_vivado/tb/tests/" || exit 1
rm -rf "${RES:?}"
bash "$TREE/cache_for_vivado/scripts/run_icarus_sim.sh" file "$LIST" --out "$RES"
grep -H "^RESULT\|^HANG\|^TEST " "$RES"/*/run.log 2>/dev/null | sed "s#^$OUT/##"
want=$(tr -d '\r' < "$LIST" | grep -vc '^[[:space:]]*\(#\|$\)')
passed=$(grep -c '^PASS ' "$RES/summary.txt" 2>/dev/null)
if [ "$want" -gt 0 ] && [ "$want" = "${passed:-0}" ]; then
    echo "CACHE_V9 F1 $MODE: OK ($passed of $want)"; exit 0
fi
echo "CACHE_V9 F1 $MODE: NOT OK (${passed:-0} of $want passed)"; exit 1
