#!/usr/bin/env bash
# ======================================================================================================================
# run.sh - way 9: the ELF on the BlackParrot core (in-order RV64, UCE unicore), L1 D-cache counts from a bound monitor
# ======================================================================================================================
# IN SIMPLE WORDS
#   Builds BlackParrot's own tethered testbench (bp_top/test/tb/bp_tethered) with Verilator, adds a passive monitor
#   (config/sb_monitor.sv) and a 16550 stub (config/overlay.pl), loads the GIVEN ELF's image at 0x8000_0000 (the DRAM
#   base; the testbench's config loader starts the core there) and stops after the committed store to "tohost".
# PURPOSE  black-parrot 4a2cef1 (+ basejump_stl dcd79bb, HardFloat 5b7d5fe), configs (config/blackparrot.conf):
#            SameBinaryBP32K8W  e_bp_default_cfg unchanged: L1D 32 KB / 8 / 64 B   (default; the largest legal shape)
#            SameBinaryBP16K4W  e_bp_custom_cfg, +define+BP_DCACHE_SETS=64 +BP_DCACHE_ASSOC=4: 16 KB / 4 / 64 B
#          64 KB / 4 / 64 B is NOT possible: the L1D is VIPT, set index + block offset must fit in 12 bits (64 sets of
#          64 B lines at most) and it supports 1-8 ways (config/check_shape.pl rules). Steps:
#            1. ELF: common/elf_tool.pl check (entry 0x8000_0000, segments in the 64 MB DRAM model, tohost, no RVC) +
#               common/hash_binary.sh + flat image (elf_tool.pl image) -> prog.mem (config/bin2mem.pl, the format of
#               BlackParrot's "objcopy -O verilog" step)
#            2. simulator: reused from <home>/sim/<CONFIG>/ when its stamp matches (--print-stamp); else built:
#               check_shape.pl rules; Verilator (PATH or <home>/tools, --setup builds the pinned commit); sources =
#               --bp-dir, or src/ + basejump_stl / HardFloat cloned at the pinned SHAs (--setup); work copy;
#               check_hier_paths.pl; overlay.pl (UART stub, monitor bind, file list); verilator --binary with the
#               options of BlackParrot's mk/Makefile.verilator (BlackParrot's make is NOT used: it needs a git
#               checkout of the superproject and a bsg_cadenv clone)
#            3. run: simsc +init_mem=prog.mem +elf_file=prog.riscv (the ELF; the bound cosim module needs the plusarg)
#               +tohost=<hex> +sb_max_cycles +sb_drain_cycles; the monitor prints
#               "SB key=value" lines (snapshot at the tohost store commit) and ends the run after DRAIN_CYCLES
#            4. counts: SB lines -> counts_raw.txt -> counts.txt (config/blackparrot_counts.pl); shape_check.txt
#               from the SB_SHAPE line (config/check_shape.pl log)
#          PASS = end_reason tohost AND the tohost store value seen in the D-cache AND its low word = 1 (HTIF exit
#          code 0) AND the elaborated shape = the config AND the counters present. Low word odd > 1 = FAIL (exit
#          code), even = FAIL (HTIF syscall, not supported). tohost not 8-byte aligned = RAN. No end / timeout = FAIL.
# SOURCE   --bp-dir DIR   a black-parrot checkout at BP_COMMIT WITH external/basejump_stl and external/HardFloat
#                         (CI: git clone + git submodule update --init of those two); copied, never changed
#          default        src/ of this folder (the reviewed copy, no submodules) + the two submodules cloned at the
#                         pinned SHAs into <home>/ext/ (needs git + network; done by --setup)
# INPUTS   run.sh <elf> [--out DIR] [--config NAME] [--home DIR] [--bp-dir DIR] [--sim PATH] [--setup] [--rebuild]
#                 [--max-cycles N] [--build-only] [--print-stamp]
#            --home        big folders (default $SBC_BP_HOME or $HOME/sbc_blackparrot): tools/ (Verilator), ext/
#                          (submodule clones), build/<CONFIG>/ (work copy + Verilator objects), sim/<CONFIG>/ (simsc)
#            --sim PATH    use this simsc, nothing is built (its stamp is not checked)
#            --setup       create what is missing: Verilator (config/setup_tools.sh), the submodule clones
#            --build-only  stop after step 2 (no ELF): CI builds, saves the simulator cache, then runs
#            --print-stamp print the build stamp of --config (CI cache key) and exit
# OUTPUTS  <out>/verdict.txt counts.txt elf_sha256.txt log.txt counts_raw.txt elf_check.txt image_info.txt
#          build_info.txt shape_check.txt shape_rules.txt hier_check.txt overlay.txt [build.log when built in this run]
# TOOLS    bash, perl, sha256sum, timeout, tar; a build needs Verilator >= 5.036 (or --setup: git curl make autoconf
#          flex bison g++), git (submodule clones)
# NETWORK  first build only (Verilator tarball, basejump_stl and HardFloat clones)
# EXAMPLE  bash 9_blackparrot/run.sh coremark.elf --setup --out /tmp/r/9_blackparrot
# NOT RUN  written offline on 2026-12-18: never built, never run
# ======================================================================================================================
set -euo pipefail
WAY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMMON="$(cd "$WAY_DIR/../common" && pwd)"
CFG="$WAY_DIR/config"
usage() { sed -n '/^# SOURCE/,/^# OUTPUTS/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
[ $# -ge 1 ] || usage
# shellcheck disable=SC1091
. "$CFG/blackparrot.conf"
ELF=""; OUT=""; CONFIG=""; HOMEDIR="${SBC_BP_HOME:-$HOME/sbc_blackparrot}"; BPDIR=""; SIM=""
SETUP=0; REBUILD=0; MAXC=""; BUILD_ONLY=0; PRINT_STAMP=0
while [ $# -gt 0 ]; do
  case "$1" in
    --out) OUT="$2"; shift 2 ;;
    --config) CONFIG="$2"; shift 2 ;;
    --home) HOMEDIR="$2"; shift 2 ;;
    --bp-dir) BPDIR="$2"; shift 2 ;;
    --sim) SIM="$2"; shift 2 ;;
    --setup) SETUP=1; shift ;;
    --rebuild) REBUILD=1; shift ;;
    --build-only) BUILD_ONLY=1; shift ;;
    --print-stamp) PRINT_STAMP=1; shift ;;
    --max-cycles) MAXC="$2"; shift 2 ;;
    -h|--help) usage ;;
    -*) echo "ERROR: unknown option $1" >&2; usage ;;
    *) [ -z "$ELF" ] || { echo "ERROR: two ELF arguments ($ELF, $1)" >&2; usage; }; ELF="$1"; shift ;;
  esac
