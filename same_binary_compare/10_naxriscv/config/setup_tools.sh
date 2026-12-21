#!/usr/bin/env bash
# ======================================================================================================================
# setup_tools.sh - way 10: the tools NaxRiscv's generator and Verilator testbench need, at the pins of naxriscv.conf
# ======================================================================================================================
# PURPOSE  Installs into ONE prefix (cacheable as a whole; restore it at the SAME absolute path: Verilator has its
#          install root compiled in, and the simulator links <prefix>/spike/build/package.so by its absolute path):
#            <prefix>/verilator   Verilator VERILATOR_TAG (v4.228 = NaxRiscv's Makefile pin) built from the tag with
#                                 CXX=TOOL_CXX (g++-12 by default); the model is later compiled with the same compiler
#            <prefix>/spike       SpinalHDL's riscv-isa-sim fork at NAX_SPIKE_COMMIT (= NaxRiscv's ext/riscv-isa-sim),
#                                 built exactly like NaxRiscv's ci/install-libsdl-elfio-spikespinalhdl.sh: configure
#                                 --without-boost..., make, then package.so linked from spike.o + the static libraries
#                                 (the testbench makefile links build/*.a AND build/package.so). Plus ELFIO headers at
#                                 ELFIO_COMMIT in spike/include/elfio (the testbench includes <elfio/elfio.hpp>) and an
#                                 empty spike/lib (the makefile passes -L$(realpath spike/lib); SDL2 comes from apt).
#            <prefix>/sbt         the sbt launcher SBT_LAUNCHER_VERSION (sha256 checked); it runs the sbt version of the
#                                 work copy's project/build.properties (1.6.0)
#            <prefix>/env.sh      source it: PATH (verilator, sbt), NAX_SPIKE, NAX_TOOL_CXX
#          Each part is skipped when its stamp file matches. NOT installed here (system packages, see TOOLS): Java 11.
# INPUTS   setup_tools.sh <prefix>      env: JOBS, TOOL_CXX override naxriscv.conf
# OUTPUTS  the prefix above; <prefix>/tools_info.txt (versions), <prefix>/*_build.log
# TOOLS    Ubuntu 24.04: sudo apt-get install -y git curl make perl autoconf flex bison help2man libfl2 libfl-dev
#          zlib1g-dev gcc-12 g++-12 device-tree-compiler libboost-regex-dev libboost-system-dev libsdl2-dev
# NETWORK  github.com: verilator tag tarball, riscv-isa-sim (SpinalHDL fork) and ELFIO commit tarballs, sbt release
# EXAMPLE  bash 10_naxriscv/config/setup_tools.sh $HOME/sbc_naxriscv/tools && . $HOME/sbc_naxriscv/tools/env.sh
# ======================================================================================================================
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$HERE/naxriscv.conf"
PREFIX="${1:?usage: setup_tools.sh <prefix>}"
mkdir -p "$PREFIX"; PREFIX="$(cd "$PREFIX" && pwd)"
TMPB="$(mktemp -d)"; trap 'rm -rf "$TMPB"' EXIT
die() { echo "ERROR setup_tools: $*" >&2; exit 1; }
need() { command -v "$1" > /dev/null || die "'$1' not found ($2)"; }
need curl "apt install curl"; need make "apt install make"; need perl "apt install perl"; need tar tar; need sha256sum coreutils
need "$TOOL_CXX" "apt install ${TOOL_CXX} (or TOOL_CXX=g++)"
TOOL_CC="$(echo "$TOOL_CXX" | sed 's/g++/gcc/')"
need "$TOOL_CC" "apt install ${TOOL_CC}"
CXXV="$("$TOOL_CXX" --version | head -1)"

# ---- 1. Verilator ----
VSTAMP="$VERILATOR_TAG $VERILATOR_COMMIT $TOOL_CXX"   # compiler NAME, not its version line: a runner image update must not force a silent rebuild
if [ "$(cat "$PREFIX/verilator/.stamp" 2>/dev/null)" = "$VSTAMP" ]; then
  echo "verilator: $VERILATOR_TAG already in $PREFIX/verilator"
else
  need autoconf "apt install autoconf"; need flex "apt install flex libfl-dev"; need bison "apt install bison"
  echo "verilator: building $VERILATOR_TAG with $TOOL_CXX (about 10-15 min on 4 cores)"
  curl -fsSL "https://github.com/verilator/verilator/archive/$VERILATOR_COMMIT.tar.gz" -o "$TMPB/verilator.tgz"
  mkdir -p "$TMPB/verilator" && tar -xzf "$TMPB/verilator.tgz" -C "$TMPB/verilator" --strip-components=1
  rm -rf "$PREFIX/verilator"
  ( unset VERILATOR_ROOT; cd "$TMPB/verilator" && autoconf && ./configure --prefix="$PREFIX/verilator" CC="$TOOL_CC" CXX="$TOOL_CXX" \
      && make -j"$JOBS" && make install ) > "$PREFIX/verilator_build.log" 2>&1 \
    || { tail -40 "$PREFIX/verilator_build.log"; die "Verilator build (verilator_build.log)"; }
  "$PREFIX/verilator/bin/verilator" --version | grep -q "Verilator ${VERILATOR_TAG#v} " || die "verilator --version is not ${VERILATOR_TAG#v}"
  echo "$VSTAMP" > "$PREFIX/verilator/.stamp"
fi

