#!/usr/bin/env bash
# run_sim.sh: run whole-cache tests with Vivado xsim or Icarus Verilog, in parallel, and dump everything needed to debug each failure.
# Normally called through the two wrappers run_vivado_sim.sh and run_icarus_sim.sh.
# Usage (from anywhere):
#   bash scripts/run_sim.sh xsim|icarus                                  # every line of sim/tests_quick.txt
#   bash scripts/run_sim.sh xsim "tb_l1d_random -d TINY -d SEED=5"       # ONE test line (quote it; defines as -d NAME[=VALUE])
#   bash scripts/run_sim.sh xsim file sim/tests_all.txt                  # another list
#   (cache_v8_NC_unsupport: ONE RTL set, "ncf" = ../rtl (NC-free cache) + ../../cache_v8 dummy L2 / merge; --rtl ncf is the default)
#   ... --out DIR                                                        # results in DIR (default sim_out/ or sim_out_icarus/)
# Environment:  JOBS = tests at the same time (default 16 for xsim, number of CPUs for icarus)   VIVADO_SETTINGS = path of settings64.sh
#               TIMEOUT = seconds per test (default 14400)   DEBUG_RERUN = 1 (default) re-run every FAILED test once more with waveforms
# Output: DIR/<test_name>/{compile.log,elab.log,run.log,result.txt,sim.f} for every test, DIR/summary.txt, DIR/files_sim.f,
#         and for every FAILED test DIR/<test_name>/debug/ (the failure dump, described in README.md).
# A test passes when run.log holds "TEST PASSED" and no failure marker (see scripts/common.sh, FAIL_MARKERS).
set -uo pipefail
export HERE=$(cd "$(dirname "$0")/.." && pwd)
cd "$HERE" || exit 1
source "$HERE/scripts/common.sh"
export SIM_NAME=${1:?first argument: xsim or icarus}; shift
case "$SIM_NAME" in xsim|icarus) ;; *) echo "first argument must be xsim or icarus"; exit 1;; esac
if [ "$SIM_NAME" = xsim ]; then
    if ! command -v xvlog >/dev/null 2>&1; then
        [ -n "${VIVADO_SETTINGS:-}" ] && source "$VIVADO_SETTINGS"
        command -v xvlog >/dev/null 2>&1 || { echo "xvlog not found: set VIVADO_SETTINGS=/path/to/settings64.sh (Vivado)"; exit 1; }
    fi
    OUT=sim_out; JOBS=${JOBS:-16}
else
    command -v iverilog >/dev/null || { echo "iverilog not found (sudo apt install iverilog)"; exit 1; }
    OUT=sim_out_icarus; JOBS=${JOBS:-$(nproc 2>/dev/null || echo 4)}
fi
LIST=sim/tests_quick.txt; ONE=""; export RTL_SET=ncf
while [ $# -gt 0 ]; do
    case "$1" in
        file) LIST=$2; shift 2;;
        --rtl) RTL_SET=$2; shift 2;;
        --out) OUT=$2; shift 2;;
        *) ONE=$1; shift;;
    esac
