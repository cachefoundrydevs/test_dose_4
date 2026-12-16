#!/usr/bin/env bash
# ======================================================================================================================
# run.sh - way 3: the ELF on the CVA6 core (Verilator TestHarness), HPDcache event counts
# ======================================================================================================================
# PURPOSE  CVA6 2b5dbdf, target profile_perf64_axi, HPDcache in OUR shape (64 KB, 4-way, 64 B; --shape published for the
#          target as published: 32 KB, 8-way, 16 B). Same setup as test_dose_4 cva6_coremark.yml, but the program is the
#          GIVEN ELF, not CVA6's own CoreMark build:
#            1. ELF check + hash (common/), tohost address from the ELF's symbol table
#            2. CVA6 tree (see SOURCE below), its git dependencies, tools (Verilator 5.050 and CVA6's Spike libraries)
#            3. config/: copy the target to <target>_ours and set the shape (dcache_shape.pl); apply
#               config/measurement.patch (HPDcache event counters, load-port split, committed instr/loads/stores,
#               top->final() in the harness; measurement only, behaviour unchanged)
#            4. cook.py verilator-testharness-comp (skipped if the harness of this shape + patch is already built)
#            5. runs Variane_testharness DIRECTLY with the ELF, the same arguments cook.py's
#               verilator-testharness-run uses for a non-pk test (flows/recipes/verilator_testharness_run.py at 2b5dbdf):
#                 --seed 1 +debug_disable=1 <elf> +tb_performance_mode +UVM_VERBOSITY=UVM_NONE +elf_file=<elf>
#                 +core_name=cv64a6 +signature=signature_output +UVM_TESTNAME=uvmt_cva6_firmware_test_c
#                 +report_file=testharness.log.yaml +tohost_addr=<tohost, hex>
#               (cook's run recipe only accepts programs compiled by cook's sw-compile; the harness itself loads any ELF
#               and ends on tohost). PASS = "*** SUCCESS *** (tohost = 0)" AND exit code 0 AND no timeout (exit 124)
#               AND no "*** FAILED ***" (cook notes that a SIGTERM still prints SUCCESS, hence the exit-code check).
# SOURCE   --cva6-dir DIR   a ready CVA6 git checkout at CVA6_COMMIT with tools set up (CI: checkout + CVA6's own
#                           .github/cook/setup action); nothing is cloned.
#          --source clone   (default) clone CVA6_COMMIT with submodules into <work>/cva6 (git needed by cook.py's
#                           git-dependencies and by the vendored Spike in verif/core-v-verif). If src/ exists, its
#                           core/ config/ corev_apu/ are compared with the clone (src_compare.txt): same sources.
#          --source src     copy src/ (the reviewed copy of CVA6 2b5dbdf) to <work>/cva6 and build from it, WITHOUT
#                           git-dependencies (no .git in src/). Needs verif/tb and the Spike libraries in
#                           <work>/cva6/tools/spike (SPIKE_LIB_DIR=... to copy them in). Not tested yet: use clone if it fails.
#          src/ itself is never changed (all edits happen in the work copy).
# INPUTS   run.sh <elf> [--out DIR] [--shape ours|published] [--cva6-dir DIR] [--source clone|src] [--work DIR]
#                 [--install-tools] [--rebuild]
#            --install-tools  build Verilator 5.050 into <tree>/tools/verilator-5.050 and CVA6's Spike into
#                             <tree>/tools/spike (as CVA6's setup action; needs the apt packages listed in README)
# OUTPUTS  <out>/verdict.txt, counts.txt, elf_sha256.txt, log.txt (harness output), counts_raw.txt (the three
#          *-COUNTS / *-LOADS final lines), dcache_config.txt, build_info.txt, [src_compare.txt]
# NETWORK  git clone github.com/openhwgroup/cva6 (+ submodules), cook.py git-dependencies (core-v-verif etc.), pip
#          (flows/requirements.txt), with --install-tools: github.com/verilator/verilator v5.050
# EXAMPLE  bash 3_cva6/run.sh coremark.elf --out /tmp/r/3_cva6 --install-tools
# ======================================================================================================================
set -euo pipefail
WAY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMMON="$(cd "$WAY_DIR/../common" && pwd)"
usage() { sed -n '/^# SOURCE/,/^# OUTPUTS/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
[ $# -ge 1 ] || usage
ELF="$1"; shift
# shellcheck disable=SC1091
. "$WAY_DIR/config/cva6.conf"
OUT="$WAY_DIR/results/$(date +%Y%m%d_%H%M%S)"; TREE=""; SOURCE=clone; WORK="$WAY_DIR/work"; INSTALL_TOOLS=0; REBUILD=0
while [ $# -gt 0 ]; do
  case "$1" in
    --out) OUT="$2"; shift 2 ;;
    --shape) SHAPE="$2"; shift 2 ;;
    --cva6-dir) TREE="$2"; shift 2 ;;
    --source) SOURCE="$2"; shift 2 ;;
    --work) WORK="$2"; shift 2 ;;
    --install-tools) INSTALL_TOOLS=1; shift ;;
    --rebuild) REBUILD=1; shift ;;
    *) echo "ERROR: unknown option $1" >&2; usage ;;
  esac
