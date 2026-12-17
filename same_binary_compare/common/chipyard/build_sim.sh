#!/usr/bin/env bash
# ======================================================================================================================
# build_sim.sh - one Chipyard Verilator simulator for a given CONFIG, copied with what it needs to run into <out>
# ======================================================================================================================
# PURPOSE  1. stamp = sha256 of everything that changes the simulator (chipyard.conf, the shared Scala, the way's Scala,
#             this script, check_dts.pl, CONFIG). If <out>/stamp matches and <out>/simulator exists: reuse, done.
#          2. install the Scala files into the work copy: generators/chipyard/src/main/scala/samebinary/
#          3. cd sims/verilator; make CONFIG=<class> verilog  (sbt assembly of the chipyard + tapeout jars, generator,
#             firtool, Chipyard's uniquify / split-mems Python scripts, MacroCompiler) -> <out>/build_verilog.log
#          4. check the generated DTS with check_dts.pl (FAIL on a wrong D-cache shape) and keep the
#             "[same_binary] ... TL client" lines of the generator log (<out>/tl_clients.txt)
#          5. make CONFIG=<class> -j JOBS  (Verilator + C++ compile, DRAMSim2) -> <out>/build_sim.log
#          6. copy into <out>: simulator, the .dts, dramsim2_ini/ (testchipip resources, +dramsim_ini_dir), stamp,
#             build_info.txt. With <out> and the tools prefix restored, the simulator runs without the Chipyard tree.
# INPUTS   build_sim.sh --cy DIR --tools DIR --config CLASS --scala FILE [--scala FILE ...] --out DIR
#                       --expect-dcache SETS,BYTES,BLOCK [--rebuild] [--print-stamp]
# OUTPUTS  <out>/{simulator, *.dts, dramsim2_ini/, stamp, build_info.txt, dts_check.txt, tl_clients.txt, *.log}
# TOOLS    the prefix of setup_tools.sh (Verilator, firtool, $RISCV) + java, dtc, jq, python3, make, g++
# NETWORK  sbt downloads its Scala / Chisel dependencies on the first build (Maven Central)
# EXAMPLE  bash common/chipyard/build_sim.sh --cy ~/chipyard --tools ~/sbc_cy_tools --config SameBinaryRocketConfig \
#            --scala 8_rocket/config/SameBinaryRocketConfigs.scala --out ~/sbc_cy_sim/SameBinaryRocketConfig \
#            --expect-dcache 256,65536,64
# ======================================================================================================================
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_JOBS="${JOBS:-}"
# shellcheck disable=SC1091
. "$HERE/chipyard.conf"
JOBS="${ENV_JOBS:-$JOBS}"
die() { echo "ERROR build_sim: $*" >&2; exit 1; }
CY=""; TOOLS=""; CONFIG=""; OUT=""; EXPECT=""; REBUILD=0; PRINT_STAMP=0
SCALA=("$HERE/scala/SameBinaryMonitors.scala")
while [ $# -gt 0 ]; do
  case "$1" in
    --cy) CY="$2"; shift 2 ;;
    --tools) TOOLS="$2"; shift 2 ;;
    --config) CONFIG="$2"; shift 2 ;;
    --scala) SCALA+=("$2"); shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    --expect-dcache) EXPECT="$2"; shift 2 ;;
    --rebuild) REBUILD=1; shift ;;
    --print-stamp) PRINT_STAMP=1; shift ;;
    *) die "unknown option $1" ;;
  esac
done
[ -n "$CONFIG" ] || die "--config missing"
for f in "${SCALA[@]}"; do [ -f "$f" ] || die "Scala file not found: $f"; done

# ---- 1. stamp ----
STAMP="$( { echo "config=$CONFIG opt=$SIM_OPT_CXXFLAGS_OVERRIDE verilator=$VERILATOR_SOURCE boom=${CY_BOOM_OVERRIDE:-} rocket=${CY_ROCKET_OVERRIDE:-}"; cat "$HERE/chipyard.conf" "$HERE/build_sim.sh" "$HERE/check_dts.pl";
            for f in "${SCALA[@]}"; do echo "== $(basename "$f")"; tr -d '\r' < "$f"; done; } | sha256sum | cut -c1-16)"
if [ "$PRINT_STAMP" = 1 ]; then echo "$STAMP"; exit 0; fi
[ -n "$CY" ] && [ -n "$TOOLS" ] && [ -n "$OUT" ] && [ -n "$EXPECT" ] || die "--cy, --tools, --out and --expect-dcache are required"
mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"
if [ "$REBUILD" = 0 ] && [ -x "$OUT/simulator" ] && [ "$(cat "$OUT/stamp" 2>/dev/null)" = "$STAMP" ]; then
  echo "simulator reused: $OUT (stamp $STAMP)"; exit 0
fi
[ -f "$CY/.sbc_ready" ] || die "$CY is not set up (run setup_chipyard.sh first)"
[ -f "$TOOLS/env.sh" ] || die "$TOOLS/env.sh missing (run setup_tools.sh first)"
CY="$(cd "$CY" && pwd)"
# shellcheck disable=SC1091
. "$TOOLS/env.sh"
for t in java dtc jq python3 verilator firtool make g++; do command -v "$t" > /dev/null || die "'$t' not found"; done
JV="$(java -version 2>&1 | head -1)"
JMAJ="$(echo "$JV" | sed -n 's/.*version "\([0-9]*\).*/\1/p')"
[ "${JMAJ:-0}" -ge "$JAVA_MIN" ] || die "$JV: Chipyard needs Java >= $JAVA_MIN"
IFS=, read -r EXP_SETS EXP_BYTES EXP_BLOCK <<< "$EXPECT"
rm -f "$OUT/simulator" "$OUT/stamp"

