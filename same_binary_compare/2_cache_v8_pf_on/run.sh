#!/usr/bin/env bash
# ======================================================================================================================
# run.sh - way 1 / way 2: the ELF's Spike trace replayed into cache_v8 (prefetcher as set in config/replay.conf)
# ======================================================================================================================
# PURPOSE  The same file is used by 1_cache_v8_pf_off and 2_cache_v8_pf_on; only config/replay.conf differs (PF).
#            1. checks the ELF (common/elf_tool.pl) and hashes it (common/hash_binary.sh)
#            2. Spike trace + RAM image (common/spike_trace.sh with src/tools), or reuses a ready trace folder (--trace)
#               after checking that it was made from the same ELF (sha256)
#            3. builds tb_coremark_trace (src/tb) + the cache (src/rtl, src/dummy_l2, src/wrapper, list wrapper/files.f)
#               + hit monitor (src/sim) with Icarus (default) or Verilator. All settings go in ONE generated header,
#               replay_defines.vh, compiled first: no quotes or ' on the command line (the earlier Verilator failure
#               of cva6_binary_trace.yml came from +define+...=64'h... / \"...\" on the command line).
#               The L2 line model is src/tb/l2_doc_line_memory_ramwin.v (the dummy_l2 model + RAM-window defines)
#               when present, compiled INSTEAD of dummy_l2/l2_doc_line_memory.v.
#            4. runs it: every access in program order, every load answer checked against Spike; the hit monitor
#               counts hit / merged / miss per request and writes v8_hit_miss_report.txt at the END marker
#            5. writes the common result files
# INPUTS   run.sh <elf> [--out DIR] [--trace DIR] [--sim icarus|verilator] [--src DIR]
#            --out    result folder (default: results/<date_time>)
#            --trace  folder with trace.txt, ram_image.hex, rom_image.hex, trace_summary.txt, elf_sha256.txt (made by
#                     common/spike_trace.sh); default: made here (needs Spike: SPIKE=... or spike on PATH)
#            --sim    simulator (default: SIM in config/replay.conf)
#            --src    source folder (default: ./src). Layout: rtl/ dummy_l2/ wrapper/(files.f) sim/l1d_hit_monitor.v
#                     tb/tb_coremark_trace.v tb/axi_mem_model.v [tb/l2_doc_line_memory_ramwin.v] tools/*.pl
#                     (a public layout with files_sim.f at the top instead of wrapper/files.f is accepted too)
# OUTPUTS  <out>/verdict.txt (PASS/FAIL line), counts.txt (key=value, read by common/collect.pl), elf_sha256.txt,
#          log.txt (simulation output), v8_hit_miss_report.txt, build.log, trace_summary.txt, replay_defines.vh
# NEEDS    bash, perl, iverilog >= 11 (or verilator >= 5), Spike (unless --trace)
# EXAMPLE  SPIKE=$HOME/spike/bin/spike bash 1_cache_v8_pf_off/run.sh coremark.elf --out /tmp/r/1_cache_v8_pf_off
# ======================================================================================================================
set -euo pipefail
WAY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMMON="$(cd "$WAY_DIR/../common" && pwd)"
usage() { sed -n '/^# INPUTS/,/^# OUTPUTS/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
[ $# -ge 1 ] || usage
ELF="$1"; shift
# shellcheck disable=SC1091
. "$WAY_DIR/config/replay.conf"
OUT="$WAY_DIR/results/$(date +%Y%m%d_%H%M%S)"; TRACE_IN=""; SRC="$WAY_DIR/src"
while [ $# -gt 0 ]; do
  case "$1" in
    --out) OUT="$2"; shift 2 ;;
    --trace) TRACE_IN="$2"; shift 2 ;;
    --sim) SIM="$2"; shift 2 ;;
    --src) SRC="$2"; shift 2 ;;
    *) echo "ERROR: unknown option $1" >&2; usage ;;
  esac
done
[ -f "$ELF" ] || { echo "ERROR: ELF not found: $ELF" >&2; exit 1; }
ELF="$(cd "$(dirname "$ELF")" && pwd)/$(basename "$ELF")"
SRC="$(cd "$SRC" && pwd)"
mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"
echo "== $WAY_ID ($WAY_LABEL): ELF $ELF -> $OUT"
fail() { echo "FAIL $WAY_ID: $*" | tee "$OUT/verdict.txt"; exit 1; }