done
case "$SHAPE" in ours|published) ;; *) echo "ERROR: --shape must be ours or published" >&2; exit 2 ;; esac
[ -f "$ELF" ] || { echo "ERROR: ELF not found: $ELF" >&2; exit 1; }
ELF="$(cd "$(dirname "$ELF")" && pwd)/$(basename "$ELF")"
mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"
WAY_ID=3_cva6; [ "$SHAPE" = published ] && WAY_ID=3_cva6_published
echo "== $WAY_ID: ELF $ELF -> $OUT"
fail() { echo "FAIL $WAY_ID: $*" | tee "$OUT/verdict.txt"; exit 1; }

# ---- 1. ELF ----
perl "$COMMON/elf_tool.pl" check "$ELF" --allow-rvc > "$OUT/elf_check.txt" || fail "ELF check: $(grep reason= "$OUT/elf_check.txt" | cut -d= -f2-)"
bash "$COMMON/hash_binary.sh" "$ELF" "$OUT/elf_sha256.txt" > /dev/null
TOHOST="$(perl "$COMMON/elf_tool.pl" symbol "$ELF" tohost)" || fail "no tohost symbol"

# ---- 2. CVA6 tree ----
if [ -n "$TREE" ]; then
  TREE="$(cd "$TREE" && pwd)"; HAS_GIT=1
else
  mkdir -p "$WORK"; WORK="$(cd "$WORK" && pwd)"; TREE="$WORK/cva6"
  if [ "$SOURCE" = clone ]; then
    HAS_GIT=1
    if [ ! -d "$TREE/.git" ]; then
      echo "cloning CVA6 $CVA6_COMMIT (with submodules) into $TREE"
      git clone -q "$CVA6_REPO" "$TREE"
      git -C "$TREE" checkout -q "$CVA6_COMMIT"
      git -C "$TREE" submodule update -q --init --recursive
    fi
    if [ -f "$WAY_DIR/src/cook.py" ]; then
      for D in core config corev_apu flows; do diff -rq "$WAY_DIR/src/$D" "$TREE/$D" 2>&1 | grep -v "Only in $TREE" || true; done \
        > "$OUT/src_compare.txt"
      echo "src/ vs clone: $(wc -l < "$OUT/src_compare.txt") differing entries (0 = same sources; line endings count)" | tee -a "$OUT/src_compare.txt"
    fi
  elif [ "$SOURCE" = src ]; then
    HAS_GIT=0
    [ -f "$WAY_DIR/src/cook.py" ] || fail "--source src: $WAY_DIR/src has no CVA6 tree"
    [ -d "$TREE" ] || cp -a "$WAY_DIR/src" "$TREE"
    if [ -n "${SPIKE_LIB_DIR:-}" ] && [ ! -d "$TREE/tools/spike/lib" ]; then mkdir -p "$TREE/tools"; cp -a "$SPIKE_LIB_DIR" "$TREE/tools/spike"; fi
  else
    fail "--source must be clone or src"
  fi
