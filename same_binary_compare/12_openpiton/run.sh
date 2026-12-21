#!/usr/bin/env bash
# ======================================================================================================================
# run.sh - way 12: the ELF on OpenPiton (1 x 1 tile, CVA6 core, private L1.5, L2 slice), counts from the chip's wires
# ======================================================================================================================
# IN SIMPLE WORDS  OpenPiton 1c6bfd2 with its CVA6 (Ariane) submodule 4c01614, simulated with Verilator through
#          OpenPiton's own build driver "sims" (the route upstream CI uses: sims -sys=manycore -x_tiles=1 -y_tiles=1
#          -vlt_build -ariane). The GIVEN ELF runs unchanged:
#            1. ELF check (entry 0x8000_0000, tohost, segments inside the window) + hash (common/)
#            2. image: common/elf_tool.pl image -> config/make_image.pl -> mem.image (format of piton/tools/bin/rv64_img)
#            3. sources: a full OpenPiton checkout at PITON_COMMIT with piton/verif and the ariane submodule (src/ of this
#               folder is a reference copy WITHOUT both: it cannot be built). --piton-dir DIR, or cloned into --work.
#               config/check_hier_paths.pl checks every probe of config/sb_monitor.v first.
#            4. build (skipped if the same inputs were built before): work copy of the tree (no .git, no verif/diag),
#               config/overlay.pl adds the monitor to cmp_top, config/tool_wrappers.sh bounds "make -j" and provides
#               riscv64-unknown-elf-* for the boot ROMs, then sims -vlt_build with the cache shape of --shape
#               (+ --no-timing for Verilator >= 5). The binary is kept as <work>/build_<shape>/bin/Vcmp_top (+ .stamp).
#            5. run: Vcmp_top in a fresh folder with mem.image and an empty diag.ev (both read by OpenPiton's C++ memory
#               model / my_top.cpp); config/sb_monitor.v ends the run on the store to tohost accepted by the L1.5 and
#               prints "SB key=value" lines
#          PASS = load checksum equal AND end on tohost AND tohost value (low word) = 1 (HTIF exit code 0). An even
#          value = HTIF syscall (not served here): FAIL. tohost not 8-byte aligned = RAN.
# WHICH CACHE IS "THE D-CACHE" OF THIS COLUMN  the private D-side of the tile = CVA6 L1D (write-through, 16 B lines)
#          + OpenPiton L1.5 (write-back, 16 B lines), seen as ONE cache: requests are counted at the CVA6 L1D ports,
#          lines_fetched = 16-byte data-line requests of the L1.5 to the L2 (load + store fills, I-fills excluded).
#          The L1D-alone and L1.5-alone numbers are written as extra keys (l1d_*, l15_*, noc1_*).
# INPUTS   run.sh <elf> [--out DIR] [--piton-dir DIR] [--work DIR] [--shape piton|target] [--max-cycles N] [--jobs N]
#                 [--rebuild]
#          run.sh --build-only [--out DIR] [--piton-dir DIR] [--work DIR] [--shape piton|target] [--jobs N] [--rebuild]
#            --shape piton   upstream defaults: L1D 8 KB/4, L1.5 8 KB/4, L2 64 KB/4 (default; what upstream CI builds)
#            --shape target  L1D 16 KB/4 (4-way maximum, VIPT assert), L1.5 64 KB/4, L2 256 KB/4
# OUTPUTS  <out>/verdict.txt, counts.txt, elf_sha256.txt, log.txt, counts_raw.txt (the "SB" lines), elf_check.txt,
#          image_info.txt, hier_check.txt, build_info.txt, [build.log], mem.image
# TOOLS    bash, perl, git (only to clone), tar, sha256sum, timeout, make, g++, python3, dtc (device-tree-compiler),
#          Verilator (Ubuntu 24.04 apt 5.020; upstream used 4.014), riscv64-unknown-elf-gcc or xPack riscv-none-elf-gcc
# NETWORK  only when the OpenPiton tree is not given and not yet cloned in --work
# EXAMPLE  bash 12_openpiton/run.sh coremark.elf --out /tmp/r/12_openpiton --piton-dir ~/openpiton
# STATUS   written offline 2026-12-18: NOT built, NOT run.
# ======================================================================================================================
set -euo pipefail
WAY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMMON="$(cd "$WAY_DIR/../common" && pwd)"
CFG="$WAY_DIR/config"
usage() { sed -n '/^# INPUTS/,/^# OUTPUTS/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
[ $# -ge 1 ] || usage
BUILD_ONLY=0; ELF=""
if [ "$1" = --build-only ]; then BUILD_ONLY=1; shift; else ELF="$1"; shift; fi
# shellcheck disable=SC1091
. "$CFG/openpiton.conf"
OUT="$WAY_DIR/results/$(date +%Y%m%d_%H%M%S)"; TREE=""; WORK="$WAY_DIR/work"; REBUILD=0
while [ $# -gt 0 ]; do
  case "$1" in
    --out) OUT="$2"; shift 2 ;;
    --piton-dir) TREE="$2"; shift 2 ;;
    --work) WORK="$2"; shift 2 ;;
    --shape) SHAPE="$2"; shift 2 ;;
    --max-cycles) MAX_CYCLES="$2"; shift 2 ;;
    --jobs) JOBS="$2"; shift 2 ;;
    --rebuild) REBUILD=1; shift ;;
    --build-only) BUILD_ONLY=1; shift ;;
    *) echo "ERROR: unknown option $1" >&2; usage ;;
  esac