# ---- 1. ELF check and hash ----
perl "$COMMON/elf_tool.pl" check "$ELF" --ram-base "$RAM_BASE_HEX" --ram-bytes "$RAM_BYTES" > "$OUT/elf_check.txt" \
  || fail "ELF check: $(grep reason= "$OUT/elf_check.txt" | cut -d= -f2-)"
bash "$COMMON/hash_binary.sh" "$ELF" "$OUT/elf_sha256.txt" > /dev/null

# ---- 2. trace ----
if [ -z "$TRACE_IN" ]; then
  TRACE_IN="$OUT/trace"
  RAM_BASE_HEX="$RAM_BASE_HEX" RAM_BYTES="$RAM_BYTES" MARK_HEX="$MARK_HEX" \
    bash "$COMMON/spike_trace.sh" "$ELF" "$TRACE_IN" "$SRC/tools" > "$OUT/trace_step.log" 2>&1 \
    || { tail -20 "$OUT/trace_step.log"; fail "Spike trace step (see trace_step.log)"; }
fi
TRACE_IN="$(cd "$TRACE_IN" && pwd)"
for F in trace.txt ram_image.hex rom_image.hex trace_summary.txt elf_sha256.txt; do
  [ -f "$TRACE_IN/$F" ] || fail "trace folder $TRACE_IN has no $F"
done
WANT="$(grep '^image_sha256=' "$OUT/elf_sha256.txt")"; HAVE="$(grep '^image_sha256=' "$TRACE_IN/elf_sha256.txt")"
[ "$WANT" = "$HAVE" ] || fail "trace folder was made from another binary ($HAVE, this ELF $WANT)"
grep -q '^trace_status=OK' "$TRACE_IN/trace_summary.txt" || fail "trace step did not pass: $(grep trace_status "$TRACE_IN/trace_summary.txt")"
cp "$TRACE_IN/trace_summary.txt" "$OUT/"

# ---- 3. sources and build ----
if [ -f "$SRC/wrapper/files.f" ]; then LIST="$SRC/wrapper/files.f"; elif [ -f "$SRC/files_sim.f" ]; then LIST="$SRC/files_sim.f";
else fail "no file list (src/wrapper/files.f or src/files_sim.f)"; fi
MON="$SRC/sim/l1d_hit_monitor.v"; TB="$SRC/tb/tb_coremark_trace.v"; AXIMEM="$SRC/tb/axi_mem_model.v"
for F in "$MON" "$TB" "$AXIMEM"; do [ -f "$F" ] || fail "missing source $F"; done
LINEMEM_OVERLAY="$SRC/tb/l2_doc_line_memory_ramwin.v"
# cache file list: lines rtl/... dummy_l2/... wrapper/... (with or without ../), comments and CR removed, order kept
mapfile -t FILES < <(perl -ne 's/\r//; s/\s*\/\/.*//; s/^\s+|\s+$//g; next unless m{^(?:\.\./)?((?:rtl|dummy_l2|wrapper)/\S+\.s?v)$}; print "$1\n"' "$LIST")
[ "${#FILES[@]}" -gt 20 ] || fail "file list $LIST gave only ${#FILES[@]} files"
SRCS=()
for F in "${FILES[@]}"; do
  [ -f "$SRC/$F" ] || fail "listed file missing: $SRC/$F"
  if [ "$F" = "dummy_l2/l2_doc_line_memory.v" ] && [ -f "$LINEMEM_OVERLAY" ]; then SRCS+=("$LINEMEM_OVERLAY"); else SRCS+=("$SRC/$F"); fi
