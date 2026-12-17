#!/usr/bin/env bash
# ======================================================================================================================
# run.sh - way 5: HPDcache standalone (cv-hpdcache 963b0870), replaying the trace_tb ACCESS + MEM files, Verilator
# ======================================================================================================================
# PURPOSE  Cache-only comparison with the SAME two input files as our generic testbench (../../trace_tb/):
#            1. checks the pair with trace_tb/tools/check_files.pl (files that do not belong together fail here)
#            2. builds tb/tb_hpdcache_trace.sv + HPDcache (src/rtl/hpdcache.Flist, the RAM models and ECC files of
#               src/rtl/tb/hpdcache.vlt.Flist, the AXI adapters of src/rtl/src/utils, config/axi_pkg.sv) + the AXI
#               memory model trace_tb/tb/axi_mem_slave_file.v with Verilator (--binary --timing); the shape and options
#               come from config/hpdcache_trace.conf (every CONF_HPDCACHE_* becomes a +define+)
#            3. runs it: every load value is checked, the memory side is served from the MEM file over AXI
#            4. writes counts.txt (keys read by ../common/collect.pl) and verdict.txt
#          src/ is never changed. Build products go to <work>/obj_pf<0|1> and are reused while the build inputs are
#          the same (stamp = sha256 of the command line and every source file).
# INPUTS   run.sh <access.txt> <mem.txt> [--out DIR] [--pf 0|1] [--elf FILE] [--trace-summary FILE] [--work DIR]
#                 [--inflight N] [--mem-latency N] [--rebuild] [--no-check]
#            --pf 0|1            HPDcache prefetcher (hwpf_stride, armed by the bench, see README) off (default) / on
#            --elf FILE          the program the files were made from: hashed with ../common/hash_binary.sh so the
#                                comparison can prove "same binary" (without it elf_sha256 / image_sha256 = n/c)
#            --trace-summary F   trace_summary.txt of ../common/spike_trace.sh: committed instructions, distinct lines
#            --inflight N        requests in flight (default MAX_INFLIGHT of the conf, 8)
#            --mem-latency N     AXI memory read latency AR -> first R beat (default 1)
# OUTPUTS  <out>/verdict.txt, counts.txt, log.txt (simulation), build.log, check_files.txt, hpdcache_counts.txt (raw),
#          build_info.txt, [elf_sha256.txt]
# NEEDS    bash, perl, sha256sum, Verilator >= 5.0 (--binary --timing), a C++ compiler, make
# EXAMPLE  bash 5_hpdcache/run.sh /tmp/t/access.txt ../trace_tb/data/coremark/cva6_80000000/mem.txt --out /tmp/r/5_hpdcache
# ======================================================================================================================
set -euo pipefail
WAY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"          # absolute: nothing below depends on the cwd
COMMON="$(cd "$WAY_DIR/../common" && pwd)"
TRACE_TB="$(cd "$WAY_DIR/../../trace_tb" && pwd)"
SRC="$WAY_DIR/src"                                                # = HPDCACHE_DIR of the upstream file lists
usage() { sed -n '/^# INPUTS/,/^# OUTPUTS/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
[ $# -ge 2 ] || usage
abspath() { local p="$1"; [ -e "$p" ] || { echo "ERROR: not found: $p" >&2; exit 2; }; echo "$(cd "$(dirname "$p")" && pwd)/$(basename "$p")"; }
ACCESS="$(abspath "$1")"; MEM="$(abspath "$2")"; shift 2

# shellcheck disable=SC1091
. "$WAY_DIR/config/hpdcache_trace.conf"
OUT="$WAY_DIR/results/$(date +%Y%m%d_%H%M%S)"; WORK="$WAY_DIR/work"; ELF=""; TSUM=""; REBUILD=0; CHECK=1
SIM_TIMEOUT="${SIM_TIMEOUT:-7200}"
while [ $# -gt 0 ]; do
  case "$1" in
    --out) OUT="$2"; shift 2 ;;
    --pf) PF="$2"; shift 2 ;;
    --elf) ELF="$(abspath "$2")"; shift 2 ;;
    --trace-summary) TSUM="$(abspath "$2")"; shift 2 ;;
    --work) WORK="$2"; shift 2 ;;
    --inflight) MAX_INFLIGHT="$2"; shift 2 ;;
    --mem-latency) MEM_READ_LATENCY="$2"; shift 2 ;;
    --rebuild) REBUILD=1; shift ;;
    --no-check) CHECK=0; shift ;;
    *) echo "ERROR: unknown option $1" >&2; usage ;;
  esac