done
shape_settings "$SHAPE" || { echo "ERROR: --shape must be piton or target" >&2; exit 2; }
mkdir -p "$OUT" "$WORK"; OUT="$(cd "$OUT" && pwd)"; WORK="$(cd "$WORK" && pwd)"
WAY_ID=12_openpiton
fail() { echo "FAIL $WAY_ID: $*" | tee "$OUT/verdict.txt"; exit 1; }

# ---- 1. ELF ----
RAM_BASE_HEX="${RAM_BASE#0x}"
if [ "$BUILD_ONLY" = 0 ]; then
  [ -f "$ELF" ] || { echo "ERROR: ELF not found: $ELF" >&2; exit 1; }
  ELF="$(cd "$(dirname "$ELF")" && pwd)/$(basename "$ELF")"
  echo "== $WAY_ID: ELF $ELF -> $OUT (shape $SHAPE)"
  perl "$COMMON/elf_tool.pl" check "$ELF" --allow-rvc --ram-base "$RAM_BASE_HEX" --ram-bytes "$((PROGRAM_LIMIT_BYTES))" > "$OUT/elf_check.txt" \
    || fail "ELF check: $(grep reason= "$OUT/elf_check.txt" | cut -d= -f2-)"
  RAM_BASE_HEX="$RAM_BASE_HEX" bash "$COMMON/hash_binary.sh" "$ELF" "$OUT/elf_sha256.txt" > /dev/null
  TOHOST="$(perl "$COMMON/elf_tool.pl" symbol "$ELF" tohost)" || fail "no tohost symbol"
  TOHOST_ALIGNED=1; [ $(( 0x$TOHOST % 8 )) -eq 0 ] || { TOHOST_ALIGNED=0; echo "WARNING: tohost 0x$TOHOST is not 8-byte aligned (verdict at best RAN)"; }
  # ---- 2. image ----
  perl "$COMMON/elf_tool.pl" image "$ELF" "$OUT/image.bin" --ram-base "$RAM_BASE_HEX" > /dev/null
  perl "$CFG/make_image.pl" "$OUT/image.bin" "$OUT/mem.image" --base "$RAM_BASE_HEX" --pad "$IMAGE_PAD_BYTES" > "$OUT/image_info.txt" \
    || fail "make_image.pl (image_info.txt)"
  rm -f "$OUT/image.bin"
  EXPECTED_CHECKSUM="$(grep -m1 '^load_checksum=' "$OUT/image_info.txt" | cut -d= -f2)"
  PADDED_BYTES="$(grep -m1 '^padded_bytes=' "$OUT/image_info.txt" | cut -d= -f2)"
else
  echo "== $WAY_ID: build only (shape $SHAPE) -> $OUT"
fi

# ---- 3. sources ----
if [ -z "$TREE" ]; then
  TREE="$WORK/openpiton_src"
  if [ ! -d "$TREE/piton" ]; then
    command -v git > /dev/null || fail "no --piton-dir and no git to clone $PITON_REPO"
    echo "cloning OpenPiton $PITON_COMMIT and its ariane submodule into $TREE (network)"
    rm -rf "$TREE"; git clone -q "$PITON_REPO" "$TREE"; git -C "$TREE" checkout -q "$PITON_COMMIT"
    git -C "$TREE" submodule update --init --recursive "$ARIANE_PATH"    # NOT the aws / u-boot submodules
  fi