done
CONFIG="${CONFIG:-$DEFAULT_CONFIG}"
bp_config_info "$CONFIG" || { echo "ERROR: unknown config $CONFIG (see config/blackparrot.conf)" >&2; exit 2; }
MAX_CYCLES="${MAXC:-$MAX_CYCLES}"

# build stamp: everything that changes the compiled model (not the run part, not the ELF)
STAMP="$( { echo "$BP_COMMIT $BASEJUMP_COMMIT $HARDFLOAT_COMMIT $VERILATOR_COMMIT $CONFIG $BP_CFG $BP_DEFINES $TB";
            echo "$STALL_CYCLES_P $PERF_MAX_P $SIM_CLOCK_PERIOD_P $SIM_RESET_CYCLES_HI_P $TB_CLOCK_PERIOD_P $TB_RESET_CYCLES_HI_P";
            cat "$CFG/overlay.pl" "$CFG/sb_monitor.sv"; } | sha256sum | cut -c1-16)"
if [ "$PRINT_STAMP" = 1 ]; then echo "$STAMP"; exit 0; fi
[ -n "$ELF" ] || [ "$BUILD_ONLY" = 1 ] || usage
if [ "$BUILD_ONLY" = 0 ]; then
  [ -f "$ELF" ] || { echo "ERROR: ELF not found: $ELF" >&2; exit 1; }
  ELF="$(cd "$(dirname "$ELF")" && pwd)/$(basename "$ELF")"
