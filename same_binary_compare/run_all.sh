#!/usr/bin/env bash
# ======================================================================================================================
# run_all.sh - one entry point: the same ELF through the chosen ways, then ONE comparison table
# ======================================================================================================================
# PURPOSE  1. checks the ELF (common/elf_tool.pl) and hashes it (common/hash_binary.sh -> elf_sha256.txt)
#          2. ways 1 / 2: makes the Spike trace ONCE (common/spike_trace.sh) and gives it to both
#          3. runs <way>/run.sh for each chosen way into <out>/<way>/ (a failing way does not stop the others)
#          4. common/collect.pl -> <out>/comparison.md and comparison.csv
#          Every way's run.sh also runs alone (see its README); this script only chains them.
# INPUTS   run_all.sh <elf> [--ways 1,2,3,4,5,6] [--out DIR] [--cva6-shape ours|published|both] [--sim icarus|verilator]
#                     [--cva6-args "..."] [--xs-args "..."]
#            --ways        which ways (default 1,2,3,4,5,6; 5 = HPDcache standalone, replays the same Spike trace;
#                          6 = XuanTie C910 full core, needs Verilator and many GB of memory, see 6_xuantie_c910/README.md)
#            --out         result folder (default: results/<date_time> next to this script)
#            --cva6-shape  way 3: ours (default), published, or both (two columns)
#            --sim         simulator of ways 1 / 2 (default: config/replay.conf, icarus)
#            --cva6-args / --xs-args   extra options passed to 3_cva6/run.sh / 4_xiangshan/run.sh
#                          (e.g. --cva6-args "--install-tools", --xs-args "--emu /path/emu")
#          env SPIKE = Spike binary for the trace (default: spike on PATH; build: common/install_spike.sh)
# OUTPUTS  <out>/elf_sha256.txt, <out>/trace/ (ways 1/2), <out>/<way>/{verdict.txt,counts.txt,elf_sha256.txt,log.txt,...},
#          <out>/comparison.md, <out>/comparison.csv, <out>/run_all.log; exit 0 only if every chosen way passed
# EXAMPLE  SPIKE=$HOME/spike/bin/spike bash run_all.sh coremark.elf --ways 1,2 --out /tmp/cmp
# ======================================================================================================================
set -euo pipefail
TOP="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '/^# INPUTS/,/^# OUTPUTS/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
[ $# -ge 1 ] || usage
ELF="$1"; shift
WAYS="1,2,3,4,5,6"; OUT="$TOP/results/$(date +%Y%m%d_%H%M%S)"; SHAPE=ours; SIM_OPT=(); CVA6_ARGS=""; XS_ARGS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --ways) WAYS="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    --cva6-shape) SHAPE="$2"; shift 2 ;;
    --sim) SIM_OPT=(--sim "$2"); shift 2 ;;
    --cva6-args) CVA6_ARGS="$2"; shift 2 ;;
    --xs-args) XS_ARGS="$2"; shift 2 ;;
    *) echo "ERROR: unknown option $1" >&2; usage ;;
  esac
done
[ -f "$ELF" ] || { echo "ERROR: ELF not found: $ELF" >&2; exit 1; }
ELF="$(cd "$(dirname "$ELF")" && pwd)/$(basename "$ELF")"
mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"
exec > >(tee -a "$OUT/run_all.log") 2>&1
has() { case ",$WAYS," in *",$1,"*) return 0 ;; *) return 1 ;; esac; }
echo "== same_binary_compare: $ELF, ways $WAYS -> $OUT ($(date))"
{ uname -sr; bash --version | head -1; perl -v | sed -n 2p; } | sed 's/^/   /'

# ---- 1. binary ----
ALLOW=(); { has 1 || has 2; } || ALLOW=(--allow-rvc)
perl "$TOP/common/elf_tool.pl" check "$ELF" "${ALLOW[@]}" | tee "$OUT/elf_check.txt" || { echo "ERROR: the ELF cannot be used (see above)"; exit 1; }
bash "$TOP/common/hash_binary.sh" "$ELF" "$OUT/elf_sha256.txt"
cp "$ELF" "$OUT/program.elf"

