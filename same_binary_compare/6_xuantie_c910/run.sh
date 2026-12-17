#!/usr/bin/env bash
# ======================================================================================================================
# run.sh - way 6: the ELF on the XuanTie C910 core (openc910 smart_run SoC), L1 D-cache counts from the core's wires
# ======================================================================================================================
# PURPOSE  openc910 b91c909, core 0 of the smart_run SoC (C910 + 1 MB L2 + AXI SRAM model), L1D 64 KB / 2-way / 64 B
#          (fixed by the generated RTL; 4-way is not available). The GIVEN ELF runs unchanged:
#            1. ELF check (entry 0x8000_0000, tohost, segments below RAM_BASE + PROGRAM_LIMIT_BYTES) + hash (common/)
#            2. image: common/elf_tool.pl image -> config/make_image.pl: one $readmemh file for the 32 MB SRAM
#               (program at SRAM offset 0, boot stub at 0xfff000) + the load checksum the testbench must reproduce
#            3. work copy of src/smart_run/logical, patched by config/overlay.pl (reset vector = stub, second SRAM
#               window 0x8000_0000 .. 0x81ff_ffff); file list = C910_asic_rtl.fl with sysmap.h replaced by
#               config/sysmap_same_binary.h (0x8000_0000 .. 0x81ff_ffff cacheable); config/check_hier_paths.pl
#               checks every hierarchical path of config/tb_same_binary.v first
#            4. build (skipped if the same inputs were built before): Verilator (smart_run's flags with -O3 -CFLAGS -O1 for Verilator 5: -Os was dropped there; -x-assign 0
#               -Wno-fatal --threads N -cc --exe --top-module top, plus --no-timing --build) or Icarus (smart_run's
#               -g2012 -Diverilog=1 -DIVERILOG_SIM)
#            5. run: +image +tohost +max_cycles +stall_cycles; the testbench ends when the committed store to tohost
#               leaves the store queue and prints "SB key=value" lines
#          PASS = load checksum equal AND end on tohost AND tohost value (low word) = 1 (HTIF exit code 0, as CVA6's
#          "*** SUCCESS *** (tohost = 0)"). An even value = an HTIF syscall (printf through fromhost): not supported,
#          FAIL. Value not captured, or tohost not 8-byte aligned = RAN (counts valid, pass not proven).
# SOURCE   --c910-dir DIR   an openc910 tree at C910_COMMIT (CI: actions/checkout of XUANTIE-RV/openc910)
#          default          src/ of this folder (the reviewed copy of the same commit). Nothing is ever changed there.
# INPUTS   run.sh <elf> [--out DIR] [--sim verilator|icarus] [--boot reset|crt0] [--c910-dir DIR] [--work DIR]
#                 [--max-cycles N] [--rebuild]
#            --boot crt0  also turns on the L1D / L2 prefetchers as smart_run's crt0.s does (default reset: off)
# OUTPUTS  <out>/verdict.txt, counts.txt, elf_sha256.txt, log.txt (simulator output), counts_raw.txt (the "SB" lines),
#          elf_check.txt, image_info.txt (make_image.pl output), hier_check.txt, build_info.txt, [build.log]
# TOOLS    bash, perl, sha256sum, timeout, make, g++ and Verilator >= 5.0 (Ubuntu 24.04: apt install verilator, 5.020)
#          or Icarus Verilog (apt install iverilog). No RISC-V tools, no Python.
# NETWORK  none (the C910 sources come from src/ or --c910-dir)
# EXAMPLE  bash 6_xuantie_c910/run.sh coremark.elf --out /tmp/r/6_xuantie_c910
# ======================================================================================================================
set -euo pipefail
WAY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMMON="$(cd "$WAY_DIR/../common" && pwd)"
CFG="$WAY_DIR/config"
usage() { sed -n '/^# SOURCE/,/^# OUTPUTS/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
[ $# -ge 1 ] || usage
ELF="$1"; shift
# shellcheck disable=SC1091
. "$CFG/c910.conf"
OUT="$WAY_DIR/results/$(date +%Y%m%d_%H%M%S)"; TREE="$WAY_DIR/src"; WORK="$WAY_DIR/work"; REBUILD=0
while [ $# -gt 0 ]; do
  case "$1" in
    --out) OUT="$2"; shift 2 ;;
    --sim) SIM="$2"; shift 2 ;;
    --boot) BOOT="$2"; shift 2 ;;
    --c910-dir) TREE="$2"; shift 2 ;;
    --work) WORK="$2"; shift 2 ;;
    --max-cycles) MAX_CYCLES="$2"; shift 2 ;;
    --rebuild) REBUILD=1; shift ;;
    *) echo "ERROR: unknown option $1" >&2; usage ;;
  esac