fi
OUT="${OUT:-$WAY_DIR/results/$(date +%Y%m%d_%H%M%S)}"
mkdir -p "$OUT" "$HOMEDIR"; OUT="$(cd "$OUT" && pwd)"; HOMEDIR="$(cd "$HOMEDIR" && pwd)"
SIMD="$HOMEDIR/sim/$CONFIG"
echo "== $WAY_ID: ELF ${ELF:-(none, build only)} -> $OUT (config $CONFIG, $CACHE_SHAPE)"
fail() { echo "FAIL $WAY_ID: $*" | tee "$OUT/verdict.txt"; exit 1; }

# ---- 1. ELF, image (skipped with --build-only) ----
RAM_BASE_HEX="$(printf '%x' $((RAM_BASE)))"
if [ "$BUILD_ONLY" = 0 ]; then
  perl "$COMMON/elf_tool.pl" check "$ELF" --ram-base "$RAM_BASE_HEX" --ram-bytes "$RAM_BYTES" > "$OUT/elf_check.txt" \
    || fail "ELF check: $(grep reason= "$OUT/elf_check.txt" | cut -d= -f2-)"
  RAM_BASE_HEX="$RAM_BASE_HEX" bash "$COMMON/hash_binary.sh" "$ELF" "$OUT/elf_sha256.txt" > /dev/null
  TOHOST="$(perl "$COMMON/elf_tool.pl" symbol "$ELF" tohost)" || fail "no tohost symbol"
  TOHOST_ALIGNED=1
  [ $(( 0x$TOHOST % 8 )) -eq 0 ] || { TOHOST_ALIGNED=0; echo "WARNING: tohost 0x$TOHOST is not 8-byte aligned (verdict at best RAN)"; }
  perl "$COMMON/elf_tool.pl" image "$ELF" "$OUT/image.bin" --ram-base "$RAM_BASE_HEX" > "$OUT/image_info.txt"
  perl "$CFG/bin2mem.pl" "$OUT/image.bin" "$OUT/prog.mem" --max-bytes "$RAM_BYTES" >> "$OUT/image_info.txt" || fail "bin2mem.pl"
  rm -f "$OUT/image.bin"
fi

