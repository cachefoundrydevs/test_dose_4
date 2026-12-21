#!/usr/bin/env bash
# run_vivado_sim.sh: whole-cache tests in Vivado xsim (batch). Same arguments as run_sim.sh without the first one. See README.md.
exec bash "$(dirname "$0")/run_sim.sh" xsim "$@"