done
case "$SIM" in verilator|icarus) ;; *) echo "ERROR: --sim must be verilator or icarus" >&2; exit 2 ;; esac
case "$BOOT" in reset|crt0) ;; *) echo "ERROR: --boot must be reset or crt0" >&2; exit 2 ;; esac
[ -f "$ELF" ] || { echo "ERROR: ELF not found: $ELF" >&2; exit 1; }
ELF="$(cd "$(dirname "$ELF")" && pwd)/$(basename "$ELF")"
mkdir -p "$OUT" "$WORK"; OUT="$(cd "$OUT" && pwd)"; WORK="$(cd "$WORK" && pwd)"
WAY_ID=6_xuantie_c910
echo "== $WAY_ID: ELF $ELF -> $OUT (sim $SIM, boot $BOOT)"
fail() { echo "FAIL $WAY_ID: $*" | tee "$OUT/verdict.txt"; exit 1; }

# ---- 1. ELF ----
RAM_BASE_HEX="${RAM_BASE#0x}"
perl "$COMMON/elf_tool.pl" check "$ELF" --allow-rvc --ram-base "$RAM_BASE_HEX" --ram-bytes "$PROGRAM_LIMIT_BYTES" > "$OUT/elf_check.txt" \
  || fail "ELF check: $(grep reason= "$OUT/elf_check.txt" | cut -d= -f2-)"
RAM_BASE_HEX="$RAM_BASE_HEX" bash "$COMMON/hash_binary.sh" "$ELF" "$OUT/elf_sha256.txt" > /dev/null
TOHOST="$(perl "$COMMON/elf_tool.pl" symbol "$ELF" tohost)" || fail "no tohost symbol"
TOHOST_ALIGNED=1; [ $(( 0x$TOHOST % 8 )) -eq 0 ] || { TOHOST_ALIGNED=0; echo "WARNING: tohost 0x$TOHOST is not 8-byte aligned: its value cannot be read reliably (verdict at best RAN)"; }

# ---- 2. image ----
perl "$COMMON/elf_tool.pl" image "$ELF" "$OUT/image.bin" --ram-base "$RAM_BASE_HEX" > /dev/null
perl "$CFG/make_image.pl" "$OUT/image.bin" "$OUT/image.hex" --boot "$BOOT" --stub-offset "$STUB_RAM_OFFSET" \
     --program-limit-bytes "$PROGRAM_LIMIT_BYTES" > "$OUT/image_info.txt" || fail "make_image.pl"
EXPECTED_CHECKSUM="$(grep -m1 '^load_checksum=' "$OUT/image_info.txt" | cut -d= -f2)"
rm -f "$OUT/image.bin"

# ---- 3. sources, overlay, file list, path check ----
TREE="$(cd "$TREE" && pwd)"
CODE_BASE="$TREE/C910_RTL_FACTORY"
[ -f "$CODE_BASE/gen_rtl/filelists/C910_asic_rtl.fl" ] || fail "$TREE is not an openc910 tree (no C910_RTL_FACTORY/gen_rtl/filelists/C910_asic_rtl.fl)"
[ -d "$TREE/smart_run/logical" ] || fail "$TREE has no smart_run/logical"
if [ -d "$TREE/.git" ] && command -v git > /dev/null; then
  HEAD="$(git -C "$TREE" rev-parse HEAD)"; [ "$HEAD" = "$C910_COMMIT" ] || fail "openc910 tree at $HEAD, expected $C910_COMMIT"
fi
perl "$CFG/check_hier_paths.pl" "$CFG/tb_same_binary.v" "$TREE" > "$OUT/hier_check.txt" \
  || { grep MISSING "$OUT/hier_check.txt"; fail "testbench hierarchical paths missing in the sources (hier_check.txt)"; }
