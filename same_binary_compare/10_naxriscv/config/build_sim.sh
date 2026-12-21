#!/usr/bin/env bash
# ======================================================================================================================
# build_sim.sh - way 10: one NaxRiscv Verilator simulator (VNaxRiscv) for a CONFIG of naxriscv.conf, copied to <out>
# ======================================================================================================================
# PURPOSE  1. stamp = sha256 of everything that changes the simulator (naxriscv.conf, SameBinaryNax.scala, overlay.pl,
#             this script, CONFIG, TOOL_CXX). If <out>/stamp matches and <out>/VNaxRiscv exists: reuse, done.
#          2. Scala: config/SameBinaryNax.scala -> <nax>/src/main/scala/naxriscv/sbc/SameBinaryNax.scala (LF)
#          3. Verilog: in <nax>: sbt --batch "runMain naxriscv.sbc.SameBinaryGen64 --dcache-bytes B --dcache-ways W"
#             -> <nax>/NaxRiscv.v + <nax>/nax.h (log: build_gen.log; first run compiles SpinalHDL from source)
#          4. shape check (shape_check.txt, FAIL on a mismatch): nax.h SBC_DCACHE_BYTES / _WAYS / _LINE_BYTES (written
#             from the generated DataCache parameters) = the config, the generator's "SBC_SHAPE" line, and every probe
#             name of the plugin present in NaxRiscv.v (its "verilator public" comment is reported, not required)
#          5. testbench: copy of <nax>/src/test/cpp/naxriscv into <out>/build/tb, config/overlay.pl patch on the copy,
#             then the upstream makefile: make compile NAXRISCV_GEN_FOLDER=<nax> SPIKE=<tools>/spike TRACE=no
#             THREAD_COUNT=JOBS (log: build_sim.log). Verilator is <tools>/verilator (4.228, built with TOOL_CXX).
#          6. ldd check (ldd.txt: package.so of the tools prefix, SDL2, boost must resolve), copy obj_dir/VNaxRiscv to
#             <out>, keep nax.h, NaxRiscv.v.gz, logs, build_info.txt, stamp; remove <out>/build (obj_dir is large)
# INPUTS   build_sim.sh --nax DIR --tools DIR --config CLASS --out DIR [--rebuild] | --config CLASS --print-stamp
# OUTPUTS  <out>/{VNaxRiscv, stamp, build_info.txt, shape_check.txt, ldd.txt, nax.h, NaxRiscv.v.gz, build_gen.log, build_sim.log}
# TOOLS    the prefix of setup_tools.sh + Java 11 (JAVA_HOME, or JAVA_HOME_11_X64 on GitHub runners), make, perl, gzip
# NETWORK  sbt downloads sbt 1.6.0, Scala 2.12.18 and the library dependencies on the first build (Maven Central)
# EXAMPLE  bash 10_naxriscv/config/build_sim.sh --nax ~/sbc_naxriscv/naxriscv --tools ~/sbc_naxriscv/tools \
#            --config SameBinaryNax64 --out ~/sbc_naxriscv/sim/SameBinaryNax64
# ======================================================================================================================
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$HERE/naxriscv.conf"
die() { echo "ERROR build_sim: $*" >&2; exit 1; }
NAX=""; TOOLS=""; CONFIG=""; OUT=""; REBUILD=0; PRINT_STAMP=0
while [ $# -gt 0 ]; do
  case "$1" in
    --nax) NAX="$2"; shift 2 ;;
    --tools) TOOLS="$2"; shift 2 ;;
    --config) CONFIG="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    --rebuild) REBUILD=1; shift ;;
    --print-stamp) PRINT_STAMP=1; shift ;;
    *) die "unknown option $1" ;;
  esac
done
[ -n "$CONFIG" ] || die "--config missing"
nax_config_info "$CONFIG" || die "unknown config $CONFIG (naxriscv.conf)"
SCALA="$HERE/SameBinaryNax.scala"

# ---- 1. stamp ----
STAMP="$( { echo "config=$CONFIG cxx=$TOOL_CXX"; for f in naxriscv.conf SameBinaryNax.scala overlay.pl build_sim.sh; do
            echo "== $f"; tr -d '\r' < "$HERE/$f"; done; } | sha256sum | cut -c1-16)"
if [ "$PRINT_STAMP" = 1 ]; then echo "$STAMP"; exit 0; fi
[ -n "$NAX" ] && [ -n "$TOOLS" ] && [ -n "$OUT" ] || die "--nax, --tools and --out are required"
mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"
if [ "$REBUILD" = 0 ] && [ -x "$OUT/VNaxRiscv" ] && [ "$(cat "$OUT/stamp" 2>/dev/null)" = "$STAMP" ]; then
  echo "simulator reused: $OUT (stamp $STAMP)"; exit 0
