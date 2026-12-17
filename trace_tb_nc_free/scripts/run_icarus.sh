#!/usr/bin/env bash
# ======================================================================================================================
# run_icarus.sh - build and run one NC-free trace simulation with Icarus Verilog (iverilog / vvp, version 11 or newer)
# ======================================================================================================================
# USAGE    bash scripts/run_icarus.sh <config> <data folder> [pf] [new|ref] [plusargs...]
#            config       4bank (four independent dummy L2 banks) | single_l2 (L2 port arbiter + one dummy L2 bank)
#            data folder  holds access.txt + mem.txt, e.g. ../../cache_v8_simulation_test/trace_tb/data/coremark/rom_20000
#            pf           1 (default) = prefetch unit built and on, 0 = not built
#            new|ref      new (default) = the NC-free cache; ref = cache_v8 (with NC support) in the same setup
#            plusargs     testbench plusargs WITHOUT "+", e.g. MEM_READ_LATENCY=100 MAX_INFLIGHT=4 STRICT_MEM
# OUTPUT   run/<config>_<data>_pf<pf>_<which>/: build.log, run.log, v8_hit_miss_report.txt, uart_out.txt, verdict.txt
#          last line printed: TEST PASSED or TEST FAILED ... ; exit code 0 = PASSED
# EXAMPLE  bash scripts/run_icarus.sh 4bank     ../../cache_v8_simulation_test/trace_tb/data/coremark/rom_20000 1
#          bash scripts/run_icarus.sh single_l2 ../../cache_v8_simulation_test/trace_tb/data/coremark/cva6_80000000 0 new MEM_READ_LATENCY=50
# ======================================================================================================================
set -u
CONFIG=${1:?usage: run_icarus.sh <4bank|single_l2> <data folder> [pf] [new|ref] [plusargs...]}
DATA=${2:?usage: run_icarus.sh <4bank|single_l2> <data folder> [pf] [new|ref] [plusargs...]}
PF=${3:-1}
WHICH=${4:-new}
shift $(( $# < 4 ? $# : 4 ))
HERE_DIR="$(cd "$(dirname "$0")/.." && pwd)"
. "$HERE_DIR/scripts/ncf_tb_lists.sh"
DATA=$(cd "$DATA" && pwd) || { echo "ERROR: no data folder $2"; exit 1; }
for f in access.txt mem.txt; do [ -f "$DATA/$f" ] || { echo "ERROR: $DATA/$f missing"; exit 1; }; done
case "$PF" in 0|1) ;; *) echo "ERROR: pf must be 0 or 1"; exit 1;; esac

RUN="$HERE_DIR/run/${CONFIG}_$(basename "$DATA")_pf${PF}_${WHICH}"
rm -rf "$RUN"; mkdir -p "$RUN"
FILES=$(ncf_files "$CONFIG" "$WHICH") || exit 1
DEFS="-DHITMON_NO_STOP -DPF=$PF"; for d in $(ncf_defines "$CONFIG" "$WHICH"); do DEFS="$DEFS -D$d"; done
for f in $FILES; do [ -f "$f" ] || { echo "ERROR: missing source $f"; exit 1; }; done
echo "config $CONFIG, cache $WHICH, pf $PF, data $DATA: $(echo "$FILES" | wc -l) files, defines $DEFS" | tee "$RUN/build_info.txt"

# shellcheck disable=SC2086   (the lists are meant to split into words)
iverilog -g2012 -I"$(ncf_include "$WHICH")" $DEFS -s tb_trace_axi_ncf -o "$RUN/tb.vvp" $FILES > "$RUN/build.log" 2>&1
rc=$?
if [ $rc -ne 0 ]; then tail -40 "$RUN/build.log"; echo "TEST FAILED: build (iverilog exit $rc)" | tee "$RUN/verdict.txt"; exit 1; fi

PLUS="+ACCESS_FILE=$DATA/access.txt +MEM_FILE=$DATA/mem.txt"
for p in "$@"; do PLUS="$PLUS +$p"; done
# shellcheck disable=SC2086
( cd "$RUN" && vvp -n tb.vvp $PLUS > run.log 2>&1; echo "run exit code $?" >> run.log )
grep -E '^summary:' "$RUN/run.log"
if grep -q '^TEST PASSED' "$RUN/run.log"; then
    echo "TEST PASSED ($CONFIG, $WHICH, pf $PF, $(basename "$DATA"))" | tee "$RUN/verdict.txt"; exit 0
fi
echo "TEST FAILED: $(grep -m1 -E 'TEST FAILED|ERROR' "$RUN/run.log" | cut -c1-200) ($CONFIG, $WHICH, pf $PF)" | tee "$RUN/verdict.txt"
exit 1