# build key: everything that changes the compiled model
STAMP="$( { echo "$SIM $THREADS $TREE"; cat "$CFG/tb_same_binary.v" "$CFG/sysmap_same_binary.h" "$CFG/overlay.pl" "$CFG/c910.conf"; } | sha256sum | cut -c1-16)"
BUILD="$WORK/build_$SIM"
if [ "$REBUILD" = 1 ] || [ "$(cat "$BUILD/.stamp" 2>/dev/null)" != "$STAMP" ]; then
  rm -rf "$BUILD"; mkdir -p "$BUILD"
  cp -r "$TREE/smart_run/logical" "$BUILD/logical"
  perl "$CFG/overlay.pl" patch "$BUILD/logical" "$BOOT_ADDR" "$RAM_BASE" "$RAM_WINDOW_END" | tee "$BUILD/overlay.txt"
  MAIN=-; [ "$SIM" = verilator ] && MAIN="$TREE/smart_run/logical/tb/sim_main1.cpp"
  perl "$CFG/overlay.pl" filelist "$CODE_BASE/gen_rtl/filelists/C910_asic_rtl.fl" "$CODE_BASE" "$CFG/sysmap_same_binary.h" \
       "$BUILD/logical" "$CFG/tb_same_binary.v" "$MAIN" "$BUILD/sim.f" | tee -a "$BUILD/overlay.txt"
  # ---- 4. build ----
  if [ "$SIM" = verilator ]; then
    command -v verilator > /dev/null || fail "verilator not found (apt install verilator, >= $VERILATOR_MIN)"
    VV="$(verilator --version)"
    VMAJOR="$(echo "$VV" | sed -n 's/^Verilator \([0-9]*\)\..*/\1/p')"
    [ "${VMAJOR:-0}" -ge 5 ] || fail "$VV: needs Verilator >= $VERILATOR_MIN (--no-timing, --build)"
    echo "building with $VV (log build.log; expect tens of minutes and several GB of memory)"
    ( cd "$BUILD" && verilator -O3 -CFLAGS -O1 -x-assign 0 -Wno-fatal --threads "$THREADS" -cc --exe --top-module top --no-timing \
        --build -j "$JOBS" -Mdir obj_dir -o Vtop -f sim.f ) > "$OUT/build.log" 2>&1 \
      || { tail -40 "$OUT/build.log"; fail "Verilator build (build.log)"; }
    [ -x "$BUILD/obj_dir/Vtop" ] || fail "no obj_dir/Vtop after the build"
  else
    command -v iverilog > /dev/null || fail "iverilog not found (apt install iverilog)"
    VV="$(iverilog -V 2>&1 | head -1)"
    echo "building with $VV (log build.log)"
    ( cd "$BUILD" && iverilog -g2012 -Diverilog=1 -DIVERILOG_SIM -DNO_DUMP -s top -o c910.vvp -c sim.f ) > "$OUT/build.log" 2>&1 \
      || { tail -40 "$OUT/build.log"; fail "Icarus build (build.log)"; }
  fi
  echo "$VV" > "$BUILD/.tool"; echo "$STAMP" > "$BUILD/.stamp"
else
  echo "build reused: $BUILD (stamp $STAMP)"
fi
VV="$(cat "$BUILD/.tool")"
{ echo "openc910 $C910_COMMIT tree $TREE"; echo "simulator $VV"; echo "build $BUILD stamp $STAMP"; echo "boot $BOOT"; cat "$BUILD/overlay.txt"; } > "$OUT/build_info.txt"

# ---- 5. run ----
RUN="$OUT/sim"; rm -rf "$RUN"; mkdir -p "$RUN"
ARGS=("+image=$OUT/image.hex" "+tohost=$TOHOST" "+max_cycles=$MAX_CYCLES" "+stall_cycles=$STALL_CYCLES"
      "+program_base=${RAM_BASE#0x}" "+program_bytes=$(printf '%x' $(( RAM_WINDOW_END - RAM_BASE + 1 )))")
