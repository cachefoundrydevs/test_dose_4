#!/usr/bin/env bash
# ======================================================================================================================
# run.sh - way 11: the ELF on the NutShell core (OSCPU, in-order RV64), L1 D-cache counts from taps in a work copy
# ======================================================================================================================
# PURPOSE  NutShell aa012af + difftest 29e80f8, BOARD=sim CORE=inorder, L1D 64 KB / 4-way / 64 B (config
#          SameBinaryNutShellConfig) or the upstream 32 KB / 4 / 64 B (NutShellDefaultDCacheConfig). Steps:
#            1. ELF: common/elf_tool.pl check (entry 0x8000_0000 = NutShell's reset vector, segments in its 2 GB RAM,
#               tohost; RVC allowed: NutShell executes RV64IMAC) + common/hash_binary.sh + flat image (elf_tool.pl image)
#            2. emu: reused from <home>/emu/<CONFIG>/ when its stamp matches (--print-stamp); else built:
#               fresh work copy of the NutShell tree (--nutshell-dir, or src/ + a difftest clone at the pin),
#               config/overlay.pl (D-cache size, NS16550 stub at 0x1000_0000, monitor taps, end-of-run hook),
#               `make sim-verilog BOARD=sim CORE=inorder` (mill + Chisel 7.11 + firtool), config/check_shape.pl,
#               `make emu` (difftest + Verilator, WITH_CHISELDB=0 WITH_CONSTANTIN=0), emu copied out with a stamp
#            3. run: emu -i image.bin --no-diff -s SEED -b 0 -e 0 -C MAX_CYCLES. The monitor ends the run at the first
#               committed self-loop (`j .` after the tohost store) through the difftest trap event ("HIT GOOD TRAP")
#               and prints "SB key=value" lines (committed counts snapshot at the last committed store, last store
#               address / data, D-cache counters)
#            4. counts: SB lines -> counts_raw.txt -> counts.txt (config/nutshell_counts.pl)
#          PASS = end seen AND last store address = the ELF's tohost AND its low word = 1 (HTIF exit code 0) AND emu
#          exit code 0 AND the counters present. Low word odd > 1 = FAIL (exit code), even = FAIL (HTIF syscall, not
#          supported). tohost not 8-byte aligned, or counters missing = RAN. No end / timeout / build error = FAIL.
# SOURCE   --nutshell-dir DIR  a NutShell tree at NUTSHELL_COMMIT WITH difftest checked out (CI: actions/checkout,
#                              submodules: recursive); copied, never changed
#          default             src/ of this folder (the reviewed copy, no difftest) + difftest cloned at DIFFTEST_COMMIT
#                              into <home>/difftest-<commit> (needs git + network; done by --setup)
# INPUTS   run.sh <elf> [--out DIR] [--config CLASS] [--home DIR] [--nutshell-dir DIR] [--emu PATH] [--setup]
#                 [--rebuild] [--max-cycles N] [--build-only] [--print-stamp]
#            --home        big folders (default $SBC_NS_HOME or $HOME/sbc_nutshell): build/<CONFIG>/NutShell (work copy),
#                          emu/<CONFIG>/ (emu + stamp + logs), difftest-<commit>/, tools/mill (--setup)
#            --emu PATH    use this emu, nothing is built (its stamp is not checked)
#            --setup       create what is missing: the difftest clone, the mill launcher (Java / Verilator / make / a C++
#                          compiler must be there: use XiangShan's container, see README)
#            --build-only  stop after step 2 (no ELF): CI builds, saves the emu cache, then runs
#            --print-stamp print the build stamp of --config (CI cache key) and exit
# OUTPUTS  <out>/verdict.txt counts.txt elf_sha256.txt log.txt counts_raw.txt elf_check.txt build_info.txt
#          shape_check.txt overlay.txt [build_verilog.log build_emu.log when built in this run]
# TOOLS    bash, perl, sha256sum, timeout; a build needs java (>= 11), mill (or --setup), verilator >= 5.0, make,
#          g++ or clang++, git (difftest clone), curl (--setup). XiangShan's xs-env container has all of them.
# NETWORK  a first build only (difftest clone, mill + Scala / Chisel / firtool downloads)
# EXAMPLE  bash 11_nutshell/run.sh coremark.elf --setup --out /tmp/r/11_nutshell
# ======================================================================================================================
set -euo pipefail
WAY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMMON="$(cd "$WAY_DIR/../common" && pwd)"
CFG="$WAY_DIR/config"
usage() { sed -n '/^# SOURCE/,/^# OUTPUTS/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
[ $# -ge 1 ] || usage
ENV_JOBS="${JOBS:-}"
# shellcheck disable=SC1091
. "$CFG/nutshell.conf"
JOBS="${ENV_JOBS:-$JOBS}"
ELF=""; OUT=""; CONFIG=""; HOMEDIR="${SBC_NS_HOME:-$HOME/sbc_nutshell}"; NSDIR=""; EMU=""
SETUP=0; REBUILD=0; MAXC=""; BUILD_ONLY=0; PRINT_STAMP=0
while [ $# -gt 0 ]; do
  case "$1" in
    --out) OUT="$2"; shift 2 ;;
    --config) CONFIG="$2"; shift 2 ;;
    --home) HOMEDIR="$2"; shift 2 ;;
    --nutshell-dir) NSDIR="$2"; shift 2 ;;
    --emu) EMU="$2"; shift 2 ;;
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
way_config_info "$CONFIG" || { echo "ERROR: unknown config $CONFIG (see config/nutshell.conf)" >&2; exit 2; }
MAX_CYCLES="${MAXC:-$MAX_CYCLES}"