fi
[ -f "$TREE/cook.py" ] || fail "$TREE is not a CVA6 tree (no cook.py)"
if [ "$HAS_GIT" = 1 ]; then
  HEAD="$(git -C "$TREE" rev-parse HEAD)"
  [ "$HEAD" = "$CVA6_COMMIT" ] || fail "CVA6 tree at $HEAD, expected $CVA6_COMMIT"
fi
cd "$TREE"
mkdir -p out
# python for cook.py (CVA6's own flow needs it)
command -v python3 >/dev/null || fail "python3 not found (CVA6's cook.py needs it)"
if ! python3 -c 'import typer, yaml' 2>/dev/null; then
  [ -d "$TREE/.venv" ] || python3 -m venv "$TREE/.venv"
  # shellcheck disable=SC1091
  . "$TREE/.venv/bin/activate"
  python3 -m pip install -q -c .github/cook/constraints.txt -r flows/requirements.txt > out/pip.log 2>&1 || { tail -20 out/pip.log; fail "pip install of flows/requirements.txt"; }
fi
if [ "$HAS_GIT" = 1 ] && [ ! -f out/.git_dependencies_done ]; then
  python3 cook.py git-dependencies > out/git-dependencies.log 2>&1 || { tail -30 out/git-dependencies.log; fail "cook.py git-dependencies"; }
  touch out/.git_dependencies_done
fi
# tools: Verilator 5.050 and CVA6's Spike (libraries linked into the harness), as CVA6's .github/cook/setup action
export VERILATOR_INSTALL_DIR="${VERILATOR_INSTALL_DIR:-$TREE/tools/verilator-$VERILATOR_VERSION}"
export SPIKE_INSTALL_DIR="$TREE/tools/spike"
export NUM_JOBS="$JOBS"
if [ "$INSTALL_TOOLS" = 1 ]; then
  if [ ! -x "$VERILATOR_INSTALL_DIR/bin/verilator" ]; then
    rm -rf "$WORK/verilator-src"; git clone -q --depth 1 --branch "v$VERILATOR_VERSION" https://github.com/verilator/verilator.git "$WORK/verilator-src"
    ( cd "$WORK/verilator-src" && unset VERILATOR_ROOT && autoconf && ./configure --prefix="$VERILATOR_INSTALL_DIR" && make -j"$JOBS" && make install ) \
      > "$OUT/verilator_build.log" 2>&1 || { tail -30 "$OUT/verilator_build.log"; fail "Verilator build"; }
  fi
  if [ ! -x "$SPIKE_INSTALL_DIR/bin/spike-dasm" ]; then
    # shellcheck disable=SC1091
    ( source verif/regress/install-spike.sh ) > "$OUT/spike_build.log" 2>&1 || { tail -30 "$OUT/spike_build.log"; fail "CVA6 Spike build"; }
  fi
fi
[ -x "$VERILATOR_INSTALL_DIR/bin/verilator" ] && export PATH="$VERILATOR_INSTALL_DIR/bin:$PATH"
export PATH="$SPIKE_INSTALL_DIR/bin:$PATH"
export LD_LIBRARY_PATH="$SPIKE_INSTALL_DIR/lib:${LD_LIBRARY_PATH:-}"
command -v verilator >/dev/null || fail "verilator not found (use --install-tools or set VERILATOR_INSTALL_DIR)"
VV="$(verilator --version)"
case "$VV" in *"$VERILATOR_VERSION"*) ;; *) echo "WARNING: $VV, the earlier runs used Verilator $VERILATOR_VERSION" ;; esac
[ -d "$SPIKE_INSTALL_DIR/lib" ] || fail "CVA6 Spike libraries missing in $SPIKE_INSTALL_DIR (use --install-tools)"
{ echo "cva6 $CVA6_COMMIT tree $TREE (source: $([ "$HAS_GIT" = 1 ] && echo git || echo src-copy))"; echo "$VV"; python3 --version; } | tee "$OUT/build_info.txt"

