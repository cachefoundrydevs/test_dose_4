#!/usr/bin/env bash
set -uo pipefail
V9=$(cd "$(dirname "$0")/.." && pwd)
SRC=$(cd "$V9/../cache_v8_nc_free" && pwd)
export V8; V8=$(cd "$V9/../cache_v8" && pwd)
MODE=${1:?first argument: before, after or regression}
OUT=${OUT:-$V9/sim_out}
mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd)
export DEBUG_RERUN=0 TIMEOUT=${TIMEOUT:-5400}
unset NCF                                     # the overlay itself is the default NCF ("..")
command -v iverilog >/dev/null || { echo "iverilog not found"; exit 1; }
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT

run_list() {   # run_list NAME RTL_DIR LIST: run LIST on RTL_DIR, results in OUT/NAME; fails when a test did not run
    local name=$1 rtl=$2 list=$3 tree=$WORK/$1 want got
    mkdir -p "$tree"
    cp -r "$SRC/cache_for_vivado" "$SRC/wrapper" "$SRC/L2_port_arbiter" "$tree/" || return 1
    cp -r "$rtl" "$tree/rtl" || return 1
    cp "$V9"/tb/tests/*.v "$tree/cache_for_vivado/tb/tests/" || return 1
    rm -rf "${OUT:?}/$name"
    bash "$tree/cache_for_vivado/scripts/run_icarus_sim.sh" file "$list" --out "$OUT/$name"
    want=$(tr -d '\r' < "$list" | grep -vc '^[[:space:]]*\(#\|$\)')
    got=$(grep -c '^\(PASS\|FAIL\) ' "$OUT/$name/summary.txt" 2>/dev/null)
    grep -H "^RESULT\|^TEST " "$OUT/$name"/tb_unaligned*/run.log 2>/dev/null | sed "s#^$OUT/##"
    [ "$want" -gt 0 ] && [ "$want" = "$got" ] || { echo "ERROR: $name: $got results for $want tests"; return 1; }
}
all_passed() { ! grep -q '^FAIL' "$OUT/$1/summary.txt"; }

case "$MODE" in
    before) run_list before "$SRC/rtl" "$V9/sim/tests_unaligned_before.txt" && all_passed before; rc=$?;;
    after)  run_list after  "$V9/rtl"  "$V9/sim/tests_unaligned.txt"        && all_passed after;  rc=$?;;
    regression)
        LIST=$SRC/cache_for_vivado/sim/tests_quick.txt; rc=0
        run_list regression_before "$SRC/rtl" "$LIST" || rc=1
        run_list regression_after  "$V9/rtl"  "$LIST" || rc=1
        grep '^PASS' "$OUT/regression_before/summary.txt" | awk '{print $2}' | sort > "$WORK/pass_before"
        grep '^PASS' "$OUT/regression_after/summary.txt"  | awk '{print $2}' | sort > "$WORK/pass_after"
        [ -s "$WORK/pass_before" ] || { echo "ERROR: no aligned test passes before the change"; rc=1; }
        broken=$(comm -23 "$WORK/pass_before" "$WORK/pass_after")
        [ -z "$broken" ] || { echo "ERROR: broken by the change: $broken"; rc=1; }
        echo "failing before the change: $(grep '^FAIL' "$OUT/regression_before/summary.txt" | awk '{print $2}' | tr '\n' ' ')"
        echo "failing after the change:  $(grep '^FAIL' "$OUT/regression_after/summary.txt"  | awk '{print $2}' | tr '\n' ' ')";;
    *) echo "first argument must be before, after or regression"; exit 2;;
esac
[ "$rc" = 0 ] && echo "CACHE_V9 $MODE: OK" || echo "CACHE_V9 $MODE: NOT OK"
exit "$rc"
