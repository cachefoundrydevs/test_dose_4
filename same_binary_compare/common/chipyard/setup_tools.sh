#!/usr/bin/env bash
# ======================================================================================================================
# setup_tools.sh - the tools a Chipyard Verilator simulator needs, WITHOUT conda and WITHOUT a RISC-V cross compiler
# ======================================================================================================================
# PURPOSE  Chipyard's own flow (build-setup.sh) makes a ~5 GB conda environment and builds a full RISC-V toolchain
#          (gcc, pk, riscv-tests, libgloss). We bring our own ELF, so we only need what the generator and the
#          Verilator simulator use. Installed into ONE prefix (cacheable as a whole, must be restored at the SAME
#          absolute path because the simulator has an rpath to <prefix>/riscv/lib and Verilator a compiled-in root):
#            <prefix>/verilator   Verilator VERILATOR_VERSION built from the tag (VERILATOR_SOURCE=apt: use the system one)
#            <prefix>/firtool     CIRCT firtool FIRTOOL_VERSION (prebuilt 9 MB firrtl-bin tarball, sha256 checked)
#            <prefix>/riscv       = $RISCV: Spike at CY_SPIKE_COMMIT (Chipyard's submodule pin) built like
#                                 scripts/build-toolchain-extra.sh does: --with-boost=no ..., make install, + libfesvr.a.
#                                 The simulator links -lriscv -lfesvr from here (sims/common-sim-flags.mk).
#            <prefix>/env.sh      source it: PATH, RISCV, FIRTOOL_BIN
#          Each part is skipped when its stamp file says it is already built with the same version.
#          NOT installed here (system packages, see TOOLS): Java, dtc (the generator calls it for the boot ROM DTB),
#          jq + python3 (Chipyard's make flow), make, g++, git, curl, autoconf/flex/bison (Verilator build).
# INPUTS   setup_tools.sh <prefix>      env: VERILATOR_SOURCE, JOBS override chipyard.conf
# OUTPUTS  the prefix above; tools_info.txt in it (versions)
# TOOLS    Ubuntu 24.04: sudo apt-get install -y git curl make g++ perl python3 jq device-tree-compiler autoconf flex bison
#          help2man libfl2 libfl-dev zlib1g-dev ccache openjdk-17-jdk-headless   (GitHub's runner already has a JDK 17)
# NETWORK  github.com: verilator tag tarball, llvm/circt release asset, riscv-isa-sim commit tarball
# EXAMPLE  bash common/chipyard/setup_tools.sh $HOME/sbc_cy_tools && . $HOME/sbc_cy_tools/env.sh
# ======================================================================================================================
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_VERILATOR_SOURCE="${VERILATOR_SOURCE:-}"; ENV_JOBS="${JOBS:-}"     # the environment wins over chipyard.conf
# shellcheck disable=SC1091
. "$HERE/chipyard.conf"
VERILATOR_SOURCE="${ENV_VERILATOR_SOURCE:-$VERILATOR_SOURCE}"; JOBS="${ENV_JOBS:-$JOBS}"
PREFIX="${1:?usage: setup_tools.sh <prefix>}"
mkdir -p "$PREFIX"; PREFIX="$(cd "$PREFIX" && pwd)"
NPROC="$(nproc 2>/dev/null || echo "$JOBS")"
TMPB="$(mktemp -d)"; trap 'rm -rf "$TMPB"' EXIT
die() { echo "ERROR setup_tools: $*" >&2; exit 1; }
need() { command -v "$1" > /dev/null || die "'$1' not found ($2)"; }
need curl "apt install curl"; need make "apt install make"; need g++ "apt install g++"; need perl "apt install perl"
need sha256sum coreutils; need tar tar

# ---- 1. Verilator ----
if [ "$VERILATOR_SOURCE" = apt ]; then
  need verilator "apt install verilator (5.020 on Ubuntu 24.04)"
  echo "verilator: system $(verilator --version)"
elif [ "$(cat "$PREFIX/verilator/.stamp" 2>/dev/null)" = "$VERILATOR_VERSION" ]; then
  echo "verilator: $VERILATOR_VERSION already in $PREFIX/verilator"
else
  need autoconf "apt install autoconf"; need flex "apt install flex libfl-dev"; need bison "apt install bison"
  echo "verilator: building v$VERILATOR_VERSION (about 10-15 min on 4 cores)"
  curl -fsSL "https://github.com/verilator/verilator/archive/refs/tags/v$VERILATOR_VERSION.tar.gz" -o "$TMPB/verilator.tgz"
  mkdir -p "$TMPB/verilator" && tar -xzf "$TMPB/verilator.tgz" -C "$TMPB/verilator" --strip-components=1
  rm -rf "$PREFIX/verilator"
  ( cd "$TMPB/verilator" && autoconf && ./configure --prefix="$PREFIX/verilator" && make -j"$NPROC" && make install ) \
    > "$PREFIX/verilator_build.log" 2>&1 || { tail -40 "$PREFIX/verilator_build.log"; die "Verilator build (verilator_build.log)"; }
  echo "$VERILATOR_VERSION" > "$PREFIX/verilator/.stamp"
