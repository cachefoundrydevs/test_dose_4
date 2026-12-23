#!/usr/bin/env bash
# run_one.sh NAME RTL "TEST LINE" [PROBE.v]: one whole-cache test in Icarus with the full run.log kept.
#   RTL = new (cache_v9/rtl) or old (cache_v8_nc_free/rtl). The test side is cache_v8_nc_free/cache_for_vivado, unchanged.
#   PROBE.v = an extra top module of this folder that prints signals by hierarchical name; the test itself is not touched.
# Output: /tmp/out/NAME/{run.log.gz,run_head.log,run_tail.log,errors.txt,compile.log,result.txt}
set -u
name=$1 rtl=$2 line=$3 probe=${4:-}
root=$(cd "$(dirname "$0")/.." && pwd)
S=$root/cache_v8_nc_free T=/tmp/tree/$rtl out=/tmp/out/$name
mkdir -p "$T" "$out"
if [ ! -d "$T/cache_for_vivado" ]; then
    cp -r "$S/cache_for_vivado" "$S/wrapper" "$S/L2_port_arbiter" "$T/"
    if [ "$rtl" = new ]; then
        cp -r "$root/cache_v9/rtl" "$T/rtl"; cp "$root/cache_v9/tb/tests/tb_vc_lookup_flags.v" "$T/cache_for_vivado/tb/tests/"
    else cp -r "$S/rtl" "$T/rtl"; fi
fi
cd "$T/cache_for_vivado" || exit 1
unset NCF; V8=$root/cache_v8 bash scripts/make_filelist.sh --out /tmp/$rtl.f || exit 1
inc=(); files=(); defs=(); tops=()
while read -r l; do case "$l" in ""|"#"*) ;; "-i "*) inc+=(-I "${l#-i }");; *) files+=("$l");; esac; done < /tmp/$rtl.f
set -- $(echo "$line" | tr -d '"\r'); tb=$1; shift
while [ $# -gt 0 ]; do [ "$1" = -d ] && { defs+=("-D$2"); shift; }; shift; done
bench=tb/tests/$tb.v; [ -f "$bench" ] || bench=tb/tests/$tb.sv
tops=(-s "$tb"); [ -n "$probe" ] && { tops+=(-s "$(basename "$probe" .v)"); files+=("$root/failure_probe/$probe"); }
t0=$SECONDS
iverilog -g2012 "${inc[@]}" "${defs[@]}" "${tops[@]}" -o /tmp/$name.vvp "${files[@]}" "$bench" > "$out/compile.log" 2>&1 \
    || { echo "FAIL $name (compile)" | tee "$out/result.txt"; exit 0; }
t1=$SECONDS
timeout "${TIMEOUT:-9000}" vvp -n /tmp/$name.vvp > /tmp/$name.log 2>&1; rc=$?
v=FAIL; [ $rc = 0 ] && grep -q 'TEST PASSED' /tmp/$name.log && ! grep -qE 'L1D.*ERROR|TEST FAILED|FATAL_ERROR|Fatal:' /tmp/$name.log && v=PASS
echo "$v $name rtl=$rtl rc=$rc compile=$((t1-t0))s run=$((SECONDS-t1))s : $line : $(grep -E 'TEST (PASSED|FAILED)' /tmp/$name.log | tail -1)" | tee "$out/result.txt"
head -c 300000 /tmp/$name.log > "$out/run_head.log"; tail -c 100000 /tmp/$name.log > "$out/run_tail.log"
grep -nE 'ERROR|MISMATCH|TEST ' /tmp/$name.log | head -2000 > "$out/errors.txt"
gzip -c /tmp/$name.log > "$out/run.log.gz"
