#!/usr/bin/env bash
# run_hard.sh: the 204 hard cases (TC101 - TC304) in Icarus Verilog. Each bench is compiled ONCE and its cases run with +TC=n, which is
# much faster than one compile per line of sim/tests_hard.txt (elaboration takes about 3 minutes, a case mostly 1 - 5 minutes).
# Usage: bash scripts/run_hard.sh [BENCH ...] [-- FIRST LAST]      BENCH: evict snoop order lrsc amo vpu maint ecc buserr storm ports (default all)
# Environment: JOBS (default: CPUs), TIMEOUT seconds per case (default 7200), OUT (default sim_out_hard), DEFS (extra iverilog -D...), NCF, V8
set -uo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd); cd "$HERE" || exit 1
ALL="evict snoop order lrsc amo vpu maint ecc buserr storm ports"; B=""; FIRST=101; LAST=304
while [ $# -gt 0 ]; do case "$1" in --) FIRST=$2; LAST=$3; shift 3;; *) B="$B $1"; shift;; esac; done
B=${B:-$ALL}; export JOBS=${JOBS:-$(nproc)} TIMEOUT=${TIMEOUT:-7200} OUT=${OUT:-sim_out_hard}; DEFS=${DEFS:-}
mkdir -p "$OUT"; export OUT=$(cd "$OUT" && pwd)
bash scripts/make_filelist.sh --rtl ncf --out "$OUT/files_sim.f" > /dev/null || exit 1
A=""; while read -r l; do case "$l" in ""|"#"*) ;; -i*) d=${l#-i }; case "$d" in /*) ;; *) d=$HERE/$d;; esac; A="$A -I $d";; /*) A="$A $l";; *) A="$A $HERE/$l";; esac; done < "$OUT/files_sim.f"
export A DEFS HERE
comp() { iverilog -g2012 $DEFS $A -s tb_hard_$1 -o "$OUT/$1.vvp" "$HERE/tb/tests/tb_hard_$1.v" > "$OUT/$1.compile.log" 2>&1 || echo "FAIL tb_hard_$1 (compile)" | tee "$OUT/$1.res"; }
one() { local l="$OUT/TC$2.log" s=$(date +%s) v=FAIL w=""
    [ -s "$OUT/$1.vvp" ] || return 0
    timeout "$TIMEOUT" vvp -n "$OUT/$1.vvp" +TC=$2 > "$l" 2>&1; [ $? = 124 ] && w=" timeout"
    grep -q "TEST PASSED" "$l" && ! grep -qE "L1D.*ERROR|TEST FAILED|FATAL_ERROR|Fatal:" "$l" && v=PASS
    echo "$v tb_hard_$1 TC=$2 ($(( $(date +%s) - s )) s$w) $(grep -m1 -oE '=== TC[0-9]+: .* \(cycle' "$l" | sed 's/=== TC[0-9]*: //; s/ (cycle//')" | tee "$OUT/TC$2.res"; }
export -f comp one
echo $B | tr ' ' '\n' | xargs -P "$JOBS" -I{} bash -c 'comp {}'
n=101; for b in $ALL; do for k in $(seq 20); do case " $B " in *" $b "*) [ $n -ge $FIRST ] && [ $n -le $LAST ] && echo "$b $n";; esac; n=$((n+1)); done; done | xargs -P "$JOBS" -L1 bash -c 'one $0 $1'
rm -f "$OUT"/*.vvp; sort -t= -k2 -n "$OUT"/*.res > "$OUT/summary.txt"
echo "passed: $(grep -c '^PASS' "$OUT/summary.txt")  failed: $(grep -c '^FAIL' "$OUT/summary.txt")"
