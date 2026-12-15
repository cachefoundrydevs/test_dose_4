# test_dose_4

Timing and simulation runs of the frozen L1 data cache (`cache_v7_freeze/rtl`, comments removed) with the parameter
values of its real parent, not the module defaults.

| What | Started by | Results branch |
|---|---|---|
| Timing, ASAP7 post-synthesis (Yosys + OpenSTA, ideal clock, no wires; not place and route) | `request/timing_files_request.txt` | `timing-files-<trial>` (`FMAX.md`, `PARAM_CHECK.txt`) |
| Whole-cache simulation (Icarus, rtl + wrapper + dummy L2) | `request/whole_request.txt` | `results-whole` (`summary_all.txt`) |
| Write-allocate simulation | `request/walloc_request.txt` | `results-walloc` |
| Wrapper-only simulation set | `request/compat_request.txt` | `results-compat` |

Timing request: `top_params=HAS_VPU 0` times `l1d_top` with the value `l1d_top_single_port` passes (single-port core);
every other parameter of that instance equals the `l1d_top` default. `PARAM_CHECK.txt` shows whether Yosys applied it.
