#!/usr/bin/env bash
# rerun_debug.sh: run ONE test again with waveform dump, to debug a failure. run_sim.sh calls it for every failed test
# (DEBUG_RERUN=1, default); you can also call it by hand, or use debug/repro.sh of a failed test.
# Usage (from anywhere):
#   bash scripts/rerun_debug.sh <ncf> <xsim|icarus> "<test line>" [OUTDIR]
#   e.g. bash scripts/rerun_debug.sh ncf xsim "tb_l1d_random -d TINY -d SEED=5"
# Result in OUTDIR (default debug_runs/<test_name>_<date>/):
#   xsim:   waves.wdb  (open with:  xsim -gui waves.wdb   or in Vivado: open_wave_database waves.wdb)   + waves.vcd when DEBUG_VCD=1
#   icarus: waves.vcd  (open with GTKWave or Vivado "open_vcd")  ; always written for icarus (the only waveform it can make)
#   run.log, compile.log, elab.log of the re-run.
# Environment: DEBUG_VCD=1 (xsim: also write a VCD), DUMP_START=<ns> (start the dump late: smaller file), DUMP_LIMIT_MB (default 1000),
#              TIMEOUT (seconds, default 14400), VIVADO_SETTINGS.
# The re-run uses tb/common/dump_vcd.v as a second top module. It never touches the RTL or the test bench.
set -uo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd); cd "$HERE" || exit 1
source "$HERE/scripts/common.sh"
RTL_SET=${1:?ncf (the only RTL set: the NC-free cache)}; SIM_NAME=${2:?xsim or icarus}; LINE=${3:?test line}; parse_test_line "$LINE"
OUTD=${4:-debug_runs/${NAME}_$(date +%Y%m%d_%H%M%S)}
TIMEOUT=${TIMEOUT:-14400}
if [ "$SIM_NAME" = xsim ] && ! command -v xvlog >/dev/null 2>&1; then
    [ -n "${VIVADO_SETTINGS:-}" ] && source "$VIVADO_SETTINGS"
    command -v xvlog >/dev/null 2>&1 || { echo "xvlog not found: set VIVADO_SETTINGS"; exit 1; }
fi
mkdir -p "$OUTD"; OUTD=$(cd "$OUTD" && pwd)
bash scripts/make_filelist.sh --rtl "$RTL_SET" --out "$OUTD/files_sim.f" >/dev/null || exit 1
INC_X=""; INC_I=""; FILES=""
while read -r l; do
    case "$l" in ""|"#"*) continue;; -i*) d=${l#-i }; case "$d" in /*) ;; *) d=$HERE/$d;; esac; INC_X="$INC_X -i $d"; INC_I="$INC_I -I $d";; /*) FILES="$FILES $l";; *) FILES="$FILES $HERE/$l";; esac
done < "$OUTD/files_sim.f"
PLUS=""
[ -n "${DUMP_START:-}" ] && PLUS="$PLUS -testplusarg DUMP_START=$DUMP_START"
[ -n "${DUMP_LIMIT_MB:-}" ] && PLUS="$PLUS -testplusarg DUMP_LIMIT_MB=$DUMP_LIMIT_MB"
cd "$OUTD" || exit 1
echo "rerun of: $LINE   (rtl $RTL_SET, $SIM_NAME) in $OUTD"
if [ "$SIM_NAME" = xsim ]; then
    sv=""; case "$SRC" in *.sv) sv="-sv";; esac
    xvlog $INC_X $DARGS_X $FILES "$HERE/tb/common/dump_vcd.v" > compile.log 2>&1 && xvlog $sv $INC_X $DARGS_X "$HERE/$SRC" >> compile.log 2>&1 || { echo "compile failed, see $OUTD/compile.log"; exit 1; }
    xelab -debug typical -s snap_dbg -timescale 1ns/1ps "$T" dump_vcd > elab.log 2>&1 || { echo "elaboration failed, see $OUTD/elab.log"; exit 1; }
    # tcl script: log every signal of the design to the wave database, run to the end, quit
    printf 'log_wave -recursive *\nrun all\nquit\n' > waves.tcl
    # +DUMP_FILE: the VCD of dump_vcd.v is written only with DEBUG_VCD=1 (the file can be very large)
    if [ "${DEBUG_VCD:-0}" = 1 ]; then VCDARG="-testplusarg DUMP_FILE=waves.vcd"; else VCDARG="-testplusarg DUMP_START=1000000000"; fi   # no VCD: start the dump after 1e9 ns, i.e. never
    timeout "$TIMEOUT" xsim snap_dbg -tclbatch waves.tcl -wdb waves.wdb $PLUS $VCDARG > run.log 2>&1
    [ "${DEBUG_VCD:-0}" = 1 ] || rm -f waves.vcd
else
    iverilog -g2012 $INC_I $DARGS_I -s "$T" -s dump_vcd -o sim_dbg.vvp $FILES "$HERE/tb/common/dump_vcd.v" "$HERE/$SRC" > compile.log 2>&1 || { echo "compile failed, see $OUTD/compile.log"; exit 1; }
    timeout "$TIMEOUT" vvp -n sim_dbg.vvp +DUMP_FILE=waves.vcd ${DUMP_START:+"+DUMP_START=$DUMP_START"} ${DUMP_LIMIT_MB:+"+DUMP_LIMIT_MB=$DUMP_LIMIT_MB"} > run.log 2>&1
    rm -f sim_dbg.vvp
fi
echo "done: $(ls -1 "$OUTD" | tr '\n' ' ')"
echo "last lines of run.log:"; tail -5 run.log
