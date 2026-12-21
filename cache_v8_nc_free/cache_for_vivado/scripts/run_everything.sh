#!/usr/bin/env bash
# ======================================================================================================================
# run_everything.sh - ONE command for the workstation: every test of this folder and the existing v8 material, one summary
#   step 1  static check            perl scripts/check_test_side.pl
#   step 2  whole-cache benches     bash scripts/sim_all.sh <SIM> <LIST>        (default LIST sim/tests_all.txt)
#   step 3  CoreMark trace runs     bash scripts/run_v8_suites.sh <SIM> trace    (../trace_tb_nc_free)
#   step 4  equivalence runs        bash scripts/run_v8_suites.sh icarus equiv   (../sim_ci/public; only when iverilog is found)
# A failing step does NOT stop the later ones; the summary lists every step.
# USAGE    bash scripts/run_everything.sh [xsim|icarus] [LIST]          e.g. bash scripts/run_everything.sh xsim sim/tests_quick.txt
# OUTPUT   sim_reports/EVERYTHING_<date>.txt (one line per step), plus the result folders of each step (named in the console)
# STATUS   written on a machine WITHOUT any simulator: syntax-checked with bash -n only, never run.
# ======================================================================================================================
set -uo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd); cd "$HERE" || exit 1
SIM=xsim; LIST=sim/tests_all.txt
for a in "$@"; do case "$a" in xsim|icarus) SIM=$a;; *) LIST=$a;; esac; done
mkdir -p sim_reports
SUM=sim_reports/EVERYTHING_$(date +%Y%m%d_%H%M%S).txt
: > "$SUM"
step() {   # step NAME COMMAND...: run, record PASS / FAIL with the exit code
    local name=$1; shift
    echo "================ $name: $* ================"
    "$@"; local rc=$?
    if [ $rc -eq 0 ]; then echo "PASS $name" >> "$SUM"; else echo "FAIL $name (exit $rc)" >> "$SUM"; fi
}
step static_check perl scripts/check_test_side.pl
step "benches ($SIM, $LIST)" bash scripts/sim_all.sh "$SIM" "$LIST"
# sim_all.sh exits 0 even when tests fail: take the verdict from its newest summary
last=$(ls -dt sim_reports/RUN_${SIM}_$(basename "$LIST" .txt)_* 2>/dev/null | head -1)
if [ -n "$last" ] && grep -q '^FAIL' "$last/ncf/summary.txt" 2>/dev/null; then
    sed -i "s|^PASS benches ($SIM, $LIST)\$|FAIL benches ($SIM, $LIST): $(grep -c '^FAIL' "$last/ncf/summary.txt") failed, see $last|" "$SUM"
fi
step "trace ($SIM)" bash scripts/run_v8_suites.sh "$SIM" trace
if command -v iverilog >/dev/null 2>&1; then step "equiv (icarus)" bash scripts/run_v8_suites.sh icarus equiv
else echo "SKIP equiv: iverilog not found (the equivalence runs are Icarus only)" >> "$SUM"; fi
echo "================ run_everything SUMMARY ($SUM) ================"
cat "$SUM"
grep -q '^FAIL' "$SUM" && exit 1
exit 0