done
case "$PF" in 0|1) ;; *) echo "ERROR: --pf must be 0 or 1" >&2; exit 2 ;; esac
mkdir -p "$OUT" "$WORK"; OUT="$(cd "$OUT" && pwd)"; WORK="$(cd "$WORK" && pwd)"
[ "$PF" = 1 ] && WAY_LABEL="$WAY_LABEL, prefetch on"
echo "== $WAY_ID ($WAY_LABEL): $ACCESS + $MEM -> $OUT"
fail() { echo "FAIL $WAY_ID: $*" | tee "$OUT/verdict.txt"; exit 1; }
command -v verilator >/dev/null || fail "verilator not on PATH"
command -v sha256sum >/dev/null || fail "sha256sum not on PATH"

# ---- 1. input pair check and hashes ----
if [ "$CHECK" = 1 ]; then
  perl "$TRACE_TB/tools/check_files.pl" "$ACCESS" "$MEM" > "$OUT/check_files.txt" 2>&1 \
    || fail "check_files.pl: the ACCESS and MEM files do not belong together (see check_files.txt)"
fi
if [ -n "$ELF" ]; then bash "$COMMON/hash_binary.sh" "$ELF" "$OUT/elf_sha256.txt" > /dev/null; fi

# ---- 2. build ----
FLIST_FILES() {                                                   # .sv lines of an upstream Flist, ${HPDCACHE_DIR} replaced
  perl -ne 's/\r//; s/\$\{HPDCACHE_DIR\}/$ENV{HPDCACHE_DIR}/g; s/^\s+|\s+$//g; print "$_\n" if /\.sv$/ && !/^(#|\/\/)/' "$1"
}
export HPDCACHE_DIR="$SRC"
ALL=(); while IFS= read -r f; do ALL+=("$f"); done < <(FLIST_FILES "$SRC/rtl/hpdcache.Flist")
EXTRA=(); while IFS= read -r f; do case "$f" in "$SRC"/*) EXTRA+=("$f") ;; esac; done < <(FLIST_FILES "$SRC/rtl/tb/hpdcache.vlt.Flist")
# order: hpdcache_pkg first, then axi_pkg (used by the AXI adapters), then the rest of the upstream list
SRCS=("${ALL[0]}" "$WAY_DIR/config/axi_pkg.sv" "${ALL[@]:1}" "${EXTRA[@]}"
      "$SRC/rtl/src/utils/hpdcache_mem_to_axi_read.sv" "$SRC/rtl/src/utils/hpdcache_mem_to_axi_write.sv"
      "$TRACE_TB/tb/axi_mem_slave_file.v" "$WAY_DIR/tb/tb_hpdcache_trace.sv")
case "${ALL[0]}" in */hpdcache_pkg.sv) ;; *) fail "hpdcache.Flist no longer starts with hpdcache_pkg.sv (${ALL[0]})" ;; esac
for f in "${SRCS[@]}"; do [ -f "$f" ] || fail "source file missing: $f"; done
DEFS=()
while IFS= read -r kv; do DEFS+=("+define+$kv"); done < <(grep -E '^CONF_HPDCACHE_[A-Z_]+=' "$WAY_DIR/config/hpdcache_trace.conf" | sed 's/[[:space:]]*#.*$//; s/[[:space:]]*$//')
DEFS+=("+define+PF_ON=$PF" "+define+PF_ENGINES=$PF_ENGINES" "+define+PF_LINES=$PF_LINES" "+define+MEM_LINES=$MEM_LINES")
OBJ="$WORK/obj_pf$PF"
VFLAGS=(--binary --timing -j 0 -O3 --top-module tb_hpdcache_trace --assert --x-assign unique --x-initial unique
        -Wno-fatal -Wno-lint -Wno-style -Wno-UNOPTFLAT -Wno-MULTIDRIVEN -Wno-BLKANDNBLK -Wno-TIMESCALEMOD
        "+incdir+$SRC/rtl/include" "+incdir+$SRC/rtl/src" "+incdir+$SRC/rtl/src/utils/ecc"
        "${DEFS[@]}" "$SRC/rtl/src/hpdcache.vlt")
