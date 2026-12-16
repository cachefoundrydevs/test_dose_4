#!/usr/bin/env bash
# ======================================================================================================================
# run.sh - way 4: the ELF on XiangShan (MinimalConfig core + DefaultConfig L1D shape), D-cache XSPerf counters
# ======================================================================================================================
# PURPOSE  Same as test_dose_4 xiangshan_cva6_bin.yml, for any ELF:
#            1. ELF check + hash (common/), flat image from 0x8000_0000 (common/elf_tool.pl image: perl, no python)
#            2. the emu (XiangShan's Verilator simulator): --emu PATH, or built here (see SOURCE) with
#               make emu CONFIG=MinimalL1D64Config EMU_THREADS=1 WITH_CHISELDB=0 WITH_CONSTANTIN=0 JVM_XMX=12g
#               (~37 min, ~11.4 GB peak; add swap). Built once, kept in <work>/emu_cached/.
#            3. emu -i image.bin --no-diff -C MAX_CYCLES --force-dump-result: the run ENDS AT THE CYCLE LIMIT.
#               XiangShan stops by itself only on its own "good trap" instruction, which a CVA6-style program does not
#               have; the counters are dumped at the limit. Committed instructions therefore include the program's
#               final loop. That is harmless only if the loop makes no memory access (CoreMark: "j ."). A program that
#               keeps storing after its end (e.g. a riscv-tests write_tohost loop) inflates the store counts: with
#               --ref (Spike counts) the committed loads / stores are compared and any excess is flagged.
#            4. counters: [PERF] lines of memBlock.inner.dcache / sbuffer / lsq and backend rob commit counters.
# SOURCE   --emu PATH        use this emu, nothing is built
#          --xs-dir DIR      build in this XiangShan tree (with submodules); the config class is appended if missing
#          --source src      (default if src/ exists) copy src/ (the reviewed copy of XiangShan ab70188 with the
#                            submodules make init checks out) to <work>/xs and build there; src/ is never changed
#          --source clone    clone XS_COMMIT into <work>/xs and run make init-force (as the CI does)
#          Tools: Java, mill, Verilator, clang, make: easiest inside XiangShan's container XS_ENV_IMAGE (README).
# INPUTS   run.sh <elf> [--out DIR] [--emu PATH] [--xs-dir DIR] [--source src|clone] [--work DIR]
#                 [--max-cycles N] [--ref trace_summary.txt]
#            --ref  key=value file with spike_instr / trace_loads / trace_stores (common/spike_trace.sh output);
#                   run_all.sh passes the one of way 1
# OUTPUTS  <out>/verdict.txt, counts.txt, elf_sha256.txt, log.txt (emu output without [PERF] lines),
#          perf_core.txt (all [PERF] lines, prefix stripped), perf_dcache_nonzero.txt, image_info.txt, build_info.txt
# NETWORK  only with --source clone: github.com/OpenXiangShan/XiangShan + its submodules; the build itself (mill) may
#          download Scala dependencies (coursier) on the first build
# EXAMPLE  bash 4_xiangshan/run.sh coremark.elf --out /tmp/r/4_xiangshan --ref /tmp/r/trace/trace_summary.txt
# ======================================================================================================================
set -euo pipefail
WAY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMMON="$(cd "$WAY_DIR/../common" && pwd)"
usage() { sed -n '/^# SOURCE/,/^# OUTPUTS/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
[ $# -ge 1 ] || usage
ELF="$1"; shift
# shellcheck disable=SC1091
. "$WAY_DIR/config/xiangshan.conf"
OUT="$WAY_DIR/results/$(date +%Y%m%d_%H%M%S)"; EMU=""; XS=""; SOURCE=""; WORK="$WAY_DIR/work"; REF=""
while [ $# -gt 0 ]; do
  case "$1" in
    --out) OUT="$2"; shift 2 ;;
    --emu) EMU="$2"; shift 2 ;;
    --xs-dir) XS="$2"; shift 2 ;;
    --source) SOURCE="$2"; shift 2 ;;
    --work) WORK="$2"; shift 2 ;;
    --max-cycles) MAX_CYCLES="$2"; shift 2 ;;
    --ref) REF="$2"; shift 2 ;;
    *) echo "ERROR: unknown option $1" >&2; usage ;;
  esac
