#!/usr/bin/env bash
# ======================================================================================================================
# run_v8_suites.sh - run the test material that ALREADY exists for the NC-free cache, from this folder, without copying it:
#   trace   the CoreMark trace test bed ../trace_tb_nc_free (tb_trace_axi_ncf; 4bank and single_l2 setups, pf 0 / 1)
#           xsim:   vivado -mode batch -source ../trace_tb_nc_free/vivado/run_xsim.tcl -tclargs <config> <data> <pf> <new|ref>
#           icarus: bash ../trace_tb_nc_free/scripts/run_icarus.sh <config> <data> <pf> <new|ref>
#   equiv   the old-vs-new cycle-equivalence runs of ../sim_ci/public (tb_nc_free_equiv, reference cache_v8 vs NC-free cache,
#           every l1d_top output pin compared each cycle). ICARUS ONLY (the scripts call iverilog / vvp). The public scripts
#           expect the layout of the public test repository, so a folder of symbolic links is built first (STAGE, below).
#   lint    Verilator lint of the new and reference cache (../sim_ci/public/scripts/run_lint.sh), only when verilator is found.
# The lines to run are in sim/v8_trace_runs.list and sim/v8_equiv_runs.list (format in each file).
#
# USAGE (from anywhere; Linux workstation)
#   bash scripts/run_v8_suites.sh [xsim|icarus] [trace] [equiv] [lint]     # default: xsim trace (+ equiv with icarus if found)
#   bash scripts/run_v8_suites.sh xsim trace                 # the 4 CoreMark trace runs in Vivado xsim
#   bash scripts/run_v8_suites.sh icarus trace equiv         # trace runs and the 11 equivalence runs in Icarus
# ENVIRONMENT
#   NCF (default ..) the NC-free cache folder   SRC (default ../..) src_development   VIVADO_SETTINGS  path of settings64.sh
#   TRACE_DATA  data folder of the trace runs (access.txt + mem.txt), default
#               ../../cache_v8_simulation_test/trace_tb/data/coremark/rom_20000 (CoreMark, SoC map, 511 NC UART stores)
#   EQUIV_CYCLES  cycles per equivalence run (default 200000, as the CI)   EQUIV_TIME_LIMIT  seconds per run (default 19000)
#   JOBS  equivalence runs at the same time (default 4; each run is two vvp processes)
# OUTPUT   sim_v8_suites/RUN_<sim>_<date>/: summary.txt (one PASS / FAIL / INCOMPLETE line per run), trace_*/ (verdict, logs,
#          hit / miss report), equiv_*/ (result.txt, compare.txt, key lines), lint/ ; console lines as each run ends.
#          The trace test bed also keeps its own copies in ../trace_tb_nc_free/run/ (Icarus) or run_xsim/ (xsim), git-ignored there.
# PASS RULE  trace: verdict line "TEST PASSED"; equiv: result line "PASS" (dumps identical, self-check passed); lint: "PASS".
# STATUS   written on a machine WITHOUT any simulator: syntax-checked with bash -n only, never run.
# ======================================================================================================================
set -uo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd); cd "$HERE" || exit 1
NCF=$(cd "${NCF:-..}" && pwd)                         # cache_v8_NC_unsupport
SRC=$(cd "${SRC:-$NCF/..}" && pwd)                    # src_development
TRACE_TB=$NCF/trace_tb_nc_free
PUBLIC=$NCF/sim_ci/public
TRACE_DATA=${TRACE_DATA:-$SRC/cache_v8_simulation_test/trace_tb/data/coremark/rom_20000}
SIM=""; DO_TRACE=0; DO_EQUIV=0; DO_LINT=0
for a in "$@"; do
    case "$a" in xsim|icarus) SIM=$a;; trace) DO_TRACE=1;; equiv) DO_EQUIV=1;; lint) DO_LINT=1;;
                 *) echo "run_v8_suites: unknown argument $a (xsim|icarus, trace, equiv, lint)"; exit 1;; esac
done
[ -z "$SIM" ] && SIM=xsim
if [ $DO_TRACE = 0 ] && [ $DO_EQUIV = 0 ] && [ $DO_LINT = 0 ]; then
    DO_TRACE=1; command -v iverilog >/dev/null 2>&1 && DO_EQUIV=1