done
LM=$(printf '%s\n' "${SRCS[@]}" | grep -m1 'l2_doc_line_memory' || true)
grep -q 'LINE_MEM_RAM_INIT' "$LM" || fail "the L2 line model $LM has no RAM-window defines (LINE_MEM_RAM_*)"
mkdir -p "$OUT/work/run"
DEFS="$OUT/replay_defines.vh"
{
  echo "// generated by $WAY_ID/run.sh: every replay setting, compiled before all other files"
  echo "\`define HITMON_NO_STOP"
  echo "\`define PF $PF"
  echo "\`define L2LAT $L2LAT"
  echo "\`define MAX_INFLIGHT $MAX_INFLIGHT"
  echo "\`define HANG_CYCLES $HANG_CYCLES"
  echo "\`define MAX_CYCLES $MAX_CYCLES"
  echo "\`define LINE_MEM_RAM_BASE 64'h$RAM_BASE_HEX"
  echo "\`define LINE_MEM_RAM_BYTES $RAM_BYTES"
  echo "\`define LINE_MEM_RAM_INIT \"ram_image.hex\""
  echo "\`define MON_MARK_ADDR 64'h$MARK_HEX"
  if grep -q "pf_feedback_valid" "$MON"; then echo "\`define HITMON_PF_PORTS"; fi
} > "$DEFS"
INC=(-I"$SRC/rtl/include" -I"$SRC/tb")
echo "${#SRCS[@]} cache files, simulator $SIM, PF=$PF; defines in replay_defines.vh" | tee "$OUT/build_info.txt"
set +e
if [ "$SIM" = icarus ]; then
  command -v iverilog >/dev/null || fail "iverilog not found (sudo apt-get install iverilog)"
  iverilog -V 2>&1 | head -1 | tee -a "$OUT/build_info.txt"
  iverilog -g2012 "${INC[@]}" -s tb_coremark_trace -o "$OUT/work/tb.vvp" \
      "$DEFS" "${SRCS[@]}" "$AXIMEM" "$MON" "$TB" > "$OUT/build.log" 2>&1
  BUILD_RC=$?; SIM_CMD=(vvp -n "$OUT/work/tb.vvp")
elif [ "$SIM" = verilator ]; then
  command -v verilator >/dev/null || fail "verilator not found"
  verilator --version | tee -a "$OUT/build_info.txt"
  verilator --binary --timing -j 2 --build-jobs 2 --output-split 20000 -CFLAGS -O1 -Wno-fatal -Wno-lint -Wno-style \
      -Wno-UNOPTFLAT -Wno-MULTIDRIVEN -Wno-BLKANDNBLK "${INC[@]}" --top-module tb_coremark_trace -Mdir "$OUT/work/obj_dir" \
      "$DEFS" "${SRCS[@]}" "$AXIMEM" "$MON" "$TB" > "$OUT/build.log" 2>&1
  BUILD_RC=$?; SIM_CMD=("$OUT/work/obj_dir/Vtb_coremark_trace")
else
  fail "unknown simulator $SIM (icarus or verilator)"
fi
set -e
[ "$BUILD_RC" -eq 0 ] || { grep -m20 -iE "error" "$OUT/build.log" || true; fail "build ($SIM, rc $BUILD_RC), see build.log"; }

# ---- 4. run ----
cp "$TRACE_IN/trace.txt" "$TRACE_IN/ram_image.hex" "$TRACE_IN/rom_image.hex" "$OUT/work/run/"
set +e
( cd "$OUT/work/run" && timeout 14000 "${SIM_CMD[@]}" ) > "$OUT/log.txt" 2>&1
RUN_RC=$?
set -e
echo "run exit code $RUN_RC" >> "$OUT/log.txt"
cp "$OUT/work/run/v8_hit_miss_report.txt" "$OUT/" 2>/dev/null || echo "no hit monitor report" > "$OUT/v8_hit_miss_report.txt"
rm -rf "$OUT/work"                                                     # trace copy, monitor trace file, build products