# ---- 3. config: shape + measurement patch ----
if [ "$SHAPE" = ours ]; then
  TARGET="${BASE_TARGET}_ours"
  if [ ! -d "config/target/$TARGET" ]; then
    cp -r "config/target/$BASE_TARGET" "config/target/$TARGET"
    perl "$WAY_DIR/config/dcache_shape.pl" "config/target/$TARGET/rtl_cfg_pkg.sv" "$OURS_DCACHE_BYTES" "$OURS_DCACHE_WAYS" "$OURS_DCACHE_LINE_BITS" > /dev/null
  fi
  SHAPE_LABEL="$((OURS_DCACHE_BYTES / 1024)) KB / $OURS_DCACHE_WAYS / $((OURS_DCACHE_LINE_BITS / 8)) B"; LINE_BYTES=$((OURS_DCACHE_LINE_BITS / 8))
else
  TARGET="$BASE_TARGET"; SHAPE_LABEL="$PUBLISHED_LABEL"; LINE_BYTES=16
fi
grep -n "DcacheByteSize\|DcacheSetAssoc\|DcacheLineWidth" "config/target/$TARGET/rtl_cfg_pkg.sv" | tee "$OUT/dcache_config.txt"
PATCH="$WAY_DIR/config/measurement.patch"
if git apply --reverse --check "$PATCH" 2>/dev/null; then echo "measurement patch: already applied"
else git apply "$PATCH" || patch -p1 --forward < "$PATCH" || fail "measurement patch does not apply"; echo "measurement patch: applied"; fi
grep -q "COMMIT-COUNTS final" core/commit_stage.sv || fail "measurement patch not in core/commit_stage.sv"

# ---- 4. harness build ----
ELAB="build/$TARGET/elab/sim_rtl_verilator_testharness"
STAMP="$(sha256sum "$PATCH" "config/target/$TARGET/rtl_cfg_pkg.sv" | sha256sum | cut -c1-16)"
if [ "$REBUILD" = 1 ] || [ ! -x "$ELAB/Variane_testharness" ] || [ "$(cat "$ELAB/.same_binary_stamp" 2>/dev/null)" != "$STAMP" ]; then
  python3 cook.py verilator-testharness-comp -t "$TARGET" --trace-mode notrace -j "$JOBS" > "$OUT/testharness_comp.log" 2>&1 \
    || { tail -40 "$OUT/testharness_comp.log"; fail "harness build (testharness_comp.log)"; }
  echo "$STAMP" > "$ELAB/.same_binary_stamp"
fi
HARNESS="$TREE/$ELAB/Variane_testharness"
[ -x "$HARNESS" ] || fail "no harness binary $HARNESS"

# ---- 5. run the given ELF ----
RUN="$OUT/sim"; rm -rf "$RUN"; mkdir -p "$RUN"
set +e
( cd "$RUN" && timeout "$SIM_TIMEOUT" "$HARNESS" --seed 1 +debug_disable=1 "$ELF" +tb_performance_mode +UVM_VERBOSITY=UVM_NONE \
    "+elf_file=$ELF" +core_name=cv64a6 +signature=signature_output +UVM_TESTNAME=uvmt_cva6_firmware_test_c \
    +report_file=testharness.log.yaml "+tohost_addr=$TOHOST" ) > "$OUT/log.txt" 2>&1
RC=$?
set -e
echo "harness exit code $RC" >> "$OUT/log.txt"
find "$RUN" -size +20M -delete 2>/dev/null || true
grep -h -E "^(HPDCACHE-COUNTS|HPDCACHE-LOADS|COMMIT-COUNTS) final" "$OUT/log.txt" | sort -u > "$OUT/counts_raw.txt" || true
VERDICT=FAIL; WHY=""
if [ "$RC" -eq 124 ]; then WHY="timeout after $SIM_TIMEOUT s"
elif grep -q '\*\*\* FAILED \*\*\*' "$OUT/log.txt"; then WHY="$(grep -m1 'FAILED' "$OUT/log.txt" | sed 's|.*\*\*\* FAILED|*** FAILED|')"
elif [ "$RC" -ne 0 ]; then WHY="harness exit code $RC"
elif grep -q '\*\*\* SUCCESS \*\*\* (tohost = 0)' "$OUT/log.txt"; then VERDICT=PASS; WHY="$(grep -m1 'SUCCESS' "$OUT/log.txt" | sed 's|.*\*\*\* SUCCESS|*** SUCCESS|')"
else WHY="no SUCCESS line"; fi
[ "$(wc -l < "$OUT/counts_raw.txt")" -eq 3 ] || { [ "$VERDICT" = PASS ] && WHY="$WHY; counter lines missing"; VERDICT=FAIL; }