fi
if [ "$SIM" = xsim ] && [ $DO_TRACE = 1 ] && ! command -v vivado >/dev/null 2>&1; then
    [ -n "${VIVADO_SETTINGS:-}" ] && source "$VIVADO_SETTINGS"
    command -v vivado >/dev/null 2>&1 || { echo "vivado not found: set VIVADO_SETTINGS=/path/to/settings64.sh"; exit 1; }
fi
if { [ "$SIM" = icarus ] && [ $DO_TRACE = 1 ]; } || [ $DO_EQUIV = 1 ]; then
    command -v iverilog >/dev/null 2>&1 || { echo "iverilog not found (the equivalence runs and the Icarus trace runs need it)"; exit 1; }
fi
STAMP=$(date +%Y%m%d_%H%M%S)
OUT=$HERE/sim_v8_suites/RUN_${SIM}_${STAMP}; mkdir -p "$OUT"
SUM=$OUT/summary.txt; : > "$SUM"
echo "run_v8_suites: sim $SIM, trace $DO_TRACE, equiv $DO_EQUIV, lint $DO_LINT; results in $OUT"
lines() { tr -d '\r' < "$1" | grep -v '^[[:space:]]*#' | grep -v '^[[:space:]]*$'; }

# ---------------------------------------------------------------- trace (CoreMark replay, trace_tb_nc_free) ----------
if [ $DO_TRACE = 1 ]; then
    [ -f "$TRACE_DATA/access.txt" ] && [ -f "$TRACE_DATA/mem.txt" ] || { echo "FAIL trace: no access.txt / mem.txt in $TRACE_DATA" | tee -a "$SUM"; DO_TRACE=0; }
fi
if [ $DO_TRACE = 1 ]; then
    while read -r config pf which plus; do
        which=${which:-new}
        name=trace_${config}_pf${pf}_${which}
        d=$OUT/$name; mkdir -p "$d"
        echo "START $name"
        if [ "$SIM" = xsim ]; then
            # run_xsim.tcl: positional arguments config, data, pf, new|ref, batch|gui, plusargs; run from the test bed folder
            ( cd "$TRACE_TB" && vivado -mode batch -nojournal -log "$d/vivado.log" -source vivado/run_xsim.tcl \
                  -tclargs "$config" "$TRACE_DATA" "$pf" "$which" batch $plus ) < /dev/null > "$d/console.txt" 2>&1   # stdin closed: the while loop reads the run list
            src=$TRACE_TB/run_xsim/${config}_$(basename "$TRACE_DATA")_pf${pf}_${which}
        else
            # shellcheck disable=SC2086   (plusargs split into words on purpose)
            bash "$TRACE_TB/scripts/run_icarus.sh" "$config" "$TRACE_DATA" "$pf" "$which" $plus < /dev/null > "$d/console.txt" 2>&1
            src=$TRACE_TB/run/${config}_$(basename "$TRACE_DATA")_pf${pf}_${which}
        fi
        for f in verdict.txt run.log simulate.log build.log build_info.txt v8_hit_miss_report.txt uart_out.txt; do
            [ -f "$src/$f" ] && cp "$src/$f" "$d/"
        done
        if grep -q '^TEST PASSED' "$d/verdict.txt" 2>/dev/null; then v="PASS $name: $(head -1 "$d/verdict.txt")"
        else v="FAIL $name: $(head -1 "$d/verdict.txt" 2>/dev/null || echo 'no verdict.txt (see console.txt)')"; fi
        echo "$v" | tee -a "$SUM"
    done < <(lines sim/v8_trace_runs.list)
    # a "new" and a "ref" run of the same setup must give the same hit / miss report (the NC-free cache is cycle-equivalent
    # for cacheable traffic; nc_free_sim rule); compared when both were run and passed
    for n in "$OUT"/trace_*_new; do
        r=${n%_new}_ref; [ -d "$r" ] || continue
        if [ -s "$n/v8_hit_miss_report.txt" ] && [ -s "$r/v8_hit_miss_report.txt" ]; then
            if diff "$r/v8_hit_miss_report.txt" "$n/v8_hit_miss_report.txt" > "${n}_vs_ref.diff"; then
                echo "PASS $(basename "$n") vs ref: hit / miss reports identical" | tee -a "$SUM"
            else echo "FAIL $(basename "$n") vs ref: hit / miss reports differ (${n}_vs_ref.diff)" | tee -a "$SUM"; fi
        fi
    done