# ---- 5. results ----
perl -e '
  use strict; use warnings;
  my ($rep, $log, $ts) = @ARGV;
  my %v; open(my $r, "<", $rep) or die; my $win = 0;
  while (<$r>) {
    if (/^---- window\s+(\S+)/) { $win++; if ($win == 1 && /: (\d+) cycles/) { $v{cycles} = $1; } next; }
    next unless $win == 1;
    if (/^(loads|stores|all)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+([\d.]+)/) { @v{map {"$1_$_"} qw(req hit vc merged miss pct)} = ($2, $3, $4, $5, $6, $7); }
    $v{pf_issued} = $1 if /fetches issued = (\d+)/;
    $v{pf_useful} = $1 if /useful \(demand hit on a prefetched line\) (\d+)/;
  }
  open(my $l, "<", $log) or die;
  while (<$l>) { @v{qw(sent answers checked replay_cycles)} = ($1, $2, $3, $4) if /^summary: (\d+) accesses sent, (\d+) answers, (\d+) loads checked.*?, (\d+) cycles/; }
  my %t; open(my $t, "<", $ts) or die; while (<$t>) { chomp; $t{$1} = $2 if /^(\w+)=(.*)$/; }
  my $g = sub { defined $v{$_[0]} ? $v{$_[0]} : "n/c" };
  my $pf = $v{pf_issued} // 0; my $miss = $v{all_miss};
  print "committed_instr=$t{spike_instr}\ncommitted_loads=$t{trace_loads}\ncommitted_stores=$t{trace_stores}\n";
  print "committed_basis=Spike commit log of the same ELF\n";
  print "distinct_lines=$t{distinct_lines}\ndistinct_lines_16=", ($t{distinct_lines_16} // "n/c"), "\n";
  print "loads_seen=", $g->("loads_req"), "\nloads_seen_basis=committed loads replayed (monitor-classified)\n";
  print "wrongpath_loads=0\nuncached_loads=0\nread_req=-\n";
  print "stores_seen=", $g->("stores_req"), "\nstores_seen_basis=committed stores replayed (monitor-classified, + END marker)\n";
  print "lines_fetched=", (defined $miss ? $miss + $pf : "n/c"), "\n";
  print "load_misses=", $g->("loads_miss"), "\nstore_misses=", $g->("stores_miss"), "\nprefetch_fills=$pf\n";
  print "merged=", $g->("all_merged"), "\nmerged_loads=", $g->("loads_merged"), "\nmerged_stores=", $g->("stores_merged"), "\n";
  print "vc_hits=", $g->("all_vc"), "\nloadpipe_hits=-\nloadpipe_misses=-\n";
  print "load_requests=", $g->("loads_req"), "\nload_hits=", $g->("loads_hit"), "\n";
  print "store_requests=", $g->("stores_req"), "\nstore_hits=", $g->("stores_hit"), "\n";
  print "exact_basis=committed accesses (monitor, exact)\n";
  print "hit_pct_own=", $g->("all_pct"), "\nhit_pct_basis=monitor hit / requests\n";
  print "cycles=", $g->("cycles"), "\ncycles_note=trace replay, not a core\n";
  print "accesses_sent=", $g->("sent"), "\nanswers=", $g->("answers"), "\nloads_checked=", $g->("checked"), "\n";
  print "prefetch_useful=", $g->("pf_useful"), "\n";
' "$OUT/v8_hit_miss_report.txt" "$OUT/log.txt" "$OUT/trace_summary.txt" > "$OUT/counts.body" 2>/dev/null || echo "note: report incomplete" >> "$OUT/counts.body"
if grep -q "TEST PASSED" "$OUT/log.txt"; then VERDICT="PASS"; else VERDICT="FAIL"; fi
DETAIL="$(grep -m1 -E 'summary:' "$OUT/log.txt" | cut -c1-200 || true)"
[ "$VERDICT" = PASS ] || DETAIL="$(grep -m1 -E 'ERROR|TEST FAILED' "$OUT/log.txt" | cut -c1-240 || echo 'no TEST PASSED line')"
{
  echo "way=$WAY_ID"; echo "label=$WAY_LABEL"; echo "design=cache_v8 (trace replay)"; echo "cache_shape=$CACHE_SHAPE"
  echo "line_bytes=$LINE_BYTES"; echo "prefetch=$([ "$PF" = 1 ] && echo on || echo off)"
  echo "driver=Spike trace replay (committed accesses only, up to $MAX_INFLIGHT in flight)"
  echo "simulator=$SIM"; echo "verdict=$VERDICT"
  grep -E '^(elf_sha256|image_sha256)=' "$OUT/elf_sha256.txt"
  cat "$OUT/counts.body"
} > "$OUT/counts.txt"
rm -f "$OUT/counts.body"
echo "$VERDICT $WAY_ID ($SIM, pf=$PF): $DETAIL" | tee "$OUT/verdict.txt"
cat "$OUT/v8_hit_miss_report.txt" | head -8
[ "$VERDICT" = PASS ]