fi

# ---- 2. firtool ----
if [ "$(cat "$PREFIX/firtool/.stamp" 2>/dev/null)" = "$FIRTOOL_VERSION" ]; then
  echo "firtool: $FIRTOOL_VERSION already in $PREFIX/firtool"
else
  echo "firtool: downloading $FIRTOOL_VERSION"
  curl -fsSL "$FIRTOOL_URL" -o "$TMPB/firtool.tgz"
  GOT="$(sha256sum < "$TMPB/firtool.tgz" | cut -c1-64)"
  [ "$GOT" = "$FIRTOOL_SHA256" ] || die "firtool tarball sha256 $GOT, expected $FIRTOOL_SHA256"
  rm -rf "$PREFIX/firtool"; mkdir -p "$PREFIX/firtool/dist"
  tar -xzf "$TMPB/firtool.tgz" -C "$PREFIX/firtool/dist"
  FT="$(find "$PREFIX/firtool/dist" -type f -name firtool -path '*bin*' | head -1)"
  [ -n "$FT" ] || die "no bin/firtool inside $FIRTOOL_URL"
  mkdir -p "$PREFIX/firtool/bin"; ln -sf "$FT" "$PREFIX/firtool/bin/firtool"
  "$PREFIX/firtool/bin/firtool" --version | grep -q "firtool-$FIRTOOL_VERSION" || die "firtool --version is not $FIRTOOL_VERSION"
  echo "$FIRTOOL_VERSION" > "$PREFIX/firtool/.stamp"
fi

# ---- 3. Spike libraries (libriscv, libfesvr) = $RISCV ----
if [ "$(cat "$PREFIX/riscv/.stamp" 2>/dev/null)" = "$CY_SPIKE_COMMIT" ]; then
  echo "spike/fesvr: $CY_SPIKE_COMMIT already in $PREFIX/riscv"
else
  echo "spike/fesvr: building riscv-isa-sim ${CY_SPIKE_COMMIT:0:7} (Chipyard's pin; about 5-10 min)"
  curl -fsSL "https://github.com/riscv-software-src/riscv-isa-sim/archive/$CY_SPIKE_COMMIT.tar.gz" -o "$TMPB/spike.tgz"
  mkdir -p "$TMPB/spike" && tar -xzf "$TMPB/spike.tgz" -C "$TMPB/spike" --strip-components=1
  rm -rf "$PREFIX/riscv"; mkdir -p "$TMPB/spike/build"
  ( cd "$TMPB/spike/build" && ../configure --prefix="$PREFIX/riscv" --with-boost=no --with-boost-asio=no --with-boost-regex=no \
      && make -j"$NPROC" && make install && make libfesvr.a && cp -p libfesvr.a "$PREFIX/riscv/lib/" ) \
    > "$PREFIX/spike_build.log" 2>&1 || { tail -40 "$PREFIX/spike_build.log"; die "Spike build (spike_build.log)"; }
  [ -f "$PREFIX/riscv/lib/libfesvr.a" ] || die "no libfesvr.a after the Spike build"
  ls "$PREFIX"/riscv/lib/libriscv.* > /dev/null 2>&1 || die "no libriscv after the Spike install (the simulator links -lriscv)"
  [ -f "$PREFIX/riscv/include/fesvr/htif.h" ] || die "no fesvr headers after the Spike install"
  echo "$CY_SPIKE_COMMIT" > "$PREFIX/riscv/.stamp"
fi

# ---- 4. env.sh + versions ----
{
  echo "# generated by setup_tools.sh: source me"
  [ "$VERILATOR_SOURCE" = apt ] || echo "export PATH=\"$PREFIX/verilator/bin:\$PATH\""
  echo "export PATH=\"$PREFIX/firtool/bin:$PREFIX/riscv/bin:\$PATH\""
  echo "export RISCV=\"$PREFIX/riscv\""
  echo "export FIRTOOL_BIN=\"$PREFIX/firtool/bin/firtool\""
  echo "export LD_LIBRARY_PATH=\"$PREFIX/riscv/lib\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}\""
} > "$PREFIX/env.sh"
# shellcheck disable=SC1091
. "$PREFIX/env.sh"
{
  echo "prefix=$PREFIX"
  echo "verilator=$(verilator --version 2>/dev/null || echo missing)"
  echo "firtool=$(firtool --version 2>/dev/null | grep -m1 -o 'firtool-[0-9.]*' || echo missing)"
  echo "spike_commit=$CY_SPIKE_COMMIT"
  echo "java=$(java -version 2>&1 | head -1 || echo missing)"
  echo "dtc=$(dtc --version 2>/dev/null | head -1 || echo missing)"
  echo "jq=$(jq --version 2>/dev/null || echo missing)"
  echo "python3=$(python3 --version 2>/dev/null || echo missing)"
} | tee "$PREFIX/tools_info.txt"
grep -q '=missing' "$PREFIX/tools_info.txt" && echo "WARNING: a system tool is missing (see above); the Chipyard build needs java, dtc, jq, python3"
echo "tools ready: . $PREFIX/env.sh"