done
export TIMEOUT=${TIMEOUT:-14400} DEBUG_RERUN=${DEBUG_RERUN:-1}
mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd); export OUT
bash scripts/make_filelist.sh --rtl "$RTL_SET" --out "$OUT/files_sim.f" >/dev/null || exit 1
INC_X=""; INC_I=""; FILES=""
while read -r l; do
    case "$l" in
        ""|"#"*) continue;;
        -i*) d=${l#-i }; case "$d" in /*) ;; *) d=$HERE/$d;; esac; INC_X="$INC_X -i $d"; INC_I="$INC_I -I $d";;   # absolute NCF / V8 kept as they are
        /*) FILES="$FILES $l";;
        *) FILES="$FILES $HERE/$l";;
    esac
done < "$OUT/files_sim.f"
export INC_X INC_I FILES
if [ -n "$ONE" ]; then printf '%s\n' "$ONE" > "$OUT/single.txt"; LIST=$OUT/single.txt; fi

finish() {   # finish DIR: print the result line with the progress, record it for the counter
    local d=$1 name; name=$(basename "$d")
    echo "$name" >> "$OUT/.progress/done"; rm -f "$OUT/.running/$name"
    grep -q "^PASS" "$d/result.txt" && echo "$name" >> "$OUT/.progress/pass" || echo "$name" >> "$OUT/.progress/fail"
    local k p f now el eta; k=$(wc -l < "$OUT/.progress/done"); p=$(wc -l < "$OUT/.progress/pass" 2>/dev/null || echo 0); f=$(wc -l < "$OUT/.progress/fail" 2>/dev/null || echo 0)
    now=$(date +%s); el=$(( now - T0 )); eta=$(( k > 0 ? el * (TOTAL - k) / k : 0 ))
    printf "[%s/%s %3d%%] %s  | passed %s failed %s | elapsed %dm%02ds, ETA about %dm%02ds
" "$k" "$TOTAL" $(( 100 * k / TOTAL )) "$(cat "$d/result.txt")" "$p" "$f" $(( el / 60 )) $(( el % 60 )) $(( eta / 60 )) $(( eta % 60 ))
}

run_one() {   # run_one "<test line>"
    local line="$1" dir start
    parse_test_line "$line"
    dir=$OUT/$NAME; rm -rf "$dir"; mkdir -p "$dir"
    touch "$OUT/.running/$NAME"; echo "START $NAME  ($(( $(wc -l < "$OUT/.progress/done") )) of $TOTAL finished)"
    cp "$OUT/files_sim.f" "$dir/sim.f"; start=$(date +%s)
    if [ "$SIM_NAME" = xsim ]; then
        local sv=""; case "$SRC" in *.sv) sv="-sv";; esac
        ( cd "$dir" && xvlog $INC_X $DARGS_X $FILES > compile.log 2>&1 && xvlog $sv $INC_X $DARGS_X "$HERE/$SRC" >> compile.log 2>&1 ) \
            || { echo "FAIL $NAME (compile)" > "$dir/result.txt"; dump_failure "$dir" "$line"; finish "$dir"; return; }
        ( cd "$dir" && xelab -debug off -s snap -timescale 1ns/1ps "$T" > elab.log 2>&1 ) \
            || { echo "FAIL $NAME (elaborate)" > "$dir/result.txt"; dump_failure "$dir" "$line"; finish "$dir"; return; }
        ( cd "$dir" && timeout "$TIMEOUT" xsim snap -runall > run.log 2>&1 ); local rc=$?
    else
        iverilog -g2012 $INC_I $DARGS_I -s "$T" -o "$dir/sim.vvp" $FILES "$HERE/$SRC" > "$dir/compile.log" 2>&1 \
            || { echo "FAIL $NAME (compile)" > "$dir/result.txt"; dump_failure "$dir" "$line"; finish "$dir"; return; }
        ( cd "$dir" && timeout "$TIMEOUT" vvp -n sim.vvp > run.log 2>&1 ); local rc=$?
        rm -f "$dir/sim.vvp"
    fi
    judge_run "$dir"
    local secs=$(( $(date +%s) - start ))
    if [ "$rc" = 124 ]; then VERDICT=FAIL; WHY="timeout after ${TIMEOUT} s"; fi
    if [ "$VERDICT" = PASS ]; then echo "PASS $NAME (${secs} s)" > "$dir/result.txt"
    else
        echo "FAIL $NAME (run, ${secs} s: $WHY)" > "$dir/result.txt"
        dump_failure "$dir" "$line"
        if [ "$DEBUG_RERUN" = 1 ]; then bash "$HERE/scripts/rerun_debug.sh" "$RTL_SET" "$SIM_NAME" "$line" "$dir/debug/waves" > "$dir/debug/rerun.log" 2>&1 || true; fi
    fi
    finish "$dir"
}
export -f run_one finish parse_test_line judge_run dump_failure
export FAIL_MARKERS
# progress: counters in $OUT/.progress (done / pass / fail, one line per finished test), $OUT/.running/<test> while a test runs
rm -rf "$OUT/.progress" "$OUT/.running"; mkdir -p "$OUT/.progress" "$OUT/.running"; : > "$OUT/.progress/done"; : > "$OUT/.progress/pass"; : > "$OUT/.progress/fail"
export TOTAL=$(grep -v '^\s*#' "$LIST" | grep -v '^\s*$' | wc -l) T0=$(date +%s)
echo "running $TOTAL tests, $JOBS at the same time (sim $SIM_NAME, RTL set $RTL_SET); a line [k/N pct%] follows every finished test"
# heartbeat: every HEARTBEAT seconds (default 60) say how many tests are finished and which ones run now
( while sleep "${HEARTBEAT:-60}"; do
      k=$(wc -l < "$OUT/.progress/done"); [ "$k" -ge "$TOTAL" ] && break
      el=$(( $(date +%s) - T0 ))
      echo "[heartbeat ${el}s] $k/$TOTAL finished ($(( 100 * k / TOTAL ))%), running now: $(ls "$OUT/.running" 2>/dev/null | tr '\n' ' ')"
  done ) &
HB=$!
grep -v '^\s*#' "$LIST" | grep -v '^\s*$' | tr -d '\r' | xargs -d '\n' -P "$JOBS" -I{} bash -c 'run_one "$@"' _ {}
kill $HB 2>/dev/null; wait $HB 2>/dev/null
for d in "$OUT"/*/; do [ -f "$d/result.txt" ] && cat "$d/result.txt"; done | sort > "$OUT/summary.txt"
echo "================ RESULT (sim $SIM_NAME, RTL set $RTL_SET) ================"
cat "$OUT/summary.txt"
echo "passed: $(grep -c '^PASS' "$OUT/summary.txt")  failed: $(grep -c '^FAIL' "$OUT/summary.txt")"