fi
TREE="$(cd "$TREE" && pwd)"
[ -f "$TREE/piton/verif/env/manycore/manycore_top.v.pyv" ] || fail "$TREE has no piton/verif/env/manycore (src/ of this folder leaves piton/verif out: give a full checkout)"
[ -f "$TREE/$ARIANE_PATH/Flist.ariane" ] || fail "$TREE/$ARIANE_PATH is empty: git -C $TREE submodule update --init --recursive $ARIANE_PATH"
if command -v git > /dev/null && git -C "$TREE" rev-parse HEAD > /dev/null 2>&1; then
  HEAD="$(git -C "$TREE" rev-parse HEAD)"; [ "$HEAD" = "$PITON_COMMIT" ] || fail "OpenPiton tree at $HEAD, expected $PITON_COMMIT"
  LINK="$(git -C "$TREE" rev-parse "HEAD:$ARIANE_PATH")"; [ "$LINK" = "$ARIANE_COMMIT" ] || fail "ariane gitlink $LINK, expected $ARIANE_COMMIT"
  AHEAD="$(git -C "$TREE/$ARIANE_PATH" rev-parse HEAD)"; [ "$AHEAD" = "$ARIANE_COMMIT" ] || fail "ariane checked out at $AHEAD, expected $ARIANE_COMMIT"
fi
perl "$CFG/check_hier_paths.pl" "$CFG/sb_monitor.v" "$TREE/piton/design" "$TREE/piton/verif/env" "$TREE/$ARIANE_PATH" > "$OUT/hier_check.txt" \
  || { grep MISSING "$OUT/hier_check.txt"; fail "monitor hierarchical paths missing in the sources (hier_check.txt)"; }

# ---- 4. build ----
command -v verilator > /dev/null || fail "verilator not found (apt install verilator)"
VV="$(verilator --version)"
VMAJOR="$(echo "$VV" | sed -n 's/^Verilator \([0-9]*\)\..*/\1/p')"
VLT_EXTRA=()
[ "${VMAJOR:-0}" -ge 5 ] && VLT_EXTRA+=("-vlt_build_args=--no-timing")   # cmp_top / pc_cmp use # delays; upstream ran 4.014
STAMP="$( { echo "$VV $SHAPE $JOBS $PITON_COMMIT $ARIANE_COMMIT"; cat "$CFG/sb_monitor.v" "$CFG/overlay.pl" "$CFG/tool_wrappers.sh" "$CFG/openpiton.conf"; } | sha256sum | cut -c1-16)"
BUILD="$WORK/build_$SHAPE"
if [ "$REBUILD" = 1 ] || [ "$(cat "$BUILD/bin/.stamp" 2>/dev/null)" != "$STAMP" ] || [ ! -x "$BUILD/bin/Vcmp_top" ]; then
  for t in python3 dtc tar g++ csh; do command -v "$t" > /dev/null || fail "$t not found (sims needs it; csh because piton/tools/bin/bw_cpp is a #!/bin/csh script)"; done
  rm -rf "$BUILD"; mkdir -p "$BUILD/tree" "$BUILD/model" "$BUILD/sims_dir" "$BUILD/bin"
  echo "copying the tree (without .git and piton/verif/diag) to $BUILD/tree"
  tar -C "$TREE" --exclude=.git --exclude=./piton/verif/diag -cf - . | tar -C "$BUILD/tree" -xf -
  perl "$CFG/overlay.pl" "$BUILD/tree" "$CFG/sb_monitor.v" | tee "$BUILD/overlay.txt"
  bash "$CFG/tool_wrappers.sh" "$BUILD/wrappers" "$JOBS" | tee -a "$BUILD/overlay.txt"
  SIMS_ARGS=(-sys=manycore "-x_tiles=$X_TILES" "-y_tiles=$Y_TILES" -vlt_build -ariane "-build_id=$BUILD_ID"
             "-config_l1i_size=$L1I_SIZE" "-config_l1i_associativity=$L1I_ASSOC"
             "-config_l1d_size=$L1D_SIZE" "-config_l1d_associativity=$L1D_ASSOC"
             "-config_l15_size=$L15_SIZE" "-config_l15_associativity=$L15_ASSOC"
             "-config_l2_size=$L2_SIZE" "-config_l2_associativity=$L2_ASSOC" "${VLT_EXTRA[@]}")
  echo "building with $VV: sims ${SIMS_ARGS[*]} (log build.log; expect a long C++ compile)"
  (
    set +u                                                  # piton_settings.bash tests unset variables
    export PITON_ROOT="$BUILD/tree"
    export ARIANE_ROOT="$PITON_ROOT/$ARIANE_PATH/"
    cd "$PITON_ROOT"
    # shellcheck disable=SC1091
    . piton/piton_settings.bash
    export MODEL_DIR="$BUILD/model"                         # after the settings (they set $PITON_ROOT/build)
    export PATH="$BUILD/wrappers:$PATH"
    cd "$BUILD/sims_dir"
    sims "${SIMS_ARGS[@]}"
  ) > "$OUT/build.log" 2>&1 || { tail -40 "$OUT/build.log"; fail "sims Verilator build (build.log)"; }
  MODEL_BIN="$BUILD/model/manycore/$BUILD_ID/obj_dir/Vcmp_top"
  [ -x "$MODEL_BIN" ] || { tail -40 "$OUT/build.log"; fail "no $MODEL_BIN after the build"; }
  cp "$MODEL_BIN" "$BUILD/bin/Vcmp_top"
  { echo "$VV"; echo "sims ${SIMS_ARGS[*]}"; cat "$BUILD/overlay.txt"; } > "$BUILD/bin/build_info.txt"
  echo "$STAMP" > "$BUILD/bin/.stamp"