VV="$(verilator --version | head -1)"
STAMP="$( { echo "$VV"; printf '%s\n' "${VFLAGS[@]}" "${SRCS[@]}"; sha256sum "${SRCS[@]}" "$SRC/rtl/src/hpdcache.vlt"; } | sha256sum | cut -c1-64)"
{
  echo "simulator=$VV"; echo "pf=$PF"; echo "build_stamp=$STAMP"; echo "sources=${#SRCS[@]}"
  printf 'define %s\n' "${DEFS[@]}"; printf 'source %s\n' "${SRCS[@]}"
} > "$OUT/build_info.txt"
if [ "$REBUILD" = 1 ] || [ ! -x "$OBJ/Vtb_hpdcache_trace" ] || [ "$(cat "$OBJ/stamp.txt" 2>/dev/null)" != "$STAMP" ]; then
  echo "building ($VV, ${#SRCS[@]} files, PF=$PF) -> $OBJ"
  rm -rf "$OBJ"; mkdir -p "$OBJ"
  set +e
  verilator "${VFLAGS[@]}" -Mdir "$OBJ" "${SRCS[@]}" > "$OUT/build.log" 2>&1
  BUILD_RC=$?
  set -e
  [ "$BUILD_RC" -eq 0 ] && [ -x "$OBJ/Vtb_hpdcache_trace" ] || { tail -40 "$OUT/build.log"; fail "Verilator build failed (exit $BUILD_RC, see build.log)"; }
  echo "$STAMP" > "$OBJ/stamp.txt"
else
  echo "reusing the build in $OBJ (same stamp)" | tee "$OUT/build.log"
fi

# ---- 3. run (inside <out>/run, file names short: the bench keeps at most 256 characters) ----
RUN="$OUT/run"; mkdir -p "$RUN"
cp "$ACCESS" "$RUN/access.txt"; cp "$MEM" "$RUN/mem.txt"
set +e
( cd "$RUN" && timeout "$SIM_TIMEOUT" "$OBJ/Vtb_hpdcache_trace" +ACCESS_FILE=access.txt +MEM_FILE=mem.txt \
    "+MAX_INFLIGHT=$MAX_INFLIGHT" "+MEM_READ_LATENCY=$MEM_READ_LATENCY" "+MEM_WRITE_LATENCY=$MEM_WRITE_LATENCY" \
    "+HANG_CYCLES=$HANG_CYCLES" "+MAX_CYCLES=$MAX_CYCLES" +COUNTS_FILE=hpdcache_counts.txt ) > "$OUT/log.txt" 2>&1
RUN_RC=$?
set -e
echo "simulation exit code $RUN_RC" >> "$OUT/log.txt"
[ -f "$RUN/hpdcache_counts.txt" ] && cp "$RUN/hpdcache_counts.txt" "$OUT/hpdcache_counts.txt"
cp "$RUN/uart_out.txt" "$OUT/" 2>/dev/null || true
rm -f "$RUN/access.txt" "$RUN/mem.txt"

VERDICT=FAIL
if [ "$RUN_RC" -eq 124 ]; then DETAIL="timeout after $SIM_TIMEOUT s"
elif grep -q '^TEST PASSED' "$OUT/log.txt" && [ "$RUN_RC" -eq 0 ]; then VERDICT=PASS; DETAIL="$(grep -m1 '^summary: ACCESS' "$OUT/log.txt" | cut -c1-200)"
else DETAIL="$(grep -m1 -E 'ERROR|TEST FAILED|%Error|Assertion' "$OUT/log.txt" | cut -c1-240 || echo "no TEST PASSED line (exit $RUN_RC)")"; fi