fi
[ -f "$NAX/.sbc_ready" ] || die "$NAX is not set up (run setup_naxriscv.sh first)"
[ -f "$TOOLS/env.sh" ] || die "$TOOLS/env.sh missing (run setup_tools.sh first)"
NAX="$(cd "$NAX" && pwd)"; TOOLS="$(cd "$TOOLS" && pwd)"
# shellcheck disable=SC1091
. "$TOOLS/env.sh"
if [ -n "${NAX_JAVA_HOME:-}" ]; then export JAVA_HOME="$NAX_JAVA_HOME"
elif [ -n "${JAVA_HOME_11_X64:-}" ]; then export JAVA_HOME="$JAVA_HOME_11_X64"; fi     # GitHub runner images
[ -n "${JAVA_HOME:-}" ] && export PATH="$JAVA_HOME/bin:$PATH"
for t in java verilator sbt make perl gzip ldd; do command -v "$t" > /dev/null || die "'$t' not found"; done
JV="$(java -version 2>&1 | head -1)"
JMAJ="$(echo "$JV" | sed -n 's/.*version "\(1\.\)\{0,1\}\([0-9]*\).*/\2/p')"
[ "${JMAJ:-0}" -ge 8 ] || die "$JV: no usable Java"
[ "$JMAJ" = "$JAVA_MAJOR" ] || echo "WARNING: $JV, NaxRiscv's pin is Java $JAVA_MAJOR (Scala 2.12.18 / sbt 1.6.0 should also run on 17)"
rm -f "$OUT/VNaxRiscv" "$OUT/stamp" "$OUT/shape_check.txt"

# ---- 2. Scala into the work copy ----
mkdir -p "$NAX/src/main/scala/naxriscv/sbc"
tr -d '\r' < "$SCALA" > "$NAX/src/main/scala/naxriscv/sbc/SameBinaryNax.scala"

# ---- 3. Verilog + nax.h ----
echo "generating NaxRiscv ($CONFIG: D-cache $DCACHE_BYTES B / $DCACHE_WAYS ways; first run: SpinalHDL compile, 15-30 min; log build_gen.log)"
rm -f "$NAX/NaxRiscv.v" "$NAX/nax.h"
( cd "$NAX" && sbt --batch -J-Xmx"$SBT_HEAP" -J-Xss2M \
    "runMain naxriscv.sbc.SameBinaryGen64 --dcache-bytes $DCACHE_BYTES --dcache-ways $DCACHE_WAYS" ) < /dev/null > "$OUT/build_gen.log" 2>&1 \
  || { grep -n -E '\[error\]|Exception|Error:' "$OUT/build_gen.log" | head -40; tail -20 "$OUT/build_gen.log"; die "sbt generation (build_gen.log)"; }
[ -f "$NAX/NaxRiscv.v" ] && [ -f "$NAX/nax.h" ] || die "sbt ended without NaxRiscv.v / nax.h (build_gen.log)"

# ---- 4. shape + probe check ----
hval() { sed -n "s/^#define $1 \([0-9]*\)\$/\1/p" "$NAX/nax.h" | head -1; }
{
  echo "config=$CONFIG"
  echo "expected=bytes $DCACHE_BYTES ways $DCACHE_WAYS line $LINE_BYTES"
  echo "nax_h=bytes $(hval SBC_DCACHE_BYTES) ways $(hval SBC_DCACHE_WAYS) line $(hval SBC_DCACHE_LINE_BYTES) refill_slots $(hval SBC_DCACHE_REFILL_SLOTS) writeback_slots $(hval SBC_DCACHE_WRITEBACK_SLOTS) xlen $(hval XLEN) rvc $(hval RVC)"
  echo "generator=$(grep -m1 -o 'SBC_SHAPE.*' "$OUT/build_gen.log" || echo 'no SBC_SHAPE line')"
} > "$OUT/shape_check.txt"
OK=1
[ "$(hval SBC_DCACHE_BYTES)" = "$DCACHE_BYTES" ] && [ "$(hval SBC_DCACHE_WAYS)" = "$DCACHE_WAYS" ] && [ "$(hval SBC_DCACHE_LINE_BYTES)" = "$LINE_BYTES" ] || OK=0
[ "$(hval XLEN)" = 64 ] || OK=0
for p in sbDcacheRefillPush sbDcacheRefillPushUnique sbDcacheWritebackPush sbDcacheLoadCmdFire sbDcacheLoadRspValid sbDcacheLoadRspRedo \
         sbDcacheStoreCmdFire sbDcacheStoreCmdAddress sbDcacheStoreCmdData sbDcacheStoreCmdMask sbDcacheStoreCmdIo \
         sbDcacheStoreCmdPrefetch sbDcacheStoreCmdFlush sbDcacheStoreRspRedo; do
  # the name must exist (else the C++ cannot compile); the attribute text is only reported (SpinalHDL prints it as a
  # /* verilator public */ comment on the declaration; a different layout would show here first, then as a C++ error)
  if ! grep -q -E "\b$p\b" "$NAX/NaxRiscv.v"; then echo "probe $p MISSING"; OK=0
  elif grep -E "\b$p\b" "$NAX/NaxRiscv.v" | grep -q 'verilator public'; then echo "probe $p ok (verilator public)"
  else echo "probe $p present, WARNING: no 'verilator public' on its lines"; fi
