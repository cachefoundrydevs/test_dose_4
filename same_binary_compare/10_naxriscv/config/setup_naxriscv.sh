#!/usr/bin/env bash
# ======================================================================================================================
# setup_naxriscv.sh - way 10: the NaxRiscv WORK copy (git clone at NAX_COMMIT + the two submodules the build needs)
# ======================================================================================================================
# PURPOSE  1. git clone NAX_REPO <dir>, checkout NAX_COMMIT (detached), check HEAD
#          2. git submodule update --init (ONE level, no --recursive) of ext/SpinalHDL (the HDL library, compiled from
#             source by sbt: build.sbt dependsOn ProjectRef(file("ext/SpinalHDL"), ...)) and ext/rvls (build.sbt adds
#             ext/rvls/bindings/jni as a Scala source folder; main sources platform/Tracer.scala and
#             platform/tilelinkdemo/SocSim.scala use it). Their HEADs must equal the pins of naxriscv.conf.
#             NOT fetched: ext/NaxSoftware (test programs), ext/riscv-isa-sim (setup_tools.sh builds the same commit
#             from a tarball into the tools prefix), SpinalHDL's own cocotblib submodule.
#          3. src_compare.txt: diff -rq of the clone against 10_naxriscv/src (our reviewed copy of the same commit),
#             informational; the build uses the clone. Our files are added later by build_sim.sh (the clone stays
#             otherwise unchanged; the testbench is patched in a separate copy).
#          4. <dir>/.sbc_ready (= the pins), so run.sh / build_sim.sh know the copy is complete.
# INPUTS   setup_naxriscv.sh <dir>     (<dir> must not exist, or be a complete earlier setup with the same pins)
# OUTPUTS  <dir> (about 0.4 GB with the SpinalHDL history), <dir>/src_compare.txt, <dir>/.sbc_ready
# TOOLS    git, diff
# NETWORK  github.com (NaxRiscv, SpinalHDL, rvls)
# EXAMPLE  bash 10_naxriscv/config/setup_naxriscv.sh $HOME/sbc_naxriscv/naxriscv
# ======================================================================================================================
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WAY_DIR="$(cd "$HERE/.." && pwd)"
# shellcheck disable=SC1091
. "$HERE/naxriscv.conf"
DIR="${1:?usage: setup_naxriscv.sh <dir>}"
die() { echo "ERROR setup_naxriscv: $*" >&2; exit 1; }
command -v git > /dev/null || die "git not found"
READY="nax=$NAX_COMMIT spinalhdl=$NAX_SPINALHDL_COMMIT rvls=$NAX_RVLS_COMMIT"
if [ -f "$DIR/.sbc_ready" ]; then
  [ "$(cat "$DIR/.sbc_ready")" = "$READY" ] || die "$DIR was set up with other pins ($(cat "$DIR/.sbc_ready")); remove it first"
  echo "NaxRiscv work copy already set up: $DIR"; exit 0
fi
[ ! -e "$DIR" ] || die "$DIR exists but is not a complete setup (no .sbc_ready); remove it first"
mkdir -p "$(dirname "$DIR")"

echo "cloning NaxRiscv into $DIR"
git clone -q "$NAX_REPO" "$DIR"
git -C "$DIR" -c advice.detachedHead=false checkout -q "$NAX_COMMIT"
[ "$(git -C "$DIR" rev-parse HEAD)" = "$NAX_COMMIT" ] || die "NaxRiscv HEAD $(git -C "$DIR" rev-parse HEAD), expected $NAX_COMMIT"

echo "submodules: ext/SpinalHDL ext/rvls (one level)"
git -C "$DIR" submodule update --init ext/SpinalHDL ext/rvls
check_sub() {
  local got; got="$(git -C "$DIR/$1" rev-parse HEAD)"
  [ "$got" = "$2" ] || die "$1 at $got, expected $2 (naxriscv.conf)"
  echo "$1 $got ok"
}
check_sub ext/SpinalHDL "$NAX_SPINALHDL_COMMIT"
check_sub ext/rvls "$NAX_RVLS_COMMIT"
[ -f "$DIR/ext/SpinalHDL/build.sbt" ] || die "ext/SpinalHDL has no build.sbt"
[ -d "$DIR/ext/rvls/bindings/jni" ] || die "ext/rvls has no bindings/jni (build.sbt needs it)"

# informational: the clone vs our reviewed src/ copy (both at NAX_COMMIT; src/ has no .git and empty ext/)
if [ -d "$WAY_DIR/src/src" ]; then
  { echo "diff -rq <clone> 10_naxriscv/src (excluding .git and ext/):"
    diff -rq -x .git -x ext "$DIR" "$WAY_DIR/src" || true; } > "$DIR/src_compare.txt" 2>&1
  echo "src_compare: $(($(wc -l < "$DIR/src_compare.txt") - 1)) difference line(s) (see $DIR/src_compare.txt)"
fi
echo "$READY" > "$DIR/.sbc_ready"
echo "NaxRiscv work copy ready: $DIR"
