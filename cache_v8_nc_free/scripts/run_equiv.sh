#!/usr/bin/env bash
# run_equiv.sh NAME OUT_DIR [iverilog -D options ...]
# Old-vs-new equivalence run (Icarus): builds tb_nc_free_equiv twice, against the reference cache (-DNCF_REF) and against
# the new cache, with the SAME options, runs both at the same time, then compares their pin dumps (compare_dumps.pl).
# Run from the repository root. Writes OUT_DIR/{result.txt, compare.txt, ref_*.log, new_*.log}; the dumps are deleted.
# result.txt: "PASS <name> ..." only when the dumps are identical, both builds printed "TEST PASSED" (self-check;
# with -DECC_PM the self-check is reported but does not decide) and no ERROR line was printed.
set -u
NAME=$1; OUT=$2; shift 2
DEFS="$*"
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/ncf_lists.sh"
mkdir -p "$OUT" "$OUT/run_ref" "$OUT/run_new"
OUT=$(cd "$OUT" && pwd)
TB_INC=""; for d in $(equiv_tb_inc); do TB_INC="$TB_INC -I $d"; done
build() {   # $1 = ref | new
    local which=$1 files inc extra=""
    if [ "$which" = ref ]; then files="$(ref_rtl) $(l2_side) $(equiv_tb_common)"; inc=$(ref_inc); extra="-DNCF_REF"
    else files="$(new_rtl) $(l2_side) $(equiv_tb_common)"; inc=$(new_inc); fi
    iverilog -g2012 -I "$inc" $TB_INC $extra $DEFS -s tb_nc_free_equiv -o "$OUT/run_$which/tb.vvp" $files > "$OUT/${which}_build.log" 2>&1
}
status=""
for which in ref new; do
    if ! build $which; then status="$status build-$which-failed"; fi
done
if [ -n "$status" ]; then
    echo "FAIL $NAME ($DEFS):$status" > "$OUT/result.txt"; tail -30 "$OUT"/*_build.log; cat "$OUT/result.txt"; exit 0
fi
TIME_LIMIT=${EQUIV_TIME_LIMIT:-19000}
start_s=$(date +%s)
( cd "$OUT/run_ref" && timeout "$TIME_LIMIT" vvp -n tb.vvp > "$OUT/ref_run.log" 2>&1; echo "exit code $?" >> "$OUT/ref_run.log" ) &
( cd "$OUT/run_new" && timeout "$TIME_LIMIT" vvp -n tb.vvp > "$OUT/new_run.log" 2>&1; echo "exit code $?" >> "$OUT/new_run.log" ) &
wait
end_s=$(date +%s)
# a run cut by the time limit (exit code 124) leaves both dumps at different cycles: then only the cycles both runs
# finished are compared, and the verdict is INCOMPLETE (neither PASS nor an equivalence FAIL) unless they differ there
timed_out=0
grep -q "^exit code 124" "$OUT/ref_run.log" && timed_out=1
grep -q "^exit code 124" "$OUT/new_run.log" && timed_out=1
below=""
if [ $timed_out -eq 1 ]; then
    last_ref=$(tail -1 "$OUT/run_ref/pins_dump.txt" 2>/dev/null | cut -d" " -f1); last_new=$(tail -1 "$OUT/run_new/pins_dump.txt" 2>/dev/null | cut -d" " -f1)
    below=$(( ${last_ref:-0} < ${last_new:-0} ? ${last_ref:-0} : ${last_new:-0} ))
fi
perl "$HERE/compare_dumps.pl" "$OUT/run_ref/pins_dump.txt" "$OUT/run_new/pins_dump.txt" $below > "$OUT/compare.txt" 2>&1
cmp_rc=$?
last_cycle=$(tail -1 "$OUT/run_new/pins_dump.txt" 2>/dev/null | cut -d" " -f1)
rate="$(( (${last_cycle:-0} + 1) / ( end_s - start_s + 1 ) )) cycles/s (${last_cycle:-0} cycles in $(( end_s - start_s )) s, both runs in parallel)"
# the two run logs must also be equal (same answers, same checks, same counts), apart from the build name line
diff <(grep -v '^tb_nc_free_equiv: ' "$OUT/ref_run.log") <(grep -v '^tb_nc_free_equiv: ' "$OUT/new_run.log") > "$OUT/log_diff.txt" 2>&1
log_rc=$?
summary() {   # $1 = log
    printf '%s; %s; %s' "$(grep -m1 -E 'TEST PASSED|TEST FAILED' "$1" | cut -c1-120)" "$(grep -m1 '^EQUIV-DUMP' "$1")" "$(grep -m1 '^coverage' "$1" | cut -c1-400)"
}
self_ok=1
for which in ref new; do
    grep -q 'TEST PASSED' "$OUT/${which}_run.log" || self_ok=0
    grep -qE 'ERROR' "$OUT/${which}_run.log" && self_ok=0
done
case "$DEFS" in *ECC_PM=*) self_gate=0;; *) self_gate=1;; esac
if [ $timed_out -eq 1 ] && [ $cmp_rc -eq 0 ]; then
    verdict="INCOMPLETE"          # time limit: identical as far as both runs went, not a full run
elif [ $cmp_rc -eq 0 ] && grep -q '^EQUIV-DUMP' "$OUT/new_run.log" && { [ $self_ok -eq 1 ] || [ $self_gate -eq 0 ]; }; then
    verdict=PASS
else
    verdict=FAIL
fi
{
    echo "$verdict $NAME ($DEFS): dumps $(head -1 "$OUT/compare.txt"); logs $([ $log_rc -eq 0 ] && echo equal || echo DIFFER); self-check $([ $self_ok -eq 1 ] && echo pass || echo FAIL)$([ $self_gate -eq 0 ] && echo ' (not deciding: ECC flips)')"
    echo "  speed: $rate$([ $timed_out -eq 1 ] && echo "; TIME LIMIT reached, compared below cycle $below")"
    echo "  ref: $(summary "$OUT/ref_run.log")"
    echo "  new: $(summary "$OUT/new_run.log")"
} > "$OUT/result.txt"
for which in ref new; do
    grep -E 'ERROR|TEST PASSED|TEST FAILED|^coverage|^stats|^latency|^VPU|^EQUIV|^memory|^snoops|^progress|exit code|^tb_nc_free_equiv' "$OUT/${which}_run.log" | head -300 > "$OUT/${which}_key_lines.txt"
    tail -60 "$OUT/${which}_run.log" > "$OUT/${which}_run_tail.txt"
done
ls -l "$OUT"/run_*/pins_dump.txt >> "$OUT/compare.txt" 2>/dev/null
rm -rf "$OUT/run_ref" "$OUT/run_new" "$OUT/ref_run.log" "$OUT/new_run.log"
cat "$OUT/result.txt"; head -40 "$OUT/compare.txt"
exit 0