done >> "$OUT/shape_check.txt"
SETS=$(( DCACHE_BYTES / DCACHE_WAYS / LINE_BYTES ))
if [ "$OK" = 1 ]; then echo "dcache_shape=$CACHE_SHAPE ($SETS sets), generated as configured" >> "$OUT/shape_check.txt"
else echo "SHAPE / PROBE CHECK FAILED" >> "$OUT/shape_check.txt"; cat "$OUT/shape_check.txt"; die "shape / probe check (shape_check.txt)"; fi
cat "$OUT/shape_check.txt"

# ---- 5. testbench (patched copy) + Verilator model ----
TB="$OUT/build/tb"
rm -rf "$OUT/build"; mkdir -p "$OUT/build"
cp -R "$NAX/src/test/cpp/naxriscv" "$TB"
rm -rf "$TB/obj_dir"
perl "$HERE/overlay.pl" patch "$TB" | tee "$OUT/overlay.txt"
echo "building the Verilator model with $(verilator --version) / $NAX_TOOL_CXX (expect 15-40 min, 4-8 GB; log build_sim.log)"
# SPIKE_OBJS= : the testbench makefile links Spike as static archives AND as package.so; both register the "clint" plugin, so the first run aborted with
# "Plugin clint already registered" (run 50723486393). Linking only package.so (it contains the same code, symbols exported) removes the second registration.
( cd "$TB" && make compile NAXRISCV_GEN_FOLDER="$NAX" SPIKE="$NAX_SPIKE" TRACE=no THREAD_COUNT="$JOBS" SPIKE_OBJS= ) > "$OUT/build_sim.log" 2>&1 \
  || { grep -n -E '%Error|error:' "$OUT/build_sim.log" | head -40; tail -20 "$OUT/build_sim.log"; die "Verilator / C++ build (build_sim.log)"; }
[ -x "$TB/obj_dir/VNaxRiscv" ] || die "no obj_dir/VNaxRiscv after the build"

# ---- 6. check the shared libraries, copy out ----
ldd "$TB/obj_dir/VNaxRiscv" > "$OUT/ldd.txt" 2>&1 || true
if grep -q 'not found' "$OUT/ldd.txt"; then cat "$OUT/ldd.txt"; die "VNaxRiscv has unresolved shared libraries (ldd.txt)"; fi
cp -p "$TB/obj_dir/VNaxRiscv" "$OUT/VNaxRiscv"
cp -p "$NAX/nax.h" "$OUT/nax.h"
gzip -9 -c "$NAX/NaxRiscv.v" > "$OUT/NaxRiscv.v.gz"
{
  echo "config=$CONFIG"
  echo "stamp=$STAMP"
  echo "naxriscv=$NAX_COMMIT"; echo "spinalhdl=$NAX_SPINALHDL_COMMIT"; echo "rvls=$NAX_RVLS_COMMIT"; echo "spike=$NAX_SPIKE_COMMIT"
  echo "verilator=$(verilator --version)"; echo "cxx=$("$NAX_TOOL_CXX" --version | head -1)"
  echo "java=$JV"; echo "sbt_launcher=$SBT_LAUNCHER_VERSION (sbt $(sed -n 's/^sbt.version=//p' "$NAX/project/build.properties"))"
  echo "dcache=$CACHE_SHAPE"; echo "verilog_lines=$(wc -l < "$NAX/NaxRiscv.v" | tr -d ' ')"
  echo "built=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
} > "$OUT/build_info.txt"
rm -rf "$OUT/build"
echo "$STAMP" > "$OUT/stamp"
echo "simulator built: $OUT/VNaxRiscv (stamp $STAMP)"
