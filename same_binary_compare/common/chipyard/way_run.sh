#!/usr/bin/env bash
# ======================================================================================================================
# way_run.sh - the run engine of the Chipyard ways (7_boom, 8_rocket): ELF check + hash, simulator, run, counts, verdict
# ======================================================================================================================
# PURPOSE  Called by <way>/run.sh with --way-dir. Steps:
#            1. ELF: common/elf_tool.pl check (entry 0x8000_0000 = Chipyard's DRAM base, segments inside the 256 MB
#               DRAM, tohost; RVC allowed: Rocket and BOOM execute it) + common/hash_binary.sh
#            2. simulator: reuse <sim-dir>/simulator when its stamp matches (build_sim.sh --print-stamp); else build it
#               (build_sim.sh). With --setup, missing tools / Chipyard work copy are created first (setup_tools.sh,
#               setup_chipyard.sh); without --setup a missing part is an error with the command to run.
#            3. run: simulator +permissive +dramsim +dramsim_ini_dir +max-cycles +loadmem=<elf> +verilator+seed
#               +sb_prog_base +sb_prog_size +permissive-off <elf>  (as Chipyard's run-binary-fast, without spike-dasm).
#               The ELF is preloaded into SimDRAM (+loadmem); fesvr (TSI over serial-TL) wakes the hart from the boot
#               ROM and polls tohost: tohost = 1 -> exit 0 ($finish); odd tohost > 1 -> "*** FAILED *** (exit code = N)".
#            4. counts: "SB key=value" lines of the monitors -> counts_raw.txt -> counts.txt (sb_counts.pl)
#          PASS = simulator exit code 0 (= tohost 1, no assertion, no timeout) AND the trace monitor saw the last store
#          AND the committed / D-cache counters are present. Exit 0 without counters = RAN. Anything else = FAIL.
# INPUTS   way_run.sh --way-dir DIR <elf> [--out DIR] [--config CLASS] [--home DIR] [--cy-dir DIR] [--tools DIR]
#                     [--sim-dir DIR] [--setup] [--rebuild] [--max-cycles N] [--build-only]
#            --build-only  stop after step 2 (no ELF needed): CI builds, saves the simulator cache, then runs
#            --home     base folder for the big things (default $SBC_CY_HOME or $HOME/sbc_chipyard):
#                       <home>/chipyard (work copy), <home>/tools (setup_tools prefix), <home>/sim/<CONFIG>
# OUTPUTS  <out>/verdict.txt counts.txt elf_sha256.txt log.txt counts_raw.txt elf_check.txt build_info.txt dts_check.txt
#          tl_clients.txt [build_verilog.log build_sim.log when built in this run]
# TOOLS    bash, perl, sha256sum, timeout; for a build: see setup_tools.sh / build_sim.sh
# EXAMPLE  bash 8_rocket/run.sh coremark.elf --setup --out /tmp/r/8_rocket
# ======================================================================================================================
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMMON="$(cd "$HERE/.." && pwd)"
ENV_JOBS="${JOBS:-}"
# shellcheck disable=SC1091
. "$HERE/chipyard.conf"
JOBS="${ENV_JOBS:-$JOBS}"
usage() { sed -n '/^# INPUTS/,/^# OUTPUTS/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
WAY_DIR=""; ELF=""; OUT=""; CONFIG=""; HOMEDIR="${SBC_CY_HOME:-$HOME/sbc_chipyard}"; CY=""; TOOLS=""; SIMD=""
SETUP=0; REBUILD=0; MAXC=""; BUILD_ONLY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --way-dir) WAY_DIR="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    --config) CONFIG="$2"; shift 2 ;;
    --home) HOMEDIR="$2"; shift 2 ;;
    --cy-dir) CY="$2"; shift 2 ;;
    --tools) TOOLS="$2"; shift 2 ;;
    --sim-dir) SIMD="$2"; shift 2 ;;
    --setup) SETUP=1; shift ;;
    --rebuild) REBUILD=1; shift ;;
    --build-only) BUILD_ONLY=1; shift ;;
    --max-cycles) MAXC="$2"; shift 2 ;;
    -h|--help) usage ;;
    -*) echo "ERROR: unknown option $1" >&2; usage ;;
    *) [ -z "$ELF" ] || { echo "ERROR: two ELF arguments ($ELF, $1)" >&2; usage; }; ELF="$1"; shift ;;
  esac