# ---- 2. Spike fork (lock-step reference of the testbench) + ELFIO headers ----
SSTAMP="$NAX_SPIKE_COMMIT $ELFIO_COMMIT $TOOL_CXX"
SP="$PREFIX/spike"
if [ "$(cat "$SP/.stamp" 2>/dev/null)" = "$SSTAMP" ]; then
  echo "spike: SpinalHDL/riscv-isa-sim ${NAX_SPIKE_COMMIT:0:7} already in $SP"
else
  echo "spike: building SpinalHDL/riscv-isa-sim ${NAX_SPIKE_COMMIT:0:7} with $TOOL_CXX (about 5-10 min)"
  curl -fsSL "https://github.com/SpinalHDL/riscv-isa-sim/archive/$NAX_SPIKE_COMMIT.tar.gz" -o "$TMPB/spike.tgz"
  rm -rf "$SP"; mkdir -p "$SP"
  tar -xzf "$TMPB/spike.tgz" -C "$SP" --strip-components=1
  mkdir -p "$SP/build" "$SP/lib" "$SP/include"
  ( cd "$SP/build" && ../configure --prefix="$SP" --without-boost --without-boost-asio --without-boost-regex CC="$TOOL_CC" CXX="$TOOL_CXX" \
      && make -j"$JOBS" \
      && "$TOOL_CXX" --shared -L. -Wl,--export-dynamic -L/usr/lib/x86_64-linux-gnu -Wl,-rpath,/lib -o package.so spike.o \
           libspike_main.a libriscv.a libdisasm.a libsoftfloat.a libfesvr.a libfdt.a -lpthread -ldl \
           -lboost_regex -lboost_system -lpthread -lboost_system -lboost_regex ) > "$PREFIX/spike_build.log" 2>&1 \
    || { tail -40 "$PREFIX/spike_build.log"; die "Spike build (spike_build.log)"; }
  for f in libspike_main.a libriscv.a libdisasm.a libsoftfloat.a libfesvr.a libfdt.a package.so; do
    [ -f "$SP/build/$f" ] || die "no $SP/build/$f after the Spike build (the testbench makefile links it)"
  done
  echo "elfio: headers at ${ELFIO_COMMIT:0:7}"
  curl -fsSL "https://github.com/serge1/ELFIO/archive/$ELFIO_COMMIT.tar.gz" -o "$TMPB/elfio.tgz"
  mkdir -p "$TMPB/elfio" && tar -xzf "$TMPB/elfio.tgz" -C "$TMPB/elfio" --strip-components=1
  [ -f "$TMPB/elfio/elfio/elfio.hpp" ] || die "no elfio/elfio.hpp in the ELFIO tarball"
  rm -rf "$SP/include/elfio"; cp -R "$TMPB/elfio/elfio" "$SP/include/"
  echo "$SSTAMP" > "$SP/.stamp"
fi

# ---- 3. sbt launcher ----
if [ "$(cat "$PREFIX/sbt/.stamp" 2>/dev/null)" = "$SBT_LAUNCHER_VERSION" ]; then
  echo "sbt: launcher $SBT_LAUNCHER_VERSION already in $PREFIX/sbt"
else
  echo "sbt: launcher $SBT_LAUNCHER_VERSION"
  curl -fsSL "$SBT_LAUNCHER_URL" -o "$TMPB/sbt.tgz"
  GOT="$(sha256sum < "$TMPB/sbt.tgz" | cut -c1-64)"
  [ "$GOT" = "$SBT_LAUNCHER_SHA256" ] || die "sbt tarball sha256 $GOT, expected $SBT_LAUNCHER_SHA256"
  rm -rf "$PREFIX/sbt"; tar -xzf "$TMPB/sbt.tgz" -C "$PREFIX"
  [ -x "$PREFIX/sbt/bin/sbt" ] || die "no sbt/bin/sbt in the launcher tarball"
  echo "$SBT_LAUNCHER_VERSION" > "$PREFIX/sbt/.stamp"
fi

# ---- 4. env.sh + versions ----
{
  echo "# generated by 10_naxriscv/config/setup_tools.sh: source me"
  echo "export PATH=\"$PREFIX/verilator/bin:$PREFIX/sbt/bin:\$PATH\""
  echo "unset VERILATOR_ROOT"
  echo "export NAX_SPIKE=\"$SP\""
  echo "export NAX_TOOL_CXX=\"$TOOL_CXX\""
} > "$PREFIX/env.sh"
# shellcheck disable=SC1091
. "$PREFIX/env.sh"
{
  echo "prefix=$PREFIX"
  echo "verilator=$(verilator --version 2>/dev/null || echo missing)"
  echo "verilator_commit=$VERILATOR_COMMIT"
  echo "tool_cxx=$CXXV"
  echo "spike_commit=$NAX_SPIKE_COMMIT (SpinalHDL/riscv-isa-sim)"
  echo "elfio_commit=$ELFIO_COMMIT"
  echo "sbt_launcher=$SBT_LAUNCHER_VERSION"
  echo "sdl2=$(pkg-config --modversion sdl2 2>/dev/null || echo 'missing (apt install libsdl2-dev)')"
  echo "boost_regex=$(ls /usr/lib/x86_64-linux-gnu/libboost_regex.so 2>/dev/null || echo 'missing (apt install libboost-regex-dev)')"
} | tee "$PREFIX/tools_info.txt"
grep -q 'missing' "$PREFIX/tools_info.txt" && echo "WARNING: a tool / library is missing (see above); the testbench build needs SDL2 and boost regex / system"
echo "tools ready: . $PREFIX/env.sh"
