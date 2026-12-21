#!/usr/bin/env bash
# run_icarus_sim.sh: whole-cache tests in Icarus Verilog. Same arguments as run_sim.sh without the first one. See README.md.
exec bash "$(dirname "$0")/run_sim.sh" icarus "$@"