fi

# ---------------------------------------------------------------- staging folder for the sim_ci/public scripts --------
# The public scripts take their paths from the root of the public test repository: cache_v8_nc_free/{rtl,wrapper,
# L2_port_arbiter,tb,scripts,ref_overlay}, cache_v8/, cache_v7_freeze/. Here these are symbolic links to the real folders.
stage() {
    STAGE=$OUT/stage; mkdir -p "$STAGE/cache_v8_nc_free/ref_overlay"
    ln -sfn "$NCF/rtl"                    "$STAGE/cache_v8_nc_free/rtl"
    ln -sfn "$NCF/wrapper"                "$STAGE/cache_v8_nc_free/wrapper"
    ln -sfn "$NCF/L2_port_arbiter"        "$STAGE/cache_v8_nc_free/L2_port_arbiter"
    ln -sfn "$PUBLIC/tb"                  "$STAGE/cache_v8_nc_free/tb"
    ln -sfn "$PUBLIC/scripts"             "$STAGE/cache_v8_nc_free/scripts"
    ln -sfn "$SRC/cache_v8/L2_port_arbiter" "$STAGE/cache_v8_nc_free/ref_overlay/L2_port_arbiter"   # reference arbiter (lint only)
    ln -sfn "$SRC/cache_v8"               "$STAGE/cache_v8"
    ln -sfn "$SRC/cache_v7_freeze"        "$STAGE/cache_v7_freeze"      # bench helpers: cache_for_vivado/tb/common
}

# ---------------------------------------------------------------- equiv (Icarus, two builds per run) ----------------
if [ $DO_EQUIV = 1 ]; then
    stage
    export EQUIV_TIME_LIMIT=${EQUIV_TIME_LIMIT:-19000}
    export STAGE OUT
    export EQUIV_CYCLES=${EQUIV_CYCLES:-200000}
    one_equiv() {   # one_equiv "<name> <defines...>"
        set -- $1; local name=$1; shift
        ( cd "$STAGE" && bash cache_v8_nc_free/scripts/run_equiv.sh "$name" "$OUT/equiv_$name" "$@" -DRUN_CYCLES="$EQUIV_CYCLES" ) \
            > "$OUT/equiv_${name}.console.txt" 2>&1
        local r; r=$(head -1 "$OUT/equiv_$name/result.txt" 2>/dev/null || echo "FAIL $name: no result.txt (see equiv_${name}.console.txt)")
        echo "$r"
    }
    export -f one_equiv
    lines sim/v8_equiv_runs.list | xargs -d '\n' -P "${JOBS:-4}" -I{} bash -c 'one_equiv "$@"' _ {} | tee -a "$SUM"
fi

# ---------------------------------------------------------------- lint (Verilator, optional) -------------------------
if [ $DO_LINT = 1 ]; then
    if command -v verilator >/dev/null 2>&1; then
        [ -n "${STAGE:-}" ] || stage
        ( cd "$STAGE" && bash cache_v8_nc_free/scripts/run_lint.sh "$OUT/lint" ) > "$OUT/lint.console.txt" 2>&1
        head -1 "$OUT/lint/result.txt" 2>/dev/null | tee -a "$SUM" || echo "FAIL lint: no result.txt" | tee -a "$SUM"
    else
        echo "SKIP lint: verilator not found" | tee -a "$SUM"
    fi
fi

echo "================ run_v8_suites RESULT ($SIM) ================"
cat "$SUM"
echo "passed: $(grep -c '^PASS' "$SUM")  failed: $(grep -c '^FAIL' "$SUM")  incomplete: $(grep -c '^INCOMPLETE' "$SUM")"
grep -q '^FAIL' "$SUM" && exit 1
exit 0
