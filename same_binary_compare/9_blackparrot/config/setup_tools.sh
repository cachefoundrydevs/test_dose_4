#!/usr/bin/env bash
# ======================================================================================================================
# setup_tools.sh - way 9: Verilator at the commit BlackParrot's tool repository pins, built from source into a prefix
# ======================================================================================================================
# IN SIMPLE WORDS  The BlackParrot testbench needs a Verilator >= 5.036 (it carries notes for 5.036 and uses --binary
#                  with timing); Ubuntu 24.04's apt has 5.020. This builds VERILATOR_COMMIT (blackparrot.conf, the
#                  gitlink of black-parrot-tools master) into <prefix>/verilator. Skipped when <prefix>/verilator/.stamp
#                  already names the same commit and compiler (CI caches the prefix; restore it at the SAME absolute
#                  path: Verilator has its install root compiled in).
# INPUTS   setup_tools.sh <prefix>          env: JOBS, TOOL_CXX override blackparrot.conf
# OUTPUTS  <prefix>/verilator/bin/verilator, <prefix>/verilator_build.log, <prefix>/env.sh (PATH), <prefix>/tools_info.txt
# TOOLS    Ubuntu 24.04: sudo apt-get install -y git curl make perl autoconf flex bison help2man libfl2 libfl-dev
#          zlib1g-dev g++ ccache (ccache optional)
# NETWORK  github.com (Verilator commit tarball)
# EXAMPLE  bash 9_blackparrot/config/setup_tools.sh $HOME/sbc_blackparrot/tools && . $HOME/sbc_blackparrot/tools/env.sh
# NOT RUN  written offline 2026-12-18
# ======================================================================================================================
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$HERE/blackparrot.conf"
PREFIX="${1:?usage: setup_tools.sh <prefix>}"
mkdir -p "$PREFIX"; PREFIX="$(cd "$PREFIX" && pwd)"
TMPB="$(mktemp -d)"; trap 'rm -rf "$TMPB"' EXIT
die() { echo "ERROR setup_tools: $*" >&2; exit 1; }
need() { command -v "$1" > /dev/null || die "'$1' not found ($2)"; }
need curl "apt install curl"; need make "apt install make"; need perl "apt install perl"; need tar tar
need "$TOOL_CXX" "apt install g++ (or TOOL_CXX=...)"
TOOL_CC="$(echo "$TOOL_CXX" | sed 's/g++/gcc/; s/clang++/clang/')"
need "$TOOL_CC" "C compiler matching $TOOL_CXX"

VSTAMP="$VERILATOR_COMMIT $TOOL_CXX"
if [ "$(cat "$PREFIX/verilator/.stamp" 2>/dev/null)" = "$VSTAMP" ]; then
  echo "verilator: ${VERILATOR_COMMIT:0:7} already in $PREFIX/verilator"
else
  need autoconf "apt install autoconf"; need flex "apt install flex libfl-dev"; need bison "apt install bison"
  echo "verilator: building ${VERILATOR_COMMIT:0:7} with $TOOL_CXX (about 10-20 min on 4 cores; log verilator_build.log)"
  curl -fsSL --retry 3 "$VERILATOR_REPO/archive/$VERILATOR_COMMIT.tar.gz" -o "$TMPB/verilator.tgz"
  mkdir -p "$TMPB/verilator" && tar -xzf "$TMPB/verilator.tgz" -C "$TMPB/verilator" --strip-components=1
  rm -rf "$PREFIX/verilator"
  ( unset VERILATOR_ROOT; cd "$TMPB/verilator" && autoconf && ./configure --prefix="$PREFIX/verilator" CC="$TOOL_CC" CXX="$TOOL_CXX" \
      && make -j"$JOBS" && make install ) > "$PREFIX/verilator_build.log" 2>&1 \
    || { tail -40 "$PREFIX/verilator_build.log"; die "Verilator build (verilator_build.log)"; }
  "$PREFIX/verilator/bin/verilator" --version || die "the built verilator does not run"
  echo "$VSTAMP" > "$PREFIX/verilator/.stamp"
fi
{ echo "export PATH=\"$PREFIX/verilator/bin:\$PATH\""; echo "unset VERILATOR_ROOT"; } > "$PREFIX/env.sh"
{ echo "verilator_commit=$VERILATOR_COMMIT"; echo "verilator=$("$PREFIX/verilator/bin/verilator" --version)"; echo "cxx=$("$TOOL_CXX" --version | head -1)"; } > "$PREFIX/tools_info.txt"
cat "$PREFIX/tools_info.txt"
