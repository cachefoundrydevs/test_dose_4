#!/usr/bin/env bash
# sim_all.sh: the one command for the workstation. Runs a test list on the NC-free cache (../rtl + ../../cache_v8 dummy L2 / merge),
# saves every result in sim_reports/RUN_<...>/ and builds ONE bundle with the failure dumps of every failed test
# (sim_reports/RUN_<...>/debug_bundle.tgz), so a failure can be handed over or read on another machine.
# cache_v8_NC_unsupport version of cache_v7_freeze (and cache_v6) cache_for_vivado/scripts/sim_all.sh: one RTL set (ncf), no opt / frozen comparison.
# Usage (from anywhere):
#   bash scripts/sim_all.sh [SIM] [LIST] [push]
#     SIM    xsim (default, Vivado; source settings64.sh first or set VIVADO_SETTINGS) | icarus
#     LIST   sim/tests_quick.txt (default) | sim/tests_all.txt | sim/tests_long.txt | any list file
#     push   git pull, add sim_reports/, commit, push (only logs and summaries; waveforms stay in sim_runs/, never pushed)
#   examples:  bash scripts/sim_all.sh                          # xsim, quick list
#              bash scripts/sim_all.sh xsim sim/tests_all.txt
#              bash scripts/sim_all.sh icarus sim/tests_all.txt
# Environment: JOBS (tests at the same time, default 16), VIVADO_SETTINGS, TIMEOUT, DEBUG_RERUN (0 = no waveform re-run of failures).
set -uo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd); cd "$HERE" || exit 1
SIM=xsim; LIST=sim/tests_quick.txt; PUSH=0
for a in "$@"; do
    case "$a" in xsim|icarus) SIM=$a;; ncf) ;; push) PUSH=1;; *) LIST=$a;; esac
done
[ -f "$LIST" ] || { echo "no test list $LIST"; exit 1; }
RUNNER=scripts/run_vivado_sim.sh; [ "$SIM" = icarus ] && RUNNER=scripts/run_icarus_sim.sh
STAMP=$(date +%Y%m%d_%H%M%S); HOST=$(hostname 2>/dev/null); COMMIT=$(git rev-parse --short HEAD 2>/dev/null)
OUTROOT=sim_reports/RUN_${SIM}_$(basename "$LIST" .txt)_${STAMP}; mkdir -p "$OUTROOT"
export JOBS=${JOBS:-16}
{
    echo "date:        $(date '+%Y-%m-%d %H:%M:%S')"; echo "host:        $HOST"; echo "git commit:  $COMMIT"
    echo "simulator:   $SIM"; echo "test list:   $LIST"; echo "rtl set:     ncf (../rtl = cache_v8_NC_unsupport, ../../cache_v8 dummy L2 / merge)"
    echo "ncf RTL:     $(cksum ../rtl/bank/s0/l1d_bank_s0.v ../rtl/bank/l1d_bank.v ../rtl/top/l1d_top.v ../rtl/include/l1d_defines.vh | awk '{print $3":"$1}' | tr '\n' ' ')"
} > "$OUTROOT/info.txt"
TOTAL=$(grep -v '^\s*#' "$LIST" | grep -vc '^\s*$')
echo "running $TOTAL tests, $JOBS at the same time"
RDIR=sim_runs/ncf_${STAMP}
bash $RUNNER file "$LIST" --rtl ncf --out "$RDIR" 2>&1 | tee "$OUTROOT/console_ncf.txt"
d=$OUTROOT/ncf; mkdir -p "$d/failed"
cp "$RDIR/summary.txt" "$RDIR/files_sim.f" "$d/" 2>/dev/null
grep '^FAIL' "$d/summary.txt" 2>/dev/null | awk '{print $2}' > "$d/failed_tests.txt"
: > "$d/errors.txt"
for t in $(cat "$d/failed_tests.txt"); do
    mkdir -p "$d/failed/$t"
    # the whole failure dump of the test, without the waveforms (they stay in sim_runs/)
    [ -d "$RDIR/$t/debug" ] && ( cd "$RDIR/$t/debug" && tar --exclude=waves -cf - . ) | tar -xf - -C "$d/failed/$t"
    cp "$RDIR/$t/result.txt" "$d/failed/$t/" 2>/dev/null
    { echo "=== $t: $(cat "$RDIR/$t/result.txt" 2>/dev/null)"; head -60 "$d/failed/$t/errors_all.txt" 2>/dev/null; } >> "$d/errors.txt"
done
# the check lines of every test: shows what each test measured / covered
for r in "$RDIR"/*/run.log; do [ -f "$r" ] && grep -h "COVER\|RESULT" "$r"; done > "$d/coverage.txt" 2>/dev/null
cp "$LIST" "$OUTROOT/tests.txt"
{ echo; [ -f "$d/summary.txt" ] && echo "ncf: passed $(grep -c '^PASS' "$d/summary.txt")  failed $(grep -c '^FAIL' "$d/summary.txt")"; } | tee -a "$OUTROOT/info.txt"
if ls "$d"/failed/* >/dev/null 2>&1; then
    tar -czf "$OUTROOT/debug_bundle.tgz" -C "$OUTROOT" info.txt ncf/failed && echo "failure dumps: $OUTROOT/debug_bundle.tgz"
else
    echo "no failed test: no failure dump"
fi
echo "results saved in $OUTROOT (waveforms of failed tests: $RDIR/<test>/debug/waves/)"
if [ "$PUSH" = 1 ]; then
    git pull -q --rebase origin main 2>&1 | tail -1
    git add -f "$OUTROOT" && git commit -q -m "cache_v8_NC_unsupport/cache_for_vivado: run results $(basename "$OUTROOT") ($SIM) from $HOST" && \
    for i in 1 2 3 4; do git pull -q --rebase origin main; git push origin main 2>&1 | tail -1 && break; sleep $((i*2)); done
fi