# build stamp: everything that changes the generated emu (not run.sh's run part, not the ELF)
STAMP="$( { echo "$NUTSHELL_COMMIT $DIFFTEST_COMMIT $CONFIG $DCACHE_KB $DCACHE_WAYS $BOARD $CORE";
            cat "$CFG/overlay.pl" "$CFG/SameBinary.scala" "$CFG/check_shape.pl"; } | sha256sum | cut -c1-16)"
if [ "$PRINT_STAMP" = 1 ]; then echo "$STAMP"; exit 0; fi
[ -n "$ELF" ] || [ "$BUILD_ONLY" = 1 ] || usage
if [ "$BUILD_ONLY" = 0 ]; then
  [ -f "$ELF" ] || { echo "ERROR: ELF not found: $ELF" >&2; exit 1; }
  ELF="$(cd "$(dirname "$ELF")" && pwd)/$(basename "$ELF")"
fi
OUT="${OUT:-$WAY_DIR/results/$(date +%Y%m%d_%H%M%S)}"
mkdir -p "$OUT" "$HOMEDIR"; OUT="$(cd "$OUT" && pwd)"; HOMEDIR="$(cd "$HOMEDIR" && pwd)"
SIMD="$HOMEDIR/emu/$CONFIG"
echo "== $WAY_ID: ELF ${ELF:-(none, build only)} -> $OUT (config $CONFIG, $CACHE_SHAPE)"
fail() { echo "FAIL $WAY_ID: $*" | tee "$OUT/verdict.txt"; exit 1; }

# ---- 1. ELF, image (skipped with --build-only) ----
RAM_BASE_HEX="$(printf '%x' $((RAM_BASE)))"
if [ "$BUILD_ONLY" = 0 ]; then
  perl "$COMMON/elf_tool.pl" check "$ELF" --allow-rvc --ram-base "$RAM_BASE_HEX" --ram-bytes "$RAM_BYTES" > "$OUT/elf_check.txt" \
    || fail "ELF check: $(grep reason= "$OUT/elf_check.txt" | cut -d= -f2-)"
  RAM_BASE_HEX="$RAM_BASE_HEX" bash "$COMMON/hash_binary.sh" "$ELF" "$OUT/elf_sha256.txt" > /dev/null
  TOHOST="$(perl "$COMMON/elf_tool.pl" symbol "$ELF" tohost)" || fail "no tohost symbol"
  TOHOST_ALIGNED=1
  [ $(( 0x$TOHOST % 8 )) -eq 0 ] || { TOHOST_ALIGNED=0; echo "WARNING: tohost 0x$TOHOST is not 8-byte aligned (verdict at best RAN)"; }
  perl "$COMMON/elf_tool.pl" image "$ELF" "$OUT/image.bin" --ram-base "$RAM_BASE_HEX" > "$OUT/image_info.txt"