else
  echo "build reused: $BUILD/bin/Vcmp_top (stamp $STAMP)"
fi
{ echo "openpiton $PITON_COMMIT ariane $ARIANE_COMMIT tree $TREE"; echo "shape $SHAPE: $CACHE_SHAPE; L2 $L2_SHAPE";
  echo "build $BUILD stamp $STAMP"; cat "$BUILD/bin/build_info.txt"; } > "$OUT/build_info.txt"
VV="$(head -1 "$BUILD/bin/build_info.txt")"
[ "$BUILD_ONLY" = 1 ] && { echo "build only: done"; exit 0; }

# ---- 5. run ----
RUN="$OUT/sim"; rm -rf "$RUN"; mkdir -p "$RUN"
cp "$OUT/mem.image" "$RUN/mem.image"; : > "$RUN/diag.ev"           # my_top.cpp / iob manual_init read both
ARGS=("+sb_tohost=$TOHOST" "+sb_program_base=$RAM_BASE_HEX" "+sb_program_bytes=$(printf '%x' $((PROGRAM_LIMIT_BYTES)))"
      "+sb_image_bytes=$(printf '%x' "$PADDED_BYTES")" "+sb_max_cycles=$MAX_CYCLES" "+sb_stall_cycles=$STALL_CYCLES"
      "+sb_never_started=$NEVER_STARTED_CYCLES" "+sb_progress=$PROGRESS_EVERY"
      "+max_cycle=$(( MAX_CYCLES * UPSTREAM_MAX_CYCLE_FACTOR + 100000 ))" "+TIMEOUT=$(( MAX_CYCLES * UPSTREAM_MAX_CYCLE_FACTOR + 100000 ))")   # upstream +TIMEOUT is an ABSOLUTE cycle limit (run 50729301576: FAIL(TIMEOUT) at 600 000 cycles with the program still running), not a stall limit; hangs are caught by +sb_stall_cycles
set +e
( cd "$RUN" && timeout "$SIM_TIMEOUT" "$BUILD/bin/Vcmp_top" "${ARGS[@]}" ) > "$OUT/log.txt" 2>&1
RC=$?
set -e
echo "simulator exit code $RC" >> "$OUT/log.txt"
rm -rf "$RUN"
grep -E '^SB ' "$OUT/log.txt" | sed 's/^SB //' > "$OUT/counts_raw.txt" || true
val() { grep -m1 "^$1=" "$OUT/counts_raw.txt" | cut -d= -f2- || true; }

VERDICT=FAIL; WHY=""
END_REASON="$(val end_reason)"; GOT_CHECKSUM="$(val load_checksum_at_start)"
if [ "$RC" -eq 124 ]; then WHY="timeout (wall clock)"
elif [ -z "$GOT_CHECKSUM" ]; then WHY="no load checksum: the monitor did not start (exit code $RC; upstream monitor end? see log.txt)"
elif [ "$GOT_CHECKSUM" != "$EXPECTED_CHECKSUM" ]; then WHY="load check: memory checksum $GOT_CHECKSUM, expected $EXPECTED_CHECKSUM"
elif [ -z "$END_REASON" ]; then WHY="no end line (exit code $RC; ended by an upstream monitor? see log.txt)"
elif [ "$END_REASON" != tohost ]; then WHY="ended by $END_REASON at cycle $(val end_cycle), no tohost store"
else
  LOW=$(( $(val tohost_value) & 0xffffffff ))
  if [ "$LOW" -eq 1 ]; then
    if [ "$TOHOST_ALIGNED" = 1 ]; then VERDICT=PASS; else VERDICT=RAN; fi
    WHY="tohost = 1 (exit code 0) after $(val end_cycle) cycles"
  elif [ $(( LOW & 1 )) -eq 1 ]; then WHY="tohost exit code $(( LOW >> 1 ))"
  else WHY="tohost value $(val tohost_value) is even: an HTIF syscall (printf / fromhost), not supported here"; fi