done
[ -n "$WAY_DIR" ] || usage
[ -n "$ELF" ] || [ "$BUILD_ONLY" = 1 ] || usage
WAY_DIR="$(cd "$WAY_DIR" && pwd)"
CONFS=("$WAY_DIR"/config/*.conf)
[ ${#CONFS[@]} -eq 1 ] && [ -f "${CONFS[0]}" ] || { echo "ERROR: need exactly one *.conf in $WAY_DIR/config" >&2; exit 2; }
# shellcheck disable=SC1090
. "${CONFS[0]}"
CONFIG="${CONFIG:-$DEFAULT_CONFIG}"
way_config_info "$CONFIG" || { echo "ERROR: unknown config $CONFIG for $WAY_ID (see $WAY_DIR/config/*.conf)" >&2; exit 2; }
MAX_CYCLES="${MAXC:-$MAX_CYCLES}"
CY="${CY:-$HOMEDIR/chipyard}"; TOOLS="${TOOLS:-$HOMEDIR/tools}"; SIMD="${SIMD:-$HOMEDIR/sim/$CONFIG}"
OUT="${OUT:-$WAY_DIR/results/$(date +%Y%m%d_%H%M%S)}"
if [ "$BUILD_ONLY" = 0 ]; then
  [ -f "$ELF" ] || { echo "ERROR: ELF not found: $ELF" >&2; exit 1; }
  ELF="$(cd "$(dirname "$ELF")" && pwd)/$(basename "$ELF")"
fi
mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"
echo "== $WAY_ID: ELF ${ELF:-(none, build only)} -> $OUT (config $CONFIG)"
fail() { echo "FAIL $WAY_ID: $*" | tee "$OUT/verdict.txt"; exit 1; }

# ---- 1. ELF (skipped with --build-only) ----
if [ "$BUILD_ONLY" = 0 ]; then
RAM_BASE_HEX="$(printf '%x' $((DRAM_BASE)))"
perl "$COMMON/elf_tool.pl" check "$ELF" --allow-rvc --ram-base "$RAM_BASE_HEX" --ram-bytes "$DRAM_BYTES" > "$OUT/elf_check.txt" \
  || fail "ELF check: $(grep reason= "$OUT/elf_check.txt" | cut -d= -f2-)"
RAM_BASE_HEX="$RAM_BASE_HEX" bash "$COMMON/hash_binary.sh" "$ELF" "$OUT/elf_sha256.txt" > /dev/null
perl "$COMMON/elf_tool.pl" symbol "$ELF" tohost > /dev/null || fail "no tohost symbol (fesvr needs it)"
perl "$COMMON/elf_tool.pl" symbol "$ELF" fromhost > /dev/null 2>&1 || echo "WARNING: no fromhost symbol (fesvr may refuse the ELF)"
fi

# ---- 2. simulator ----
SCALA_FILE="$WAY_DIR/config/$WAY_SCALA"
WANT_STAMP="$(bash "$HERE/build_sim.sh" --config "$CONFIG" --scala "$SCALA_FILE" --print-stamp)"
if [ "$REBUILD" = 0 ] && [ -x "$SIMD/simulator" ] && [ "$(cat "$SIMD/stamp" 2>/dev/null)" = "$WANT_STAMP" ]; then
  echo "simulator reused: $SIMD (stamp $WANT_STAMP)"
else
  if [ ! -f "$TOOLS/env.sh" ]; then
    [ "$SETUP" = 1 ] || fail "tools missing in $TOOLS: run with --setup, or bash common/chipyard/setup_tools.sh $TOOLS"
    bash "$HERE/setup_tools.sh" "$TOOLS" || fail "setup_tools.sh"
  fi
  if [ ! -f "$CY/.sbc_ready" ]; then
    [ "$SETUP" = 1 ] || fail "Chipyard work copy missing in $CY: run with --setup, or bash common/chipyard/setup_chipyard.sh $CY"
    bash "$HERE/setup_chipyard.sh" "$CY" || fail "setup_chipyard.sh"
  fi
  RB=(); [ "$REBUILD" = 1 ] && RB=(--rebuild)
  bash "$HERE/build_sim.sh" --cy "$CY" --tools "$TOOLS" --config "$CONFIG" --scala "$SCALA_FILE" --out "$SIMD" \
       --expect-dcache "$EXPECT_DCACHE" "${RB[@]}" \
    || { for f in build_verilog.log build_sim.log dts_check.txt tl_clients.txt; do [ -f "$SIMD/$f" ] && cp "$SIMD/$f" "$OUT/"; done
         fail "simulator build (see build_verilog.log / build_sim.log / dts_check.txt)"; }
fi
for f in build_info.txt dts_check.txt tl_clients.txt build_verilog.log build_sim.log; do [ -f "$SIMD/$f" ] && cp "$SIMD/$f" "$OUT/"; done
if [ "$BUILD_ONLY" = 1 ]; then echo "BUILT $WAY_ID $CONFIG: $SIMD/simulator (stamp $WANT_STAMP)" | tee "$OUT/build_only.txt"; exit 0; fi
[ -f "$TOOLS/env.sh" ] || fail "tools missing in $TOOLS (the simulator needs \$RISCV/lib at run time)"
# shellcheck disable=SC1091
. "$TOOLS/env.sh"
SIMVER="$(grep -m1 '^verilator=' "$SIMD/build_info.txt" | cut -d= -f2- || echo "Verilator")"
DSHAPE="$(grep -m1 '^dcache_shape=' "$SIMD/dts_check.txt" | cut -d= -f2- || true)"

# ---- 3. run ----
RUN="$OUT/sim"; rm -rf "$RUN"; mkdir -p "$RUN"
PROG_SIZE_HEX="$(printf '%x' $((DRAM_BYTES)))"
ARGS=(+permissive +dramsim "+dramsim_ini_dir=$SIMD/dramsim2_ini" "+max-cycles=$MAX_CYCLES" "+loadmem=$ELF"
      "+verilator+seed+$VERILATOR_SEED" "+sb_prog_base=$RAM_BASE_HEX" "+sb_prog_size=$PROG_SIZE_HEX" +permissive-off "$ELF")
echo "running: simulator ${ARGS[*]}"
T0=$(date +%s)
set +e
( cd "$RUN" && timeout "$SIM_TIMEOUT" "$SIMD/simulator" "${ARGS[@]}" ) > "$OUT/log.txt" 2>&1 < /dev/null
RC=$?
set -e
T1=$(date +%s)
echo "simulator exit code $RC after $(( T1 - T0 )) s" | tee -a "$OUT/log.txt"
rm -rf "$RUN"
grep -oE "SB [A-Za-z0-9_]+=[^[:space:]]*" "$OUT/log.txt" | sed "s/^SB //" > "$OUT/counts_raw.txt" || true
val() { grep -m1 "^$1=" "$OUT/counts_raw.txt" | cut -d= -f2- || true; }
isnum() { [[ "${1:-}" =~ ^[0-9]+$ ]]; }

VERDICT=FAIL
FAILED_LINE="$(grep -m1 -E '\*\*\* FAILED \*\*\*|Assertion failed|%Error' "$OUT/log.txt" || true)"
if [ "$RC" -eq 124 ]; then WHY="timeout (wall clock, $SIM_TIMEOUT s)"
elif [ "$RC" -ne 0 ]; then WHY="simulator exit code $RC${FAILED_LINE:+: $FAILED_LINE}"
elif [ -n "$FAILED_LINE" ]; then WHY="exit code 0 but the log says: $FAILED_LINE"
elif ! isnum "$(val committed_instr)" || ! isnum "$(val dc_grant_data)"; then
  VERDICT=RAN; WHY="exit code 0 (tohost = 1) but the monitor counts are missing (counts_raw.txt)"
elif [ "$(val end_found)" != 1 ] || [ "$(val committed_instr)" = 0 ]; then
  VERDICT=RAN; WHY="exit code 0 (tohost = 1) but no committed store in the program window was traced"
else
  VERDICT=PASS; WHY="tohost = 1 (exit code 0); $(val committed_instr) instructions up to the tohost store at cycle $(val end_cycle)"
fi

# ---- 4. counts.txt ----
{
  echo "way=$WAY_ID"; echo "label=$LABEL"
  SUBKEY=generators/rocket-chip; [ "$WAY_ID" = 7_boom ] && SUBKEY=generators/boom
  SUBC="$(grep -m1 "^$SUBKEY=" "$SIMD/build_info.txt" | cut -d= -f2 | cut -c1-7 || true)"
  echo "design=Chipyard $CY_TAG (${CY_COMMIT:0:7}), $CONFIG, $SUBKEY ${SUBC:-n/c}"
  echo "cache_shape=$CACHE_SHAPE"; echo "cache_shape_dts=${DSHAPE:-n/c}"; echo "line_bytes=$LINE_BYTES"; echo "l2_shape=$L2_SHAPE"
  echo "prefetch=$PREFETCH"; echo "driver=$DRIVER"; echo "simulator=Verilator ($SIMVER), Chipyard TestHarness + SimDRAM (dramsim2) + fesvr TSI"
  echo "verdict=$VERDICT"
  grep -E '^(elf_sha256|image_sha256)=' "$OUT/elf_sha256.txt"
  perl "$HERE/sb_counts.pl" --merged "$MERGED_MODE" < "$OUT/counts_raw.txt"
  if grep -q 'Correct operation validated' "$OUT/log.txt"; then echo "program_output=CoreMark: Correct operation validated"
  else echo "program_output=n/c"; fi
  echo "sim_wall_seconds=$(( T1 - T0 ))"
} > "$OUT/counts.txt"
echo "$VERDICT $WAY_ID ($CACHE_SHAPE): $WHY" | tee "$OUT/verdict.txt"
cat "$OUT/counts_raw.txt"
[ "$VERDICT" = PASS ]