fi

# ---- 2. emu ----
need() { command -v "$1" > /dev/null || fail "$1 not found ($2)"; }
build_emu() {
  need perl "core"; need make "apt install make"; need java "JDK >= 11; or use the xs-env container"
  need verilator "Verilator >= $VERILATOR_MIN; or use the xs-env container"
  command -v g++ > /dev/null || command -v clang++ > /dev/null || fail "no C++ compiler (g++ / clang++)"
  local VV VMAJOR
  VV="$(verilator --version)"; VMAJOR="$(echo "$VV" | sed -n 's/^Verilator \([0-9]*\)\..*/\1/p')"
  [ "${VMAJOR:-0}" -ge 5 ] || fail "$VV: needs Verilator >= $VERILATOR_MIN"
  # mill: on PATH (xs-env: a launcher that honours NutShell's .mill-version), else <home>/tools/mill (--setup)
  if ! command -v mill > /dev/null; then
    if [ ! -x "$HOMEDIR/tools/mill" ]; then
      [ "$SETUP" = 1 ] || fail "mill not found: run with --setup (downloads the launcher $MILL_LAUNCHER_URL) or use the xs-env container"
      need curl "apt install curl"; mkdir -p "$HOMEDIR/tools"
      curl -fsSL --retry 3 "$MILL_LAUNCHER_URL" -o "$HOMEDIR/tools/mill" || fail "mill launcher download"
      chmod +x "$HOMEDIR/tools/mill"
    fi
    export PATH="$HOMEDIR/tools:$PATH"
  fi
  # sources
  local SRC DT WT
  if [ -n "$NSDIR" ]; then
    SRC="$(cd "$NSDIR" && pwd)"
    [ -f "$SRC/difftest/Makefile" ] || fail "$SRC has no difftest/Makefile (check out with submodules: recursive)"
    if [ -d "$SRC/.git" ] && command -v git > /dev/null; then
      [ "$(git -c safe.directory='*' -C "$SRC" rev-parse HEAD)" = "$NUTSHELL_COMMIT" ] || fail "NutShell tree at $(git -c safe.directory='*' -C "$SRC" rev-parse HEAD), expected $NUTSHELL_COMMIT"
      local DH; DH="$(git -c safe.directory='*' -C "$SRC/difftest" rev-parse HEAD 2> /dev/null || echo unknown)"
      [ "$DH" = "$DIFFTEST_COMMIT" ] || fail "difftest at $DH, expected $DIFFTEST_COMMIT"
    fi
    DT="$SRC/difftest"
  else
    SRC="$WAY_DIR/src"
    DT="$HOMEDIR/difftest-${DIFFTEST_COMMIT:0:12}"
    if [ ! -f "$DT/.sbc_ready" ]; then
      [ "$SETUP" = 1 ] || fail "difftest missing in $DT: run with --setup (git clone $DIFFTEST_REPO at $DIFFTEST_COMMIT) or use --nutshell-dir"
      need git "apt install git"; rm -rf "$DT"
      git clone -q "$DIFFTEST_REPO" "$DT" || fail "difftest clone"
      git -C "$DT" checkout -q "$DIFFTEST_COMMIT" || fail "difftest checkout $DIFFTEST_COMMIT"
      [ ! -f "$DT/.gitmodules" ] || git -C "$DT" submodule update --init --recursive -q || fail "difftest submodules"
      touch "$DT/.sbc_ready"
    fi
  fi
  [ -f "$SRC/Makefile" ] && [ -f "$SRC/build.mill" ] || fail "$SRC is not a NutShell tree (no Makefile / build.mill)"
  # fresh work copy (without .git / build / out), difftest inside it
  WT="$HOMEDIR/build/$CONFIG/NutShell"
  rm -rf "$WT"; mkdir -p "$WT"
  ( cd "$SRC" && tar --exclude=./.git --exclude=./build --exclude=./out --exclude=./difftest -cf - . ) | ( cd "$WT" && tar -xf - )
  rm -rf "$WT/difftest"; mkdir -p "$WT/difftest"
  ( cd "$DT" && tar --exclude=./.git --exclude=./build --exclude=./.sbc_ready -cf - . ) | ( cd "$WT/difftest" && tar -xf - )
  perl "$CFG/overlay.pl" "$WT" "$DCACHE_KB" "$DCACHE_WAYS" "$CONFIG" "$CFG/SameBinary.scala" > "$OUT/overlay.txt" \
    || { cat "$OUT/overlay.txt"; fail "overlay.pl (anchors not found: is the tree at $NUTSHELL_COMMIT?)"; }
  cat "$OUT/overlay.txt"
  echo "generating Verilog (mill + Chisel; log build_verilog.log; first run downloads Scala / Chisel / firtool)"
  ( cd "$WT" && export NOOP_HOME="$WT" && make sim-verilog BOARD="$BOARD" CORE="$CORE" ) > "$OUT/build_verilog.log" 2>&1 \
    || { tail -40 "$OUT/build_verilog.log"; fail "make sim-verilog (build_verilog.log)"; }
  perl "$CFG/check_shape.pl" "$WT/build/rtl" "$OUT/build_verilog.log" "$DCACHE_KB" "$DCACHE_WAYS" > "$OUT/shape_check.txt" \
    || { cat "$OUT/shape_check.txt"; fail "shape / overlay check of the generated RTL (shape_check.txt)"; }
  grep -E '_check=|^module_' "$OUT/shape_check.txt"
  echo "building the emu (difftest + Verilator, -j$JOBS; log build_emu.log)"
  ( cd "$WT" && export NOOP_HOME="$WT" && make emu BOARD="$BOARD" CORE="$CORE" -j"$JOBS" ) > "$OUT/build_emu.log" 2>&1 \
    || { tail -40 "$OUT/build_emu.log"; fail "make emu (build_emu.log)"; }
  [ -e "$WT/build/emu" ] || fail "no build/emu after make emu"
  rm -rf "$SIMD"; mkdir -p "$SIMD"
  cp -L "$WT/build/emu" "$SIMD/emu"
  {
    echo "nutshell_commit=$NUTSHELL_COMMIT"; echo "difftest_commit=$DIFFTEST_COMMIT"; echo "config=$CONFIG"
    echo "dcache=$CACHE_SHAPE"; echo "source=$SRC"; echo "stamp=$STAMP"
    echo "verilator=$VV"
    echo "java=$(java -version 2>&1 | head -1)"
    echo "mill_version_file=$(cat "$WT/.mill-version" 2> /dev/null || echo none)"
    echo "mill=$(command -v mill)"
    echo "cxx=$( (g++ --version 2> /dev/null || clang++ --version) | head -1)"
    echo "built=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  } > "$SIMD/build_info.txt"
  cp "$OUT/shape_check.txt" "$OUT/overlay.txt" "$SIMD/"
  gzip -9c "$OUT/build_verilog.log" > "$SIMD/build_verilog.log.gz"; gzip -9c "$OUT/build_emu.log" > "$SIMD/build_emu.log.gz"
  echo "$STAMP" > "$SIMD/stamp"
}
if [ -n "$EMU" ]; then
  [ -x "$EMU" ] || fail "emu not executable: $EMU"
  echo "emu given: $EMU (stamp not checked)"
elif [ "$REBUILD" = 0 ] && [ -x "$SIMD/emu" ] && [ "$(cat "$SIMD/stamp" 2> /dev/null)" = "$STAMP" ]; then
  EMU="$SIMD/emu"; echo "emu reused: $EMU (stamp $STAMP)"
  for f in shape_check.txt overlay.txt; do [ -f "$SIMD/$f" ] && cp "$SIMD/$f" "$OUT/"; done
else
  build_emu; EMU="$SIMD/emu"
fi
[ -f "$SIMD/build_info.txt" ] && cp "$SIMD/build_info.txt" "$OUT/build_info.txt"
echo "emu=$EMU config=$CONFIG stamp=$STAMP max_cycles=$MAX_CYCLES" >> "$OUT/build_info.txt"
if [ "$BUILD_ONLY" = 1 ]; then echo "BUILT $WAY_ID $CONFIG: $EMU (stamp $STAMP)" | tee "$OUT/build_only.txt"; exit 0; fi

# ---- 3. run ----
RUN="$OUT/sim"; rm -rf "$RUN"; mkdir -p "$RUN"
ARGS=(-i "$OUT/image.bin" --no-diff -s "$EMU_SEED" -b 0 -e 0 -C "$MAX_CYCLES")
echo "running: emu ${ARGS[*]}"
T0=$(date +%s)
set +e
( cd "$RUN" && timeout "$SIM_TIMEOUT" "$EMU" "${ARGS[@]}" ) > "$OUT/log_raw.txt" 2>&1 < /dev/null
RC=$?
set -e
T1=$(date +%s)
perl -pe 's/\e\[[0-9;]*m//g' "$OUT/log_raw.txt" > "$OUT/log.txt"; rm -f "$OUT/log_raw.txt" "$OUT/image.bin"
echo "emu exit code $RC after $(( T1 - T0 )) s" | tee -a "$OUT/log.txt"
rm -rf "$RUN"
# SB lines: Verilog %d pads with spaces ("SB key=     123"); a UART text line may precede "SB" on the same line
perl -ne 'while (/(?:^|\s)SB (\w+)=\s*(\S+)/g) { print "$1=$2\n"; }' "$OUT/log.txt" > "$OUT/counts_raw.txt" || true
val() { grep -m1 "^$1=" "$OUT/counts_raw.txt" | cut -d= -f2- || true; }
isnum() { [[ "${1:-}" =~ ^[0-9]+$ ]]; }
EMU_END="$(grep -m1 -E 'HIT GOOD TRAP|HIT BAD TRAP|ABORT at|EXCEEDING CYCLE|SOME SIGNAL|EXIT at|Assertion failed|address decode error|No difftest check' "$OUT/log.txt" || true)"

VERDICT=FAIL; WHY=""; TOHOST_VALUE=n/c
if [ "$RC" -eq 124 ]; then WHY="timeout (wall clock, $SIM_TIMEOUT s)"
elif [ "$(val end_found)" != 1 ]; then WHY="no end of program seen (no committed self-loop); emu: ${EMU_END:-exit code $RC}"
elif [ "$(val end_reason)" = cycle_limit ]; then
  WHY="monitor cycle cap ($(val max_cycles_cap)) reached without a committed self-loop: hang? last PC 0x$(val end_pc), last store to 0x$(val last_store_addr), $(val uart_chars) UART characters"
elif [ "$(val snapshot_valid)" != 1 ] || [ "$(val store_sent)" != 1 ]; then WHY="ended at cycle $(val end_cycle) without a committed store"
elif ! [[ "$(val last_store_addr)$(val last_store_data)$(val last_store_mask)" =~ ^[0-9a-fA-F]+$ ]]; then
  WHY="last store address / data / mask not readable in counts_raw.txt"
else
  LSA=$(( 0x$(val last_store_addr) )); LSD="$(val last_store_data)"; LSM=$(( 0x$(val last_store_mask) ))
  if [ "$LSA" -ne $(( 0x$TOHOST & 0xffffffff )) ]; then
    WHY="the last store before the end loop went to 0x$(printf '%x' "$LSA"), not tohost 0x$TOHOST"
  else
    LANE=$(( 0x$TOHOST & 7 ))
    TOHOST_VALUE=$(perl -e 'my ($d, $l) = @ARGV; my $v = 0; for my $i (0 .. 3) { my $b = $l + $i; last if $b > 7;
                            $v |= hex(substr($d, 14 - 2 * $b, 2)) << (8 * $i); } print $v' "$(printf '%016s' "$LSD" | tr ' ' 0)" "$LANE")
    MASK_LOW=$(( (LSM >> LANE) & 0xf ))
    if [ "$MASK_LOW" -eq 0 ]; then WHY="tohost store mask 0x$(printf '%x' "$LSM") does not cover the low word"
    elif [ "$TOHOST_VALUE" -eq 1 ]; then
      if [ "$RC" -ne 0 ]; then WHY="tohost = 1 but emu exit code $RC (${EMU_END:-no trap line})"
      elif ! isnum "$(val committed_instr)" || ! isnum "$(val dc_fills)"; then VERDICT=RAN; WHY="tohost = 1 but counters missing (counts_raw.txt)"
      elif [ "$TOHOST_ALIGNED" = 0 ]; then VERDICT=RAN; WHY="tohost = 1 (unaligned tohost) after $(val last_store_cycle) cycles"
      else VERDICT=PASS; WHY="tohost = 1 (exit code 0); $(val committed_instr) instructions up to the tohost store at cycle $(val last_store_cycle)"; fi
    elif [ $(( TOHOST_VALUE & 1 )) -eq 1 ]; then WHY="tohost exit code $(( TOHOST_VALUE >> 1 ))"
    else WHY="tohost value $TOHOST_VALUE is even: an HTIF syscall (printf / fromhost), not supported here"; fi
  fi
fi

# ---- 4. counts.txt (same keys as ways 3 / 4 / 6 / 8 where the meaning matches) ----
{
  echo "way=$WAY_ID"; echo "label=$LABEL"
  echo "design=NutShell ${NUTSHELL_COMMIT:0:7} + difftest ${DIFFTEST_COMMIT:0:7}, $CONFIG (BOARD=$BOARD CORE=$CORE)"
  echo "cache_shape=$CACHE_SHAPE"
  echo "cache_shape_elaborated=$(grep -m1 '^elaboration_line=' "$OUT/shape_check.txt" 2> /dev/null | cut -d= -f2- || echo n/c)"
  echo "line_bytes=$LINE_BYTES"; echo "l2_shape=$L2_SHAPE"; echo "prefetch=$PREFETCH"; echo "driver=$DRIVER"
  echo "simulator=$(grep -m1 '^verilator=' "$OUT/build_info.txt" 2> /dev/null | cut -d= -f2- || echo Verilator), difftest emu (--no-diff), AXI4RAM 2 GB"
  echo "verdict=$VERDICT"
  grep -E '^(elf_sha256|image_sha256)=' "$OUT/elf_sha256.txt"
  perl "$CFG/nutshell_counts.pl" < "$OUT/counts_raw.txt"
  echo "tohost_addr=0x$TOHOST"; echo "tohost_value=$TOHOST_VALUE"
  echo "last_store_addr=0x$(val last_store_addr)"; echo "emu_end=${EMU_END:-n/c}"; echo "emu_exit_code=$RC"
  if grep -q 'Correct operation validated' "$OUT/log.txt"; then echo "program_output=CoreMark: Correct operation validated"
  else echo "program_output=n/c"; fi
  echo "sim_wall_seconds=$(( T1 - T0 ))"
} > "$OUT/counts.txt"
echo "$VERDICT $WAY_ID ($CACHE_SHAPE): $WHY" | tee "$OUT/verdict.txt"
cat "$OUT/counts_raw.txt"
[ "$VERDICT" = PASS ]