done
[ -f "$ELF" ] || { echo "ERROR: ELF not found: $ELF" >&2; exit 1; }
ELF="$(cd "$(dirname "$ELF")" && pwd)/$(basename "$ELF")"
mkdir -p "$OUT" "$WORK"; OUT="$(cd "$OUT" && pwd)"; WORK="$(cd "$WORK" && pwd)"
WAY_ID=4_xiangshan
echo "== $WAY_ID: ELF $ELF -> $OUT"
fail() { echo "FAIL $WAY_ID: $*" | tee "$OUT/verdict.txt"; exit 1; }

# ---- 1. ELF, image ----
perl "$COMMON/elf_tool.pl" check "$ELF" --allow-rvc > "$OUT/elf_check.txt" || fail "ELF check: $(grep reason= "$OUT/elf_check.txt" | cut -d= -f2-)"
bash "$COMMON/hash_binary.sh" "$ELF" "$OUT/elf_sha256.txt" > /dev/null
perl "$COMMON/elf_tool.pl" image "$ELF" "$OUT/image.bin" --ram-base "$RAM_BASE_HEX" | tee "$OUT/image_info.txt"

# ---- 2. emu ----
if [ -z "$EMU" ]; then
  CACHED="$WORK/emu_cached/emu-${XS_COMMIT:0:7}-$XS_CONFIG"
  if [ -x "$CACHED" ]; then EMU="$CACHED"; echo "emu from $CACHED"
  else
    if [ -z "$XS" ]; then
      [ -z "$SOURCE" ] && { [ -f "$WAY_DIR/src/Makefile" ] && SOURCE=src || SOURCE=clone; }
      XS="$WORK/xs"
      if [ ! -d "$XS" ]; then
        if [ "$SOURCE" = src ]; then
          [ -f "$WAY_DIR/src/Makefile" ] || fail "--source src: $WAY_DIR/src has no XiangShan tree"
          echo "copying src/ to $XS"; cp -a "$WAY_DIR/src" "$XS"
        elif [ "$SOURCE" = clone ]; then
          git clone -q "$XS_REPO" "$XS"; git -C "$XS" checkout -q "$XS_COMMIT"
          git config --global --add safe.directory '*' 2>/dev/null || true
          ( cd "$XS" && make init-force ) > "$OUT/init.log" 2>&1 || { tail -40 "$OUT/init.log"; fail "make init-force"; }
        else fail "--source must be src or clone"; fi
      fi
    fi
    XS="$(cd "$XS" && pwd)"
    C="$XS/src/main/scala/top/Configs.scala"
    [ -f "$C" ] || fail "$XS is not a XiangShan tree"
    grep -q "class MinimalConfig" "$C" || fail "no MinimalConfig in $C"
    grep -q "class $XS_CONFIG" "$C" || cat "$WAY_DIR/config/MinimalL1D64Config.scala" >> "$C"
    for T in java make verilator; do command -v "$T" >/dev/null || fail "$T not found: build inside $XS_ENV_IMAGE (README)"; done
    { java -version 2>&1 | head -1; verilator --version; (mill --version 2>&1 || true) | head -1; (clang --version 2>/dev/null || true) | head -1; } | tee "$OUT/build_info.txt"
    echo "building emu $XS_CONFIG in $XS (log build.log; ~40 min, ~12 GB memory)"
    set +e
    # shellcheck disable=SC2086
    ( cd "$XS" && export NOOP_HOME="$XS" && make emu CONFIG="$XS_CONFIG" $BUILD_FLAGS -j"$JOBS" ) > "$OUT/build.log" 2>&1
    RC=$?
    set -e
    [ $RC -eq 0 ] || { tail -30 "$OUT/build.log"; fail "make emu (exit $RC)"; }
    mkdir -p "$WORK/emu_cached"; cp -L "$XS/build/emu" "$CACHED"; EMU="$CACHED"
  fi
fi
[ -x "$EMU" ] || fail "emu not executable: $EMU"
echo "emu=$EMU xs_commit=$XS_COMMIT config=$XS_CONFIG max_cycles=$MAX_CYCLES" | tee -a "$OUT/build_info.txt"