set +e
if [ "$SIM" = verilator ]; then
  ( cd "$RUN" && timeout "$SIM_TIMEOUT" "$BUILD/obj_dir/Vtop" "+verilator+seed+$VERILATOR_SEED" "${ARGS[@]}" ) > "$OUT/log.txt" 2>&1
else
  ( cd "$RUN" && timeout "$ICARUS_SIM_TIMEOUT" vvp -n "$BUILD/c910.vvp" "${ARGS[@]}" ) > "$OUT/log.txt" 2>&1
fi
RC=$?
set -e
echo "simulator exit code $RC" >> "$OUT/log.txt"
rm -rf "$RUN"
grep -E '^SB ' "$OUT/log.txt" | sed 's/^SB //' > "$OUT/counts_raw.txt" || true
val() { grep -m1 "^$1=" "$OUT/counts_raw.txt" | cut -d= -f2- || true; }

VERDICT=FAIL; WHY=""
END_REASON="$(val end_reason)"; GOT_CHECKSUM="$(val load_checksum)"
if [ "$RC" -eq 124 ]; then WHY="timeout (wall clock)"
elif [ -z "$GOT_CHECKSUM" ]; then WHY="no load checksum: the testbench did not start (exit code $RC)"
elif [ "$GOT_CHECKSUM" != "$EXPECTED_CHECKSUM" ]; then WHY="load check: SRAM checksum $GOT_CHECKSUM, expected $EXPECTED_CHECKSUM"
elif [ -z "$END_REASON" ]; then WHY="no end line (exit code $RC)"
elif [ "$END_REASON" != tohost ]; then WHY="ended by $END_REASON at cycle $(val end_cycle), no tohost store"
elif [ "$(val tohost_value_found)" != 1 ]; then VERDICT=RAN; WHY="tohost store at cycle $(val end_cycle), value not captured"
else
  LOW=$(( $(val tohost_value) & 0xffffffff ))
  if [ "$LOW" -eq 1 ]; then
    if [ "$TOHOST_ALIGNED" = 1 ]; then VERDICT=PASS; else VERDICT=RAN; fi
    WHY="tohost = 1 (exit code 0) after $(val end_cycle) cycles"
  elif [ $(( LOW & 1 )) -eq 1 ]; then WHY="tohost exit code $(( LOW >> 1 ))"
  else WHY="tohost value $(val tohost_value) is even: an HTIF syscall (printf / fromhost), not supported here"; fi
fi

