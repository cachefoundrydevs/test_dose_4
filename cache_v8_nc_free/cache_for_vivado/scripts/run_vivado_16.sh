#!/usr/bin/env bash
# run_vivado_16.sh: Vivado xsim, 16 tests at the same time (JOBS=n changes it; each xsim test needs about 1 to 2 GB). Wrapper of run_sim.sh.
# Usage (from anywhere):
#   bash scripts/run_vivado_16.sh                       # sim/tests_quick.txt
#   bash scripts/run_vivado_16.sh sim/tests_all.txt     # another list file
# Every failed test leaves sim_out/<test>/debug/ (first_error.txt, errors_all.txt, run_tail400.log, waves). Nothing under sim_out* is committed.
set -uo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd); cd "$HERE" || exit 1
export JOBS=${JOBS:-16}
LIST=sim/tests_quick.txt
if [ $# -gt 0 ] && [ "${1#--}" = "$1" ]; then LIST=$1; shift; fi
exec bash scripts/run_sim.sh xsim file "$LIST" "$@"