fi

# ---- 6. counts.txt (same keys as the other ways where the meaning matches) ----
{
  echo "way=$WAY_ID"; echo "label=OpenPiton L1.5 (CVA6)"
  echo "design=OpenPiton ${PITON_COMMIT:0:7} + CVA6 ${ARIANE_COMMIT:0:7} (1 x 1 tile, sims manycore, shape $SHAPE)"
  echo "cache_shape=$CACHE_SHAPE"; echo "line_bytes=$LINE_BYTES"; echo "l2_shape=$L2_SHAPE"
  echo "prefetch=none (CVA6 wt_dcache and the L1.5 issue no prefetches here)"
  echo "driver=full CVA6 core (in-order, 2 commit ports) in an OpenPiton tile"; echo "simulator=$VV"; echo "verdict=$VERDICT"
  grep -E '^(elf_sha256|image_sha256)=' "$OUT/elf_sha256.txt"
  perl -e '
    my %v; while (<STDIN>) { chomp; $v{$1} = $2 if /^(\w+)=(.*)$/; }
    my $n = sub { my $k = shift; defined $v{$k} && $v{$k} =~ /^\d+$/ ? $v{$k} : undef };
    my $g = sub { my $x = $n->($_[0]); defined $x ? $x : "n/c" };
    my $all = sub { for (@_) { return 0 unless defined $n->($_); } 1 };
    my $avg = sub { my ($s, $c) = @_; $all->($s, $c) && $v{$c} > 0 ? sprintf("%.3f", $v{$s} / $v{$c}) : "n/c" };
    print "committed_instr=", $g->("committed_instr"), "\ncommitted_loads=", $g->("committed_loads"), "\ncommitted_stores=", $g->("committed_stores"), "\n";
    print "committed_basis=CVA6 commit port (commit_ack & !ex.valid, PC in the program window), snapshot at the last committed store (= tohost); committed_instr is therefore the count up to the tohost store (golden 723 819), retired_instr_total runs to the end\n";
    print "loads_seen=", $g->("l1d_load_grants"), "\nloads_seen_basis=CVA6 L1D (wt_dcache) load-port grants (data_req & data_gnt, port 1), incl. killed / wrong path\n";
    print "wrongpath_loads=", ($all->("l1d_load_grants", "committed_loads") ? $v{l1d_load_grants} - $v{committed_loads} : "n/c"), "\n";
    print "uncached_loads=", $g->("l1d_load_nc"), "\nread_req=-\n";
    print "stores_seen=", $g->("l1d_store_grants"), "\nstores_seen_basis=CVA6 L1D store-port grants (port 2, into the write buffer)\n";
    my $lf = $all->("noc1_load_lines", "noc1_store_fills", "noc1_prefetch_loads") ? $v{noc1_load_lines} + $v{noc1_store_fills} + $v{noc1_prefetch_loads} : "n/c";
    print "lines_fetched=$lf\nlines_fetched_basis=16-byte data-line requests of the L1.5 to the L2 (NoC1 LD_REQUEST cacheable + ST_FILL; I-fills excluded)\n";
    print "load_misses=", $g->("noc1_load_lines"), "\nstore_misses=", $g->("noc1_store_fills"), "\nprefetch_fills=", $g->("noc1_prefetch_loads"), "\n";
    print "merged=-\nmerged_loads=-\nmerged_stores=-\nmerged_note=no merge counter: CVA6 port 1 is blocking and the L1.5 holds a second request to a line in flight\n";
    print "vc_hits=-\nloadpipe_hits=-\nloadpipe_misses=-\n";
    my $lreq = $all->("l1d_load_grants", "l1d_load_nc") ? $v{l1d_load_grants} - $v{l1d_load_nc} : "n/c";
    my $sreq = $all->("l1d_store_grants", "l15_nc_store_req") ? $v{l1d_store_grants} - $v{l15_nc_store_req} : "n/c";
    print "load_requests=$lreq\nload_hits=", ($lreq ne "n/c" && defined $n->("noc1_load_lines") ? $lreq - $v{noc1_load_lines} : "n/c"), "\n";
    print "store_requests=$sreq\nstore_hits=", ($sreq ne "n/c" && defined $n->("noc1_store_fills") ? $sreq - $v{noc1_store_fills} : "n/c"), "\n";
    print "exact_basis=private D-side (CVA6 L1D + L1.5 as one cache): requests at the L1D ports (cacheable, incl. wrong path), misses = L1.5 line requests to the L2; store upgrades (", $g->("noc1_store_upgrades"), ") counted as hits\n";
    if ($lreq ne "n/c" && $sreq ne "n/c" && defined $n->("noc1_load_lines") && defined $n->("noc1_store_fills") && $lreq + $sreq > 0) {
        printf "hit_pct_own=%.3f\n", 100 * ($lreq + $sreq - $v{noc1_load_lines} - $v{noc1_store_fills}) / ($lreq + $sreq);
    } else { print "hit_pct_own=n/c\n"; }
    print "hit_pct_basis=(L1D load + store requests - L1.5 line requests) / requests (private D-side; L1D alone: l1d_load_hit_pct)\n";
    print "l1d_load_hit_pct=", ($lreq ne "n/c" && defined $n->("l1d_load_misses") && $lreq > 0 ? sprintf("%.3f", 100 * ($lreq - $v{l1d_load_misses}) / $lreq) : "n/c"), "\n";
    print "l15_load_hit_pct=", ($all->("l15_load_req", "noc1_load_lines") && $v{l15_load_req} > 0 ? sprintf("%.3f", 100 * ($v{l15_load_req} - $v{noc1_load_lines}) / $v{l15_load_req}) : "n/c"), "\n";
    for my $k (qw(l1d_load_misses l1d_load_kills l1d_load_rvalids l1d_ptw_misses l1d_writes_out l15_load_req l15_nc_load_req l15_ifill_req
                  l15_store_req l15_nc_store_req l15_amo_req l15_other_req noc1_ifills noc1_nc_loads noc1_writethroughs noc1_store_upgrades
                  noc1_wb_guards noc1_other noc3_writebacks noc3_other)) { print "$k=", $g->($k), "\n"; }
    print "writebacks=", $g->("noc3_writebacks"), "\n";
    if ($all->("l1d_load_misses", "l15_load_req")) {
        print "fill_check=", ($v{l1d_load_misses} == $v{l15_load_req} ? "equal" : "differs"), " (L1D load misses $v{l1d_load_misses}, L1.5 cacheable load requests $v{l15_load_req})\n";
    } else { print "fill_check=n/c\n"; }
    print "load_latency_avg=", $avg->("lat_sum_all", "lat_n_all"), "\nload_latency_hit_avg=", $avg->("lat_sum_hit", "lat_n_hit"), "\n";
    print "load_latency_miss_avg=", $avg->("lat_sum_miss", "lat_n_miss"), "\nload_latency_l15_miss_avg=", $avg->("lat_sum_l15_miss", "lat_n_l15_miss"), "\n";
    print "load_latency_samples=", $g->("lat_n_all"), "\n";
    print "load_latency_basis=core cycles from the CVA6 L1D load-port grant to data_rvalid, every answered load (killed ones dropped); hit = no L1D miss; miss = L1D miss (line from the L1.5 or L2); l15_miss = also an L1.5 line request to the L2 (OpenPiton L2 + fake DRAM model latency)\n";
    print "cycles=", $g->("end_cycle"), "\ncycles_note=core cycles from the release of the CVA6 reset (after the 32 768-cycle wake-up wait) to the tohost store accepted by the L1.5 (incl. boot ROM)\n";
    print "program_cycles=", ($all->("end_cycle", "program_start_cycle") ? $v{end_cycle} - $v{program_start_cycle} : "n/c"), "\n";
    print "retired_instr_total=", $g->("retired_instr_total"), "\n";
  ' < "$OUT/counts_raw.txt"
} > "$OUT/counts.txt"
echo "$VERDICT $WAY_ID ($CACHE_SHAPE): $WHY" | tee "$OUT/verdict.txt"
cat "$OUT/counts_raw.txt"
[ "$VERDICT" = PASS ]