# ---- 2. trace for ways 1 / 2 / 5 ----
FAILED=()
if has 1 || has 2 || has 5; then
  # shellcheck disable=SC1091
  ( . "$TOP/1_cache_v8_pf_off/config/replay.conf"
    RAM_BASE_HEX="$RAM_BASE_HEX" RAM_BYTES="$RAM_BYTES" MARK_HEX="$MARK_HEX" \
      bash "$TOP/common/spike_trace.sh" "$ELF" "$OUT/trace" "$TOP/1_cache_v8_pf_off/src/tools" ) > "$OUT/trace_step.log" 2>&1 \
    && echo "trace: $(grep -E '^(spike_instr|trace_loads|trace_stores|trace_status)=' "$OUT/trace/trace_summary.txt" | tr '\n' ' ')" \
    || { tail -15 "$OUT/trace_step.log"; echo "ERROR: Spike trace failed: ways 1 / 2 skipped"; FAILED+=(trace); }
fi

# ---- 3. the ways ----
run_way() {   # <name> <command...>
  local name="$1"; shift
  echo "-- $name"
  if "$@" > "$OUT/$name.console.txt" 2>&1; then echo "   $(cat "$OUT/$name/verdict.txt" 2>/dev/null)"
  else echo "   $(cat "$OUT/$name/verdict.txt" 2>/dev/null || tail -3 "$OUT/$name.console.txt")"; FAILED+=("$name"); fi
}
TRACE_OK=0; [ -f "$OUT/trace/trace_summary.txt" ] && grep -q '^trace_status=OK' "$OUT/trace/trace_summary.txt" && TRACE_OK=1
if has 1 && [ "$TRACE_OK" = 1 ]; then run_way 1_cache_v8_pf_off bash "$TOP/1_cache_v8_pf_off/run.sh" "$ELF" --out "$OUT/1_cache_v8_pf_off" --trace "$OUT/trace" "${SIM_OPT[@]}"; fi
if has 2 && [ "$TRACE_OK" = 1 ]; then run_way 2_cache_v8_pf_on bash "$TOP/2_cache_v8_pf_on/run.sh" "$ELF" --out "$OUT/2_cache_v8_pf_on" --trace "$OUT/trace" "${SIM_OPT[@]}"; fi
if has 3; then
  # shellcheck disable=SC2086
  case "$SHAPE" in
    ours|both) run_way 3_cva6 bash "$TOP/3_cva6/run.sh" "$ELF" --out "$OUT/3_cva6" --shape ours $CVA6_ARGS ;;&
    published|both) run_way 3_cva6_published bash "$TOP/3_cva6/run.sh" "$ELF" --out "$OUT/3_cva6_published" --shape published $CVA6_ARGS ;;
  esac
fi
if has 4; then
  REF=(); [ "$TRACE_OK" = 1 ] && REF=(--ref "$OUT/trace/trace_summary.txt")
  # shellcheck disable=SC2086
  run_way 4_xiangshan bash "$TOP/4_xiangshan/run.sh" "$ELF" --out "$OUT/4_xiangshan" "${REF[@]}" $XS_ARGS
fi
if has 5 && [ "$TRACE_OK" = 1 ]; then
  # the same Spike trace as ways 1 / 2, as a trace_tb ACCESS + MEM pair (END marker line removed, MEM file from the ELF)
  sed '$ { /^S [0-9a-f]* 3 0000000000000003 0 1 1$/d }' "$OUT/trace/trace.txt" > "$OUT/trace/access.txt"
  perl "$TOP/../trace_tb/tools/elf2mem.pl" "$ELF" "$OUT/trace/mem.txt" > "$OUT/trace/mem_summary.txt"
  run_way 5_hpdcache bash "$TOP/5_hpdcache/run.sh" "$OUT/trace/access.txt" "$OUT/trace/mem.txt" --out "$OUT/5_hpdcache" \
      --elf "$ELF" --trace-summary "$OUT/trace/trace_summary.txt"
fi
if has 6; then
  run_way 6_xuantie_c910 bash "$TOP/6_xuantie_c910/run.sh" "$ELF" --out "$OUT/6_xuantie_c910"
fi

# ---- 4. table ----
echo "-- comparison"
perl "$TOP/common/collect.pl" "$OUT" > /dev/null && echo "   $OUT/comparison.md, comparison.csv" \
  || { echo "   collector: the ways did not run the same image, or no results (see comparison.md)"; FAILED+=(collect); }
grep -E '^\*\*(Same|DIFFERENT|Golden)' "$OUT/comparison.md" 2>/dev/null | sed 's/^/   /' || true
if [ ${#FAILED[@]} -gt 0 ]; then echo "== done, FAILED: ${FAILED[*]}"; exit 1; fi
echo "== done, all chosen ways passed"