# ---- 2. simulator ----
need() { command -v "$1" > /dev/null || fail "$1 not found ($2)"; }
verilator_ok() {   # Verilator >= 5.036 on the PATH?
  command -v verilator > /dev/null || return 1
  local VV MAJ MIN
  VV="$(verilator --version)"; MAJ="$(echo "$VV" | sed -n 's/^Verilator \([0-9]*\)\.\([0-9]*\).*/\1/p')"
  MIN="$(echo "$VV" | sed -n 's/^Verilator \([0-9]*\)\.\([0-9]*\).*/\2/p' | sed 's/^0*//')"
  [ "${MAJ:-0}" -gt 5 ] || { [ "${MAJ:-0}" -eq 5 ] && [ "${MIN:-0}" -ge "$VERILATOR_MIN_MINOR" ]; }
}
# fetch_commit <repo> <sha> <dir>: a clone of exactly that commit (shallow fetch by SHA, full clone as fall-back)
fetch_commit() {
  local REPO="$1" SHA="$2" DIR="$3"
  [ -f "$DIR/.sbc_ready" ] && return 0
  [ "$SETUP" = 1 ] || fail "missing $DIR: run with --setup (git clone $REPO at $SHA) or use --bp-dir"
  need git "apt install git"; rm -rf "$DIR"; mkdir -p "$DIR"
  if ! ( git -C "$DIR" init -q && git -C "$DIR" remote add origin "$REPO" && git -C "$DIR" fetch -q --depth 1 origin "$SHA" \
         && git -C "$DIR" checkout -q FETCH_HEAD ); then
    rm -rf "$DIR"; git clone -q "$REPO" "$DIR" && git -C "$DIR" checkout -q "$SHA" || fail "clone of $REPO at $SHA"
  fi
  [ "$(git -C "$DIR" rev-parse HEAD)" = "$SHA" ] || fail "$DIR is not at $SHA"
  touch "$DIR/.sbc_ready"
}
build_sim() {
  local SRC WT BD VV
  perl "$CFG/check_shape.pl" rules "$DCACHE_SETS" "$DCACHE_ASSOC" "$DCACHE_BLOCK_BITS" "$DCACHE_FILL_BITS" > "$OUT/shape_rules.txt" \
    || { cat "$OUT/shape_rules.txt"; fail "D-cache shape not legal for bp_be_dcache (shape_rules.txt)"; }
  # Verilator
  if ! verilator_ok; then
    [ -f "$HOMEDIR/tools/env.sh" ] && . "$HOMEDIR/tools/env.sh"
    if ! verilator_ok; then
      [ "$SETUP" = 1 ] || fail "Verilator >= 5.$VERILATOR_MIN_MINOR not found: run with --setup (builds ${VERILATOR_COMMIT:0:7}) or put one on the PATH"
      bash "$CFG/setup_tools.sh" "$HOMEDIR/tools" || fail "config/setup_tools.sh"
      . "$HOMEDIR/tools/env.sh"
      verilator_ok || fail "$(verilator --version 2>&1): needs >= 5.$VERILATOR_MIN_MINOR"
    fi
  fi
  VV="$(verilator --version)"
  need perl core; need tar tar; need make "apt install make"
  # sources
  BD="$HOMEDIR/build/$CONFIG"; WT="$BD/bp"
  rm -rf "$BD"; mkdir -p "$WT"
  if [ -n "$BPDIR" ]; then
    SRC="$(cd "$BPDIR" && pwd)"
    if [ -e "$SRC/.git" ] && command -v git > /dev/null; then
      [ "$(git -c safe.directory='*' -C "$SRC" rev-parse HEAD)" = "$BP_COMMIT" ] || fail "black-parrot tree at $(git -c safe.directory='*' -C "$SRC" rev-parse HEAD), expected $BP_COMMIT"
      local BJ HF
      BJ="$(git -c safe.directory='*' -C "$SRC/external/basejump_stl" rev-parse HEAD 2> /dev/null || echo unknown)"
      HF="$(git -c safe.directory='*' -C "$SRC/external/HardFloat" rev-parse HEAD 2> /dev/null || echo unknown)"
      [ "$BJ" = "$BASEJUMP_COMMIT" ] || fail "external/basejump_stl at $BJ, expected $BASEJUMP_COMMIT"
      [ "$HF" = "$HARDFLOAT_COMMIT" ] || fail "external/HardFloat at $HF, expected $HARDFLOAT_COMMIT"
    fi
    ( cd "$SRC" && tar --exclude=./.git --exclude='./external/*/.git' -cf - . ) | ( cd "$WT" && tar -xf - )
  else
    SRC="$WAY_DIR/src"
    fetch_commit "$BASEJUMP_REPO" "$BASEJUMP_COMMIT" "$HOMEDIR/ext/basejump_stl-${BASEJUMP_COMMIT:0:12}"
    fetch_commit "$HARDFLOAT_REPO" "$HARDFLOAT_COMMIT" "$HOMEDIR/ext/HardFloat-${HARDFLOAT_COMMIT:0:12}"
    ( cd "$SRC" && tar -cf - . ) | ( cd "$WT" && tar -xf - )
    rm -rf "$WT/external/basejump_stl" "$WT/external/HardFloat"; mkdir -p "$WT/external/basejump_stl" "$WT/external/HardFloat"
    ( cd "$HOMEDIR/ext/basejump_stl-${BASEJUMP_COMMIT:0:12}" && tar --exclude=./.git --exclude=./.sbc_ready -cf - . ) | ( cd "$WT/external/basejump_stl" && tar -xf - )
    ( cd "$HOMEDIR/ext/HardFloat-${HARDFLOAT_COMMIT:0:12}" && tar --exclude=./.git --exclude=./.sbc_ready -cf - . ) | ( cd "$WT/external/HardFloat" && tar -xf - )
  fi
  [ -f "$WT/bp_top/test/tb/$TB/testbench.sv" ] || fail "$SRC is not a black-parrot tree (no bp_top/test/tb/$TB/testbench.sv)"
  perl "$CFG/check_hier_paths.pl" "$CFG/sb_monitor.sv" "$WT" > "$OUT/hier_check.txt" \
    || { grep MISSING "$OUT/hier_check.txt"; fail "monitor / overlay names missing in the sources (hier_check.txt)"; }
  SB_TB="$TB" perl "$CFG/overlay.pl" "$WT" "$CFG/sb_monitor.sv" "$BD/flist.vcs" > "$OUT/overlay.txt" 2>&1 \
    || { grep -E 'MISSING|ERROR' "$OUT/overlay.txt" | head -20; fail "overlay.pl (overlay.txt)"; }
  # Verilator: the options of mk/Makefile.verilator (VV_BUILD_OPTS + the build.verilator target), run directly
  local PARAMS=(
    -pvalue+sim_clock_period_p="$SIM_CLOCK_PERIOD_P" -pvalue+sim_reset_cycles_lo_p=0 -pvalue+sim_reset_cycles_hi_p="$SIM_RESET_CYCLES_HI_P"
    -pvalue+tb_clock_period_p="$TB_CLOCK_PERIOD_P" -pvalue+tb_reset_cycles_lo_p=0 -pvalue+tb_reset_cycles_hi_p="$TB_RESET_CYCLES_HI_P"
    -pvalue+perf_enable_p=1 -pvalue+warmup_instr_p=0 -pvalue+max_instr_p="$PERF_MAX_P" -pvalue+max_cycle_p="$PERF_MAX_P"
    -pvalue+watchdog_enable_p=1 -pvalue+stall_cycles_p="$STALL_CYCLES_P" -pvalue+halt_instr_p=1000 -pvalue+heartbeat_instr_p=100000
    -pvalue+cosim_trace_p=0 -pvalue+cosim_check_p=0 )
  # shellcheck disable=SC2086
  local DEFINES=( +define+BSG_NO_TIMESCALE "+define+BP_CFG_FLOWVAR=$BP_CFG" $BP_DEFINES )
  echo "building with $VV, config $BP_CFG ${BP_DEFINES:-} (log build.log; expect 20-60 min and several GB of memory)"
  ( cd "$BD" && export CXX="$TOOL_CXX" && verilator -O2 --x-assign fast --x-initial fast -j "$JOBS" --timescale 1ps/1ps \
      --top-module testbench "$WT/bp_top/verilator/waiver.vlt" -f "$BD/flist.vcs" --Mdir obj_dir -o simsc \
      --stats --autoflush --no-assert --Wno-fatal --Wno-lint --Wno-style -Wno-UNOPTFLAT --binary \
      "${PARAMS[@]}" "${DEFINES[@]}" ) > "$OUT/build.log" 2>&1 \
    || { grep -E '%Error' "$OUT/build.log" | head -40; tail -20 "$OUT/build.log"; fail "Verilator build (build.log)"; }
  [ -x "$BD/obj_dir/simsc" ] || fail "no obj_dir/simsc after the build"
  rm -rf "$SIMD"; mkdir -p "$SIMD"
  cp "$BD/obj_dir/simsc" "$SIMD/simsc"
  {
    echo "bp_commit=$BP_COMMIT"; echo "basejump_commit=$BASEJUMP_COMMIT"; echo "hardfloat_commit=$HARDFLOAT_COMMIT"
    echo "config=$CONFIG"; echo "bp_cfg=$BP_CFG"; echo "bp_defines=${BP_DEFINES:-none}"; echo "dcache=$CACHE_SHAPE"
    echo "source=$SRC"; echo "stamp=$STAMP"; echo "verilator=$VV"
    echo "cxx=$("$TOOL_CXX" --version 2> /dev/null | head -1)"; echo "built=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  } > "$SIMD/build_info.txt"
  cp "$OUT/shape_rules.txt" "$OUT/hier_check.txt" "$OUT/overlay.txt" "$SIMD/"
  gzip -9c "$OUT/build.log" > "$SIMD/build.log.gz"
  echo "$STAMP" > "$SIMD/stamp"
}
if [ -n "$SIM" ]; then
  [ -x "$SIM" ] || fail "simulator not executable: $SIM"
  echo "simulator given: $SIM (stamp not checked)"
elif [ "$REBUILD" = 0 ] && [ -x "$SIMD/simsc" ] && [ "$(cat "$SIMD/stamp" 2> /dev/null)" = "$STAMP" ]; then
  SIM="$SIMD/simsc"; echo "simulator reused: $SIM (stamp $STAMP)"
  for f in shape_rules.txt hier_check.txt overlay.txt; do [ -f "$SIMD/$f" ] && cp "$SIMD/$f" "$OUT/"; done
else
  build_sim; SIM="$SIMD/simsc"
fi
[ -f "$SIMD/build_info.txt" ] && cp "$SIMD/build_info.txt" "$OUT/build_info.txt"
echo "simulator=$SIM config=$CONFIG stamp=$STAMP max_cycles=$MAX_CYCLES drain_cycles=$DRAIN_CYCLES" >> "$OUT/build_info.txt"
if [ "$BUILD_ONLY" = 1 ]; then echo "BUILT $WAY_ID $CONFIG: $SIM (stamp $STAMP)" | tee "$OUT/build_only.txt"; exit 0; fi

# ---- 3. run ----
RUN="$OUT/sim"; rm -rf "$RUN"; mkdir -p "$RUN"
mv "$OUT/prog.mem" "$RUN/prog.mem"
# +elf_file is REQUIRED by the testbench even without co-simulation: testbench.sv binds bp_be_nonsynth_cosim into
# bp_be_top unconditionally (bp_top/test/tb/bp_tethered/testbench.sv lines 298-315), and its initial block calls
# $finish at time 0 when the plusarg is missing (bp_be/test/common/bp_be_nonsynth_cosim.sv lines 175-178: "FATAL:
# +elf_file=<filename> plusarg not found!"). That was the cause of the first CI failure (run 50725041745: $finish at
# 0 s, 0 instructions). Upstream always passes it: bp_top/test/tb/bp_tethered/Makefile.collateral lines 16-17
# (RUN_COLLATERAL += prog.riscv, RUN_PLUSARGS += +elf_file=prog.riscv). Our build links only null_cosim.cpp (the
# tethered flist.vcs line 42; dromajo/spike are added only with DROMAJO_COSIM / SPIKE_COSIM in mk/Makefile.verilator),
# whose weak cosim_init ignores the name, so the file is not read; the GIVEN ELF is copied anyway, as upstream does.
cp "$ELF" "$RUN/prog.riscv"
ARGS=("+init_mem=prog.mem" "+elf_file=prog.riscv" "+tohost=$TOHOST" "+sb_max_cycles=$MAX_CYCLES" "+sb_drain_cycles=$DRAIN_CYCLES")
echo "running: simsc ${ARGS[*]}"
T0=$(date +%s)
set +e
( cd "$RUN" && timeout "$SIM_TIMEOUT" "$SIM" "${ARGS[@]}" ) > "$OUT/log.txt" 2>&1 < /dev/null
RC=$?
set -e
T1=$(date +%s)
echo "simulator exit code $RC after $(( T1 - T0 )) s" | tee -a "$OUT/log.txt"
[ -f "$RUN/stdout_global.txt" ] && cp "$RUN/stdout_global.txt" "$OUT/uart.txt"
rm -rf "$RUN"
# SB lines: the UART text ($write without newline) may precede "SB" on the same line
perl -ne 'while (/(?<![A-Za-z0-9_])SB (\w+)=\s*(\S*)/g) { print "$1=$2\n"; }' "$OUT/log.txt" > "$OUT/counts_raw.txt" || true
val() { grep -m1 "^$1=" "$OUT/counts_raw.txt" | cut -d= -f2- || true; }
isnum() { [[ "${1:-}" =~ ^[0-9]+$ ]]; }
SHAPE_OK=0
perl "$CFG/check_shape.pl" log "$OUT/log.txt" "$DCACHE_SETS" "$DCACHE_ASSOC" "$DCACHE_BLOCK_BITS" > "$OUT/shape_check.txt" && SHAPE_OK=1
# the first testbench end message; FATAL / BSG-ERROR added after run 50725041745, where the cosim "FATAL: +elf_file"
# line ended the run but the verdict said "no message"
TB_END="$(grep -m1 -E 'FATAL|BSG-ERROR|BSG-FAIL|BSG-PASS|max (cycles|instructions) reached|stalled for|PC has become X' "$OUT/log.txt" || true)"

VERDICT=FAIL; WHY=""; TOHOST_VALUE=n/c
if [ "$RC" -eq 124 ]; then WHY="timeout (wall clock, $SIM_TIMEOUT s)"
elif [ -z "$(val end_reason)" ]; then WHY="no SB lines: the simulator did not reach the monitor (exit code $RC${TB_END:+; $TB_END})"
elif [ "$(val end_reason)" = cycle_limit ]; then
  WHY="monitor cycle cap ($(val max_cycles_cap)) without the tohost store: hang? last PC 0x$(val last_commit_pc_hex), $(val uart_chars) UART characters"
elif [ "$(val end_reason)" != tohost ] && [ "$(val end_reason)" != finish_during_drain ]; then
  WHY="ended by another monitor ($(val end_reason): ${TB_END:-no message}) at cycle $(val last_cycle), no tohost store"
elif [ "$(val tohost_value_found)" != 1 ]; then VERDICT=RAN; WHY="tohost store committed at cycle $(val end_cycle), its value not seen in the D-cache"
else
  TOHOST_VALUE="$(val tohost_value)"
  if ! isnum "$TOHOST_VALUE"; then WHY="tohost value unreadable ($TOHOST_VALUE)"
  elif [ "$TOHOST_VALUE" -eq 1 ]; then
    if [ "$SHAPE_OK" != 1 ]; then WHY="tohost = 1 but the elaborated D-cache shape is not $CACHE_SHAPE (shape_check.txt)"
    elif ! isnum "$(val committed_instr)" || ! isnum "$(val dc_fills)"; then VERDICT=RAN; WHY="tohost = 1 but counters missing (counts_raw.txt)"
    elif [ "$TOHOST_ALIGNED" = 0 ]; then VERDICT=RAN; WHY="tohost = 1 (unaligned tohost) after $(val end_cycle) cycles"
    else VERDICT=PASS; WHY="tohost = 1 (exit code 0); $(val committed_instr) instructions up to the tohost store at cycle $(val end_cycle)"; fi
  elif [ $(( TOHOST_VALUE & 1 )) -eq 1 ]; then WHY="tohost exit code $(( TOHOST_VALUE >> 1 ))"
  else WHY="tohost value $TOHOST_VALUE is even: an HTIF syscall (printf / fromhost), not supported here"; fi
fi

# ---- 4. counts.txt (same keys as ways 3 / 4 / 6 / 10 / 11 where the meaning matches) ----
{
  echo "way=$WAY_ID"; echo "label=$LABEL"
  echo "design=black-parrot ${BP_COMMIT:0:7} + basejump_stl ${BASEJUMP_COMMIT:0:7} + HardFloat ${HARDFLOAT_COMMIT:0:7}, $CONFIG ($BP_CFG${BP_DEFINES:+ $BP_DEFINES}), tb $TB"
  echo "cache_shape=$CACHE_SHAPE"
  echo "cache_shape_note=64 KB / 4 / 64 B not possible: VIPT L1D, set index + block offset <= 12 bits (max 64 sets of 64 B), 1-8 ways"
  echo "cache_shape_elaborated=$(grep -m1 '^elaboration_line=' "$OUT/shape_check.txt" 2> /dev/null | cut -d= -f2- || echo n/c)"
  echo "line_bytes=$LINE_BYTES"; echo "l2_shape=$L2_SHAPE"; echo "prefetch=$PREFETCH"; echo "driver=$DRIVER"
  echo "simulator=$(grep -m1 '^verilator=' "$OUT/build_info.txt" 2> /dev/null | cut -d= -f2- || echo Verilator), BlackParrot bp_tethered testbench (bp_nonsynth_dram, 64 MB)"
  echo "verdict=$VERDICT"
  grep -E '^(elf_sha256|image_sha256)=' "$OUT/elf_sha256.txt"
  perl "$CFG/blackparrot_counts.pl" < "$OUT/counts_raw.txt"
  echo "tohost_addr=0x$TOHOST"; echo "tohost_value=$TOHOST_VALUE"
  echo "testbench_end=${TB_END:-n/c}"; echo "sim_exit_code=$RC"
  if grep -q 'Correct operation validated' "$OUT/log.txt"; then echo "program_output=CoreMark: Correct operation validated"
  else echo "program_output=n/c"; fi
  echo "sim_wall_seconds=$(( T1 - T0 ))"
} > "$OUT/counts.txt"
echo "$VERDICT $WAY_ID ($CACHE_SHAPE): $WHY" | tee "$OUT/verdict.txt"
cat "$OUT/counts_raw.txt"
[ "$VERDICT" = PASS ]
