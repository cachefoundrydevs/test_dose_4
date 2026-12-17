#!/usr/bin/env bash
# ======================================================================================================================
# run.sh - way 7: the ELF on SonicBOOM v3 (Chipyard), L1D counts from the tile's TileLink port
# ======================================================================================================================
# PURPOSE  Thin wrapper: everything is done by ../common/chipyard/way_run.sh (shared with the other Chipyard way) with
#          this folder's config/ (the .conf with the config table, the Scala config classes). See README.md.
#          Configs: SameBinaryMediumBoomConfig (L1D 64 KB / 4 / 64 B) | SameBinarySmallBoomConfig | SameBinaryLargeBoomConfig | SameBinaryMediumBoom16WayConfig
# INPUTS   run.sh <elf> [--out DIR] [--config CLASS] [--home DIR] [--cy-dir DIR] [--tools DIR] [--sim-dir DIR]
#                 [--setup] [--rebuild] [--max-cycles N] [--build-only]   (--build-only: build / reuse, no ELF, no run)
#            --setup   create what is missing first: tools (Verilator, firtool, Spike libs) and the Chipyard work copy
#            --home    big folders (default $SBC_CY_HOME or $HOME/sbc_chipyard): chipyard/, tools/, sim/<CONFIG>/
# OUTPUTS  <out>/verdict.txt counts.txt elf_sha256.txt log.txt counts_raw.txt + build / check files (way_run.sh header)
# TOOLS    bash, perl, sha256sum, timeout; a build needs Java, dtc, jq, python3, make, g++, git, curl (setup_tools.sh)
# NETWORK  only with --setup or a first build (Chipyard + submodules, tool sources, sbt dependencies)
# EXAMPLE  bash 7_boom/run.sh coremark.elf --setup --out /tmp/r/7_boom
# ======================================================================================================================
set -euo pipefail
WAY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[ $# -ge 1 ] || { sed -n '/^# INPUTS/,/^# OUTPUTS/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
exec bash "$WAY_DIR/../common/chipyard/way_run.sh" --way-dir "$WAY_DIR" "$@"
