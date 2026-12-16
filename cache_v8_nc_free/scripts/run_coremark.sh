#!/usr/bin/env bash
# run_coremark.sh ref|new PF TOOL OUT_DIR TRACE_DIR
# CoreMark trace replay into nc_free_soc (cacheable accesses -> cache, NC accesses -> MMIO model), built around the
# reference cache (ref, -DNCF_REF) or the new cache without NC support (new). PF = 0 / 1 (ENABLE_PF -> HAS_PF), TOOL =
# icarus | verilator. TRACE_DIR holds trace.txt and rom_image.hex (made by the coremark_trace flow: Spike + spike2trace).
# Run from the repository root. Writes OUT_DIR/{result.txt, key_lines.txt, hit_miss_report.txt, summary.txt, ...}.
set -u
WHICH=$1; PF=$2; TOOL=$3; OUT=$4; TRACE=$5
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/ncf_lists.sh"
mkdir -p "$OUT" "$OUT/run"
OUT=$(cd "$OUT" && pwd)
if [ "$WHICH" = ref ]; then FILES="$(ref_single_port) $(l2_side) $(coremark_tb)"; INC=$(ref_inc); EXTRA="-DNCF_REF"
else FILES="$(new_single_port) $(l2_side) $(coremark_tb)"; INC=$(new_inc); EXTRA=""; fi
FILES=$(echo $FILES)
echo "$(echo $FILES | wc -w) files, include $INC, $WHICH, pf $PF, $TOOL" | tee "$OUT/build_info.txt"
TBC="$REF_DIR/cache_for_vivado/tb/common"
if [ "$TOOL" = verilator ]; then
    verilator --binary --timing -j 2 --build-jobs 2 --output-split 20000 -CFLAGS -O1 -Wno-fatal -Wno-lint -Wno-style \
        -Wno-UNOPTFLAT -Wno-MULTIDRIVEN -Wno-BLKANDNBLK -I"$INC" -I"$TBC" $(echo $EXTRA | sed 's/-D/+define+/') \
        +define+HITMON_NO_STOP +define+PF=$PF --top-module tb_coremark_trace_nc_free -Mdir "$OUT/obj_dir" $FILES \
        > "$OUT/build.log" 2>&1
    BUILD_RC=$?
    SIM_CMD="$OUT/obj_dir/Vtb_coremark_trace_nc_free"
else
    iverilog -g2012 -I"$INC" -I"$TBC" $EXTRA -DHITMON_NO_STOP -DPF=$PF -s tb_coremark_trace_nc_free -o "$OUT/tb.vvp" $FILES \
        > "$OUT/build.log" 2>&1
    BUILD_RC=$?
    SIM_CMD="vvp -n $OUT/tb.vvp"
fi
tail -40 "$OUT/build.log"
if [ $BUILD_RC -ne 0 ]; then
    echo "FAIL $WHICH $TOOL pf=$PF (build, rc $BUILD_RC)" > "$OUT/result.txt"; grep -m40 -E "%Error|error" "$OUT/build.log" >> "$OUT/result.txt"
    cat "$OUT/result.txt"; exit 0
fi
cp "$TRACE/trace.txt" "$TRACE/rom_image.hex" "$OUT/run/"
( cd "$OUT/run" && timeout ${COREMARK_TIME_LIMIT:-19000} $SIM_CMD > "$OUT/run.log" 2>&1; echo "run exit code $?" >> "$OUT/run.log" )
grep -E "ERROR|L1D-HITMON|TEST PASSED|TEST FAILED|summary|progress|exit code" "$OUT/run.log" | head -200 > "$OUT/key_lines.txt"
tail -80 "$OUT/run.log" > "$OUT/run_tail.txt"
cp "$OUT/run/hit_miss_report.txt" "$OUT/" 2>/dev/null || echo "no hit monitor report" > "$OUT/hit_miss_report.txt"
# the lines the ref / new comparison uses: the summaries and the whole hit / miss report
{ grep -E '^summary|^L1D-HITMON: (timed|END)|^bank ' "$OUT/run.log"; cat "$OUT/hit_miss_report.txt"; } > "$OUT/summary.txt"
if grep -q "TEST PASSED" "$OUT/run.log" && ! grep -q "ERROR" "$OUT/run.log"; then echo "PASS $WHICH $TOOL pf=$PF" > "$OUT/result.txt"
else echo "FAIL $WHICH $TOOL pf=$PF: $(grep -m1 -E 'ERROR|TEST FAILED' "$OUT/run.log" | cut -c1-240)" > "$OUT/result.txt"; fi
cat "$OUT/result.txt"; cat "$OUT/hit_miss_report.txt"
rm -rf "$OUT/run" "$OUT/run.log" "$OUT/tb.vvp" "$OUT/obj_dir"
exit 0