# ---- 2. Scala into the work copy (LF endings) ----
DEST="$CY/generators/chipyard/src/main/scala/samebinary"
mkdir -p "$DEST"
for f in "${SCALA[@]}"; do tr -d '\r' < "$f" > "$DEST/$(basename "$f")"; done
echo "Scala installed: $(ls "$DEST" | tr '\n' ' ')"

# ---- 3. Verilog ----
MV=(CONFIG="$CONFIG" JAVA_HEAP_SIZE="$JAVA_HEAP_SIZE" FIRTOOL_BIN="$FIRTOOL_BIN" VERILATOR_THREADS="$VERILATOR_THREADS")
[ -n "$SIM_OPT_CXXFLAGS_OVERRIDE" ] && MV+=(SIM_OPT_CXXFLAGS="$SIM_OPT_CXXFLAGS_OVERRIDE")
SIMDIR="$CY/sims/verilator"
LONG="chipyard.harness.TestHarness.$CONFIG"
BUILD="$SIMDIR/generated-src/$LONG"
T0=$(date +%s)
echo "make verilog for $CONFIG (sbt + generator + firtool; log build_verilog.log; ~15-40 min the first time)"
( cd "$SIMDIR" && make "${MV[@]}" verilog ) > "$OUT/build_verilog.log" 2>&1 \
  || { grep -n -E '\[error\]|Error|Exception|requirement failed' "$OUT/build_verilog.log" | head -40; tail -30 "$OUT/build_verilog.log"; die "make verilog (build_verilog.log)"; }
T1=$(date +%s)

# ---- 4. checks on the generated design ----
grep -h '\[same_binary\]' "$OUT/build_verilog.log" "$BUILD/$LONG.chisel.log" 2>/dev/null | sort -u > "$OUT/tl_clients.txt" || true
cat "$OUT/tl_clients.txt"
grep -q 'DCache' "$OUT/tl_clients.txt" || echo "WARNING: no '[same_binary] ... DCache' line in the generator output (TL monitor not elaborated?)"
DTS="$(find "$BUILD" -maxdepth 2 -name '*.dts' | head -1)"
[ -n "$DTS" ] || die "no .dts under $BUILD"
perl "$HERE/check_dts.pl" "$DTS" "$EXP_SETS" "$EXP_BYTES" "$EXP_BLOCK" | tee "$OUT/dts_check.txt" \
  || die "generated D-cache shape differs from $EXPECT (dts_check.txt): a config fragment did not apply"
grep -rqs "module SameBinaryTraceMonitor" "$BUILD/gen-collateral" \
  || die "SameBinaryTraceMonitor not in gen-collateral (trace port / harness binder missing)"
grep -rqs "module SameBinaryTLCounter" "$BUILD/gen-collateral" \
  || die "SameBinaryTLCounter not in gen-collateral (TL monitor missing)"

# ---- 5. Verilator + C++ ----
echo "make simulator (Verilator + C++, -j$JOBS; log build_sim.log)"
( cd "$SIMDIR" && make "${MV[@]}" -j"$JOBS" ) > "$OUT/build_sim.log" 2>&1 \
  || { grep -n -E '%Error|error:|Killed|virtual memory' "$OUT/build_sim.log" | head -40; tail -30 "$OUT/build_sim.log"; die "simulator build (build_sim.log)"; }
T2=$(date +%s)
SIMBIN="$SIMDIR/simulator-chipyard.harness-$CONFIG"
[ -x "$SIMBIN" ] || die "no $SIMBIN after the build"

# ---- 6. copy out ----
cp -p "$SIMBIN" "$OUT/simulator"
cp -p "$DTS" "$OUT/"
rm -rf "$OUT/dramsim2_ini"; cp -r "$CY/generators/testchipip/src/main/resources/dramsim2_ini" "$OUT/dramsim2_ini"
{
  echo "config=$CONFIG"; echo "long_name=$LONG"; echo "stamp=$STAMP"
  grep -E '^(chipyard_|generators/)' "$CY/.sbc_setup.txt"
  echo "verilator=$(verilator --version)"; echo "firtool=$(firtool --version | grep -m1 -o 'firtool-[0-9.]*')"
  echo "java=$JV"; echo "riscv=$RISCV"; echo "jobs=$JOBS"; echo "sim_opt_cxxflags=${SIM_OPT_CXXFLAGS_OVERRIDE:-Chipyard default -O3}"
  echo "verilog_minutes=$(( (T1 - T0) / 60 ))"; echo "sim_minutes=$(( (T2 - T1) / 60 ))"
  echo "scala=$(for f in "${SCALA[@]}"; do basename "$f"; done | tr '\n' ' ')"
} > "$OUT/build_info.txt"
echo "$STAMP" > "$OUT/stamp"
cat "$OUT/build_info.txt"
echo "simulator built: $OUT/simulator"
