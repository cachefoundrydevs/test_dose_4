#!/usr/bin/env bash
# ======================================================================================================================
# install_spike.sh - build the Spike ISA simulator used for the reference trace of ways 1 and 2 (pinned commit)
# ======================================================================================================================
# PURPOSE  Spike runs the ELF once and logs every committed instruction (--log-commits); spike2trace.pl turns that log
#          into the load / store trace the cache replay checks against. The earlier runs (test_dose_4 cva6_binary_trace,
#          2026-12-15) built riscv-isa-sim master of that day without a pin; this script pins SPIKE_COMMIT (master of
#          2026-12-16). The golden numbers (110 361 loads / 30 177 stores for the default binary) check the pin.
#          This Spike is NOT the one inside CVA6's harness (that one is CVA6's own, built by its setup).
# INPUTS   $1 = install prefix (default: $HOME/spike-<short commit>); env SPIKE_COMMIT to override the pin, JOBS (4)
# NEEDS    git, a C++ compiler, make, device-tree-compiler, libboost-regex-dev, libboost-system-dev
#          (Ubuntu 24.04: sudo apt-get install -y device-tree-compiler libboost-regex-dev libboost-system-dev build-essential)
# NETWORK  git clone https://github.com/riscv-software-src/riscv-isa-sim (only network access of this script)
# OUTPUTS  <prefix>/bin/spike ; prints the path; does nothing if <prefix>/bin/spike exists and records the same commit
# EXAMPLE  bash common/install_spike.sh "$HOME/spike" && export SPIKE="$HOME/spike/bin/spike"
# ======================================================================================================================
set -euo pipefail
SPIKE_COMMIT="${SPIKE_COMMIT:-129eaa195093de986dda812ba283f923f6883062}"
PREFIX="${1:-$HOME/spike-${SPIKE_COMMIT:0:7}}"
JOBS="${JOBS:-4}"
if [ -x "$PREFIX/bin/spike" ] && [ "$(cat "$PREFIX/spike_commit.txt" 2>/dev/null)" = "$SPIKE_COMMIT" ]; then
  echo "Spike already built: $PREFIX/bin/spike (commit $SPIKE_COMMIT)"; exit 0
fi
for T in git make g++ dtc; do command -v "$T" >/dev/null || { echo "ERROR: $T not found (see NEEDS in the header)" >&2; exit 1; }; done
SRC="$(mktemp -d)/riscv-isa-sim"
echo "building Spike $SPIKE_COMMIT into $PREFIX (log: $SRC.build.log)"
git init -q "$SRC"
git -C "$SRC" remote add origin https://github.com/riscv-software-src/riscv-isa-sim.git
git -C "$SRC" fetch -q --depth 1 origin "$SPIKE_COMMIT"
git -C "$SRC" checkout -q FETCH_HEAD
git -C "$SRC" submodule update -q --init --recursive --depth 1 || true
mkdir -p "$SRC/build"
( cd "$SRC/build" && ../configure --prefix="$PREFIX" && make -j"$JOBS" && make install ) > "$SRC.build.log" 2>&1 \
  || { tail -60 "$SRC.build.log"; echo "ERROR: Spike build failed" >&2; exit 1; }
echo "$SPIKE_COMMIT" > "$PREFIX/spike_commit.txt"
echo "Spike built: $PREFIX/bin/spike"