# ---- 3. run ----
set +e
timeout "$RUN_TIMEOUT" "$EMU" -i "$OUT/image.bin" --no-diff -C "$MAX_CYCLES" --force-dump-result > "$OUT/run_full.log" 2>&1
RC=$?
set -e
echo "emu exit code $RC" >> "$OUT/run_full.log"
perl -pe 's/\e\[[0-9;]*m//g' "$OUT/run_full.log" > "$OUT/run_clean.log"; rm -f "$OUT/run_full.log" "$OUT/image.bin"
grep -v '^\[PERF' "$OUT/run_clean.log" > "$OUT/log.txt" || true
grep '^\[PERF' "$OUT/run_clean.log" | sed -E 's/.*core_with_l2\.core\.//' > "$OUT/perf_core.txt" || true
rm -f "$OUT/run_clean.log"
grep -E 'memBlock\.inner\.(dcache|sbuffer|lsq)' "$OUT/perf_core.txt" | awk -F, '$2+0!=0' > "$OUT/perf_dcache_nonzero.txt" || true

# ---- 4. counts and verdict ----
perl -e '
  use strict; use warnings;
  my ($perf, $log, $ref) = @ARGV;
  my @p; open(my $f, "<", $perf) or die; while (<$f>) { chomp; push @p, [$1, $2] if /^(.*?),\s*(-?\d+)\s*$/; }
  my $sum = sub { my $re = shift; my ($s, $n) = (0, 0); for (@p) { if ($_->[0] =~ $re) { $s += $_->[1]; $n++; } } $n ? $s : "n/c" };
  my %c = (
    instr  => $sum->(qr/ctrlBlock\.rob: commitInstr$/),       loads  => $sum->(qr/ctrlBlock\.rob: commitInstrLoad$/),
    stores => $sum->(qr/ctrlBlock\.rob: commitInstrStore$/),  ldreq  => $sum->(qr/dcache\.ldu_\d+: load_req$/),
    ldhit  => $sum->(qr/dcache\.ldu_\d+: load_hit$/),         ldmiss => $sum->(qr/dcache\.ldu_\d+: load_miss$/),
    alloc  => $sum->(qr/missQueue: miss_req_allocate$/),      lalloc => $sum->(qr/missQueue: miss_req_load_allocate$/),
    salloc => $sum->(qr/missQueue: miss_req_store_allocate$/),mload  => $sum->(qr/missQueue: miss_req_merge_load$/),
    merged => $sum->(qr/missQueue\.entries_\d+: miss_req_merged$/), primary => $sum->(qr/missQueue\.entries_\d+: miss_req_primary$/),
    sbin   => $sum->(qr/inner\.sbuffer: sbuffer_req_fire$/),  sbout  => $sum->(qr/inner\.sbuffer: dcache_req_fire$/),
  );
  my $num = sub { $_[0] =~ /^-?\d+$/ };
  my $d = sub { my ($a, $b, $c) = @_; ($num->($a) && $num->($b) && (!defined $c || $num->($c))) ? $a - $b - ($c // 0) : "n/c" };
  my ($cyc, $ins) = ("n/c", "n/c"); my $trap = "";
  open(my $l, "<", $log) or die;
  while (<$l>) { ($ins, $cyc) = ($1, $2) if /instrCnt = (\d+), cycleCnt = (\d+)/; $trap = $1 if /(HIT GOOD TRAP|HIT BAD TRAP|ABORT[^\n]*)/; }
  print "committed_instr=$c{instr}\ncommitted_loads=$c{loads}\ncommitted_stores=$c{stores}\n";
  print "committed_basis=rob commit counters to the cycle limit (instructions include the final loop)\n";
  print "loads_seen=$c{ldreq}\nloads_seen_basis=load-pipe requests (incl. replays and speculation)\n";
  print "wrongpath_loads=n/c\nuncached_loads=-\nread_req=-\n";
  print "stores_seen=$c{sbout}\nstores_seen_basis=store-buffer line writes to the D-cache\nstores_into_sbuffer=$c{sbin}\n";
  print "lines_fetched=$c{alloc}\nload_misses=$c{lalloc}\nstore_misses=$c{salloc}\n";
  print "prefetch_fills=", $d->($c{alloc}, $c{lalloc}, $c{salloc}), "\n";
  print "merged=$c{merged}\nmerged_loads=$c{mload}\nmerged_stores=", $d->($c{merged}, $c{mload}), "\n";
  print "miss_queue_primary=$c{primary}\nvc_hits=-\nloadpipe_hits=$c{ldhit}\nloadpipe_misses=$c{ldmiss}\n";
  print "load_requests=$c{loads}\nload_hits=", $d->($c{loads}, $c{lalloc}, $c{mload}), "\n";
  print "store_requests=$c{sbout}\nstore_hits=", $d->($c{sbout}, $c{salloc}, $d->($c{merged}, $c{mload})), "\n";
  print "exact_basis=loads: committed (hits derived); stores: store-buffer line writes\n";
  printf "hit_pct_own=%s\n", ($num->($c{ldreq}) && $c{ldreq} > 0 && $num->($c{ldhit})) ? sprintf("%.3f", 100 * $c{ldhit} / $c{ldreq}) : "n/c";
  print "hit_pct_basis=load-pipe hit / load_req (replays included)\n";
  print "cycles=n/c\ncycles_note=no program exit detected; emu cycleCnt $cyc (limit)\nemu_cycles=$cyc\nemu_instr=$ins\n";
  print "emu_trap=", ($trap ne "" ? $trap : "none (cycle limit)"), "\n";
  # reference check (Spike counts of the same ELF)
  my %r; if ($ref && open(my $rf, "<", $ref)) { while (<$rf>) { chomp; $r{$1} = $2 if /^(\w+)=(.*)$/; } }
  my ($v, $why) = ("RAN", "no reference counts given (--ref): committed counts not checked");
  if (!$num->($c{loads}) || !$num->($c{stores})) { ($v, $why) = ("FAIL", "no rob commit counters in the output"); }
  elsif (defined $r{trace_loads}) {
    my @bad;
    push @bad, "committed loads $c{loads} vs Spike $r{trace_loads}" if $c{loads} != $r{trace_loads};
    push @bad, "committed stores $c{stores} vs Spike $r{trace_stores}" if $c{stores} != $r{trace_stores};
    if (!@bad) { ($v, $why) = ("PASS", "committed loads / stores = Spike ($c{loads} / $c{stores}); ended at the cycle limit"); }
    else {
      my $hint = ($c{stores} > $r{trace_stores} || $c{loads} > $r{trace_loads}) ? " (excess: the program keeps accessing memory after its end, counts inflated)"
                                                                               : " (missing: cycle limit too small, raise --max-cycles)";
      ($v, $why) = ("FAIL", join("; ", @bad) . $hint);
    }
  }
  print "verdict=$v\nverdict_detail=$why\n";
' "$OUT/perf_core.txt" "$OUT/log.txt" "$REF" > "$OUT/counts.body"
VERDICT="$(grep '^verdict=' "$OUT/counts.body" | cut -d= -f2)"; WHY="$(grep '^verdict_detail=' "$OUT/counts.body" | cut -d= -f2-)"
[ "$RC" -eq 124 ] && { VERDICT=FAIL; WHY="emu timed out after $RUN_TIMEOUT s; $WHY"; }
{
  echo "way=$WAY_ID"; echo "label=XiangShan L1D"; echo "design=XiangShan ${XS_COMMIT:0:7} $XS_CONFIG"; echo "cache_shape=$CACHE_SHAPE"
  echo "line_bytes=$LINE_BYTES"; echo "prefetch=Stream / Stride / Berti present (fills split in prefetch_fills)"
  echo "driver=full XiangShan core (MinimalConfig + 64 KB L1D)"; echo "simulator=XiangShan emu (Verilator)"
  echo "verdict=$VERDICT"
  grep -E '^(elf_sha256|image_sha256)=' "$OUT/elf_sha256.txt"
  grep -vE '^verdict(_detail)?=' "$OUT/counts.body"
} > "$OUT/counts.txt"
rm -f "$OUT/counts.body"
echo "$VERDICT $WAY_ID: $WHY (emu exit $RC)" | tee "$OUT/verdict.txt"
[ "$VERDICT" != FAIL ]