# ---- 4. counts.txt (keys of ../common/collect.pl, same set as 1_cache_v8_pf_off/run.sh) ----
{
  echo "way=$WAY_ID"; echo "label=$WAY_LABEL"; echo "design=cv-hpdcache 963b0870 standalone (trace replay)"
  echo "cache_shape=$CACHE_SHAPE"; echo "line_bytes=$LINE_BYTES"
  echo "prefetch=$([ "$PF" = 1 ] && echo "on (hwpf_stride x$PF_ENGINES, armed by the bench, $PF_LINES lines)" || echo off)"
  echo "driver=trace replay, one requester port (committed accesses only, up to $MAX_INFLIGHT in flight)"
  echo "simulator=$VV"; echo "verdict=$VERDICT"
  if [ -f "$OUT/elf_sha256.txt" ]; then grep -E '^(elf_sha256|image_sha256)=' "$OUT/elf_sha256.txt" || true
  else echo "elf_sha256=n/c"; echo "image_sha256=n/c"; fi
  echo "access_sha256=$(sha256sum < "$ACCESS" | cut -c1-64)"; echo "mem_sha256=$(sha256sum < "$MEM" | cut -c1-64)"
  perl -e '
    my ($raw, $access, $tsum, $lat) = @ARGV;
    my %v; if (open(my $f, "<", $raw)) { while (<$f>) { s/\r?\n$//; $v{$1} = $2 if /^(\w+)=(.*)$/; } close $f; }
    my %t; if ($tsum ne "" && open(my $f, "<", $tsum)) { while (<$f>) { s/\r?\n$//; $t{$1} = $2 if /^(\w+)=(.*)$/; } close $f; }
    my (%l64, %l16);
    open(my $af, "<", $access) or die; while (<$af>) { next if /^\s*(#|$)/; my @F = split; next unless @F >= 6 && $F[5];
      no warnings "portable"; $l64{int(hex($F[1]) / 64)} = 1; $l16{int(hex($F[1]) / 16)} = 1; } close $af;
    my $ok = defined $v{evt_read_miss} && defined $v{sent_loads};
    my $g = sub { defined $v{$_[0]} ? $v{$_[0]} : "n/c" };
    my ($cl, $cs) = $ok ? ($v{sent_loads} - $v{nc_loads}, $v{sent_stores} - $v{nc_stores}) : ("n/c", "n/c");
    my ($lm, $sm) = $ok ? ($v{evt_read_miss} - $v{evt_write_miss}, $v{evt_write_miss}) : ("n/c", "n/c");
    print "committed_instr=", ($t{spike_instr} // "n/c"), "\n";
    print "committed_loads=", $g->("sent_loads"), "\ncommitted_stores=", $g->("sent_stores"), "\n";
    print "committed_basis=ACCESS file (", ($tsum ne "" ? "Spike commit log of the same ELF" : "as given"), ")\n";
    print "distinct_lines=", ($t{distinct_lines} // scalar keys %l64), "\ndistinct_lines_16=", ($t{distinct_lines_16} // scalar keys %l16), "\n";
    print "loads_seen=$cl\nloads_seen_basis=cacheable loads of the ACCESS file (replay: no wrong path)\n";
    print "wrongpath_loads=0\nuncached_loads=", $g->("nc_loads"), "\nread_req=", $g->("evt_read_req"), "\n";
    print "stores_seen=$cs\nstores_seen_basis=cacheable stores of the ACCESS file\n";
    print "lines_fetched=", $g->("axi_line_reads"), "\n";
    print "load_misses=$lm\nstore_misses=$sm\n";
    print "prefetch_fills=", ($ok ? $v{axi_line_reads} - $v{evt_read_miss} : "n/c"), "\n";
    print "merged=", $g->("evt_on_hold"), "\nmerged_loads=-\nmerged_stores=-\nmerged_note=requests on hold (replay table, any reason), not split\n";
    print "vc_hits=-\nloadpipe_hits=-\nloadpipe_misses=-\n";
    print "load_requests=$cl\nload_hits=", ($ok ? $cl - $lm : "n/c"), "\n";
    print "store_requests=$cs\nstore_hits=", ($ok ? $cs - $sm : "n/c"), "\n";
    print "exact_basis=cacheable accesses of the ACCESS file; misses from HPDcache events (load = read_miss - write_miss)\n";
    if ($ok && $cl + $cs > 0) { printf "hit_pct_own=%.3f\n", 100 * ($cl + $cs - $lm - $sm - $v{evt_on_hold}) / ($cl + $cs); }
    else { print "hit_pct_own=n/c\n"; }
    print "hit_pct_basis=(requests - primary misses - on hold) / requests (as way 3)\n";
    print "cycles=", $g->("cycles_first_to_last"), "\ncycles_note=trace replay, first request to last answer, AXI read latency $lat (HPDcache directory init excluded)\n";
    print "writebacks=", $g->("axi_line_writes"), "\naccesses_sent=", $g->("sent"), "\nanswers=", $g->("answered"), "\n";
    print "loads_checked=", $g->("loads_checked"), "\nprefetch_requests=", $g->("evt_prefetch"), "\nprefetch_arms=", $g->("pf_arms"), "\n";
    print "prefetch_useful=n/c\nunknown_line_reads=", $g->("unknown_line_reads"), "\n";
  ' "$OUT/hpdcache_counts.txt" "$ACCESS" "$TSUM" "$MEM_READ_LATENCY"
} > "$OUT/counts.txt"
echo "$VERDICT $WAY_ID (pf=$PF): $DETAIL" | tee "$OUT/verdict.txt"
grep -E '^summary:' "$OUT/log.txt" || true
[ "$VERDICT" = PASS ]