# ---- 6. counts.txt ----
{
  echo "way=$WAY_ID"; echo "label=CVA6 HPDcache, $([ "$SHAPE" = ours ] && echo 'our shape' || echo 'as published')"
  echo "design=CVA6 $CVA6_COMMIT ($TARGET)"; echo "cache_shape=$SHAPE_LABEL"; echo "line_bytes=$LINE_BYTES"
  echo "prefetch=off (HPDcache prefetcher not used by CVA6)"; echo "driver=full CVA6 core"; echo "simulator=Verilator ($VV)"
  echo "verdict=$VERDICT"
  grep -E '^(elf_sha256|image_sha256)=' "$OUT/elf_sha256.txt"
  perl -e '
    my %v; while (<STDIN>) { $v{$1} = $2 while /(\w+)=(\d+)/g; }
    my $cyc = $ARGV[0];
    my $g = sub { defined $v{$_[0]} ? $v{$_[0]} : "n/c" };
    my $ok = defined $v{ld_cacheable} && defined $v{read_miss} && defined $v{instr};
    print "committed_instr=", $g->("instr"), "\ncommitted_loads=", $g->("loads"), "\ncommitted_stores=", $g->("stores"), "\n";
    print "committed_basis=commit_stage counter (acked, not dropped, no exception)\n";
    print "loads_seen=", $g->("ld_cacheable"), "\nloads_seen_basis=cacheable loads sent and not killed (ld_cacheable)\n";
    print "wrongpath_loads=", ($ok ? $v{ld_cacheable} - $v{loads} : "n/c"), "\nuncached_loads=", $g->("ld_uncached"), "\n";
    print "read_req=", $g->("read_req"), "\n";
    print "stores_seen=", $g->("write_req"), "\nstores_seen_basis=store requests (write_req)\n";
    print "lines_fetched=", ($ok ? $v{read_miss} + $v{write_miss} : "n/c"), "\n";
    print "load_misses=", $g->("read_miss"), "\nstore_misses=", $g->("write_miss"), "\nprefetch_fills=0\n";
    print "merged=", $g->("on_hold"), "\nmerged_loads=-\nmerged_stores=-\nmerged_note=requests on hold (replay table), not split\n";
    print "vc_hits=-\nloadpipe_hits=-\nloadpipe_misses=-\n";
    print "load_requests=", $g->("ld_cacheable"), "\nload_hits=", ($ok ? $v{ld_cacheable} - $v{read_miss} : "n/c"), "\n";
    print "store_requests=", $g->("write_req"), "\nstore_hits=", ($ok ? $v{write_req} - $v{write_miss} : "n/c"), "\n";
    print "exact_basis=cacheable requests the core sent (includes wrong-path loads)\n";
    if ($ok) { my $t = $v{ld_cacheable} + $v{write_req}; my $m = $v{read_miss} + $v{write_miss};
               printf "hit_pct_own=%.3f\n", 100 * ($t - $m - $v{on_hold}) / $t; } else { print "hit_pct_own=n/c\n"; }
    print "hit_pct_basis=(requests - primary misses - on hold) / requests\n";
    print "cycles=", ($cyc ne "" ? $cyc : $g->("cycles")), "\ncycles_note=whole program, reset to tohost (harness count)\n";
  ' "$(grep -m1 -oE 'SUCCESS \*\*\* \(tohost = 0\) after [0-9]+ cycles' "$OUT/log.txt" | grep -oE '[0-9]+ cycles' | cut -d' ' -f1 || true)" < "$OUT/counts_raw.txt"
} > "$OUT/counts.txt"
echo "$VERDICT $WAY_ID ($SHAPE_LABEL): $WHY" | tee "$OUT/verdict.txt"
cat "$OUT/counts_raw.txt"
[ "$VERDICT" = PASS ]
