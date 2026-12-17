#!/usr/bin/env bash
# run_lint.sh OUT_DIR
# Verilator --lint-only of the new cache (no NC support) and of the reference, with IDENTICAL flags, for three tops:
# l1d_top, l1d_top_single_port, l1d_top_single_l2. Warnings are shown and counted (they do not fail), an %Error fails.
# Writes OUT_DIR/<new|ref>_<top>.log, OUT_DIR/lint_summary.txt (counts per top and per warning type, and the delta
# new - ref) and OUT_DIR/result.txt ("PASS lint ..." / "FAIL lint ...").
# Note: both trees are comment-free copies, so neither has its "verilator lint_off" comments: the comparison is fair,
# but both counts are higher than on the commented sources.
set -u
OUT=$1
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/ncf_lists.sh"
mkdir -p "$OUT"
FLAGS="--lint-only -Wall -Wno-fatal -Wno-DECLFILENAME"
fail=0
: > "$OUT/lint_summary.txt"
for top in l1d_top l1d_top_single_port l1d_top_single_l2; do
    for which in ref new; do
        case $top in
            l1d_top)             files=$(${which}_rtl);;
            l1d_top_single_port) files=$(${which}_single_port);;
            l1d_top_single_l2)   files=$(${which}_single_l2);;
        esac
        log="$OUT/${which}_${top}.log"
        # time limit per call, peak memory recorded (the 2026-12-16 run lost its runner during this step, so every log
        # is also printed as soon as its call ends: it reaches the job log even if the runner is lost again)
        # memory cap per call (LINT_MEM_KB, default 12 GB of address space): a call over the cap ends with its own error
        # instead of the runner being lost (2026-12-16 / 17: the runner shut down about 60 s into the first call)
        ( ulimit -v "${LINT_MEM_KB:-12582912}"; /usr/bin/time -f "peak memory %M KB, %e s" -o "$log.time" timeout 1200 \
            verilator $FLAGS -I"$(${which}_inc)" --top-module $top $files ) > "$log" 2>&1
        rc=$?
        [ $rc -eq 124 ] && echo "%Error: time limit (1200 s) reached" >> "$log"
        warnings=$(grep -c '^%Warning' "$log")
        errors=$(grep -c '^%Error' "$log")
        echo "$which $top: exit $rc, $warnings warnings, $errors errors, $(cat "$log.time" 2>/dev/null | tail -1)" | tee -a "$OUT/lint_summary.txt"
        grep -m 20 "^%Error" "$log" | sed "s/^/    /"
        if [ "$which" = new ] && { [ $errors -ne 0 ] || [ $rc -ne 0 ]; }; then fail=1; fi
        grep -o '^%Warning-[A-Z0-9_]*' "$log" | sort | uniq -c | sort -rn > "$OUT/${which}_${top}_types.txt"
    done
    echo "  warning types, ref vs new ($top):" >> "$OUT/lint_summary.txt"
    join -1 2 -2 2 -a 1 -a 2 -e 0 -o 0,1.1,2.1 \
        <(awk '{print $1, $2}' "$OUT/ref_${top}_types.txt" | sort -k2) \
        <(awk '{print $1, $2}' "$OUT/new_${top}_types.txt" | sort -k2) |
        awk '{printf "    %-34s ref %6d  new %6d  delta %+d\n", $1, $2, $3, $3 - $2}' >> "$OUT/lint_summary.txt"
done
cat "$OUT/lint_summary.txt"
if [ $fail -eq 0 ]; then echo "PASS lint: no %Error in the new cache (3 tops); warnings counted in lint_summary.txt" > "$OUT/result.txt"
else echo "FAIL lint: %Error or non-zero exit in the new cache, see new_*.log" > "$OUT/result.txt"; fi
cat "$OUT/result.txt"
exit 0