# ---- 6. counts.txt (same keys as ways 3 / 4 where the meaning matches) ----
{
  echo "way=$WAY_ID"; echo "label=XuanTie C910 L1D"; echo "design=openc910 ${C910_COMMIT:0:7} (smart_run SoC, core 0)"
  echo "cache_shape=$CACHE_SHAPE"; echo "line_bytes=$LINE_BYTES"; echo "l2_shape=$L2_SHAPE"
  if [ "$BOOT" = crt0 ]; then echo "prefetch=L1D + L2 prefetch on (mhint 0x6e30c, as smart_run crt0)"; else echo "prefetch=off (mhint reset value)"; fi
  echo "driver=full C910 core (OoO, 3-wide retire)"; echo "simulator=$VV"; echo "verdict=$VERDICT"
  grep -E '^(elf_sha256|image_sha256)=' "$OUT/elf_sha256.txt"
  perl -e '
    my %v; while (<STDIN>) { chomp; $v{$1} = $2 if /^(\w+)=(.*)$/; }
    my $n = sub { my $k = shift; defined $v{$k} && $v{$k} =~ /^\d+$/ ? $v{$k} : undef };
    my $g = sub { my $x = $n->($_[0]); defined $x ? $x : "n/c" };
    my $all = sub { for (@_) { return 0 unless defined $n->($_); } 1 };
    print "committed_instr=", $g->("committed_instr"), "\ncommitted_loads=", $g->("committed_loads"), "\ncommitted_stores=", $g->("committed_stores"), "\n";
    print "committed_basis=retire slots of ct_rtu_rob_rt with a PC in the program window, minstret rule (num, not split), up to the last store retired (= tohost)\n";
    print "loads_seen=", $g->("hpm_read_access"), "\nloads_seen_basis=HPM L1D read access (cacheable loads, first pass in DA, incl. wrong path)\n";
    print "wrongpath_loads=", ($all->("hpm_read_access", "committed_loads") ? $v{hpm_read_access} - $v{committed_loads} : "n/c"), "\n";
    print "uncached_loads=", $g->("uncached_loads"), "\nread_req=-\n";
    print "stores_seen=", $g->("hpm_write_access"), "\nstores_seen_basis=HPM L1D write access (cacheable stores, first pass in DA)\n";
    my $lf = $all->("fills_from_read_buffer", "fills_from_prefetch") ? $v{fills_from_read_buffer} + $v{fills_from_prefetch} : "n/c";
    print "lines_fetched=$lf\n";
    print "load_misses=", $g->("load_line_requests"), "\nstore_misses=", $g->("store_line_requests"), "\nprefetch_fills=", $g->("fills_from_prefetch"), "\n";
    my $mg = $all->("load_rb_merges", "load_index_waits") ? $v{load_rb_merges} + $v{load_index_waits} : "n/c";
    print "merged=$mg\nmerged_loads=$mg\nmerged_stores=0\n";
    print "merged_note=loads: read-buffer merge ", $g->("load_rb_merges"), " + same-index replay ", $g->("load_index_waits"), "; stores wait (no merge)\n";
    print "vc_hits=-\n";
    print "loadpipe_hits=", ($all->("hpm_read_access", "hpm_read_miss") ? $v{hpm_read_access} - $v{hpm_read_miss} : "n/c"), "\nloadpipe_misses=", $g->("hpm_read_miss"), "\n";
    print "load_requests=", $g->("hpm_read_access"), "\nload_hits=",
          ($all->("hpm_read_access", "load_line_requests") && $mg ne "n/c" ? $v{hpm_read_access} - $v{load_line_requests} - $mg : "n/c"), "\n";
    print "store_requests=", $g->("hpm_write_access"), "\nstore_hits=",
          ($all->("hpm_write_access", "store_line_requests") ? $v{hpm_write_access} - $v{store_line_requests} : "n/c"), "\n";
    print "exact_basis=cacheable requests in the DA stage, first pass (includes wrong-path loads)\n";
    if ($all->("hpm_read_access", "hpm_write_access", "hpm_read_miss", "hpm_write_miss") && $v{hpm_read_access} + $v{hpm_write_access} > 0) {
        my $t = $v{hpm_read_access} + $v{hpm_write_access};
        printf "hit_pct_own=%.3f\n", 100 * ($t - $v{hpm_read_miss} - $v{hpm_write_miss}) / $t;
    } else { print "hit_pct_own=n/c\n"; }
    print "hit_pct_basis=(HPM read + write access - HPM read + write miss) / access (vendor events; read miss includes RB merges)\n";
    print "hpm_read_access=", $g->("hpm_read_access"), "\nhpm_read_miss=", $g->("hpm_read_miss"), "\n";
    print "hpm_write_access=", $g->("hpm_write_access"), "\nhpm_write_miss=", $g->("hpm_write_miss"), "\n";
    print "fills_from_read_buffer=", $g->("fills_from_read_buffer"), "\n";
    if ($all->("load_line_requests", "store_line_requests", "fills_from_read_buffer")) {
        my $s = $v{load_line_requests} + $v{store_line_requests};
        print "fill_check=", ($s == $v{fills_from_read_buffer} ? "equal" : "differs"), " (load + store line requests $s, LFB fills from RB $v{fills_from_read_buffer})\n";
    } else { print "fill_check=n/c\n"; }
    print "cycles=", $g->("end_cycle"), "\ncycles_note=CPU cycles from reset release to the tohost store leaving the store queue (incl. boot stub and cache invalidation)\n";
    print "program_cycles=", ($all->("end_cycle", "program_start_cycle") ? $v{end_cycle} - $v{program_start_cycle} : "n/c"), "\n";
    print "retired_instr_total=", $g->("retired_instr_total"), "\n";
  ' < "$OUT/counts_raw.txt"
} > "$OUT/counts.txt"
echo "$VERDICT $WAY_ID ($CACHE_SHAPE): $WHY" | tee "$OUT/verdict.txt"
cat "$OUT/counts_raw.txt"
[ "$VERDICT" = PASS ]
