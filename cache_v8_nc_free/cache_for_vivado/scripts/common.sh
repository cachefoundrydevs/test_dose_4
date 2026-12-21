#!/usr/bin/env bash
# common.sh: functions shared by run_vivado_sim.sh and run_icarus_sim.sh (sourced, not run by hand).
# cache_v8_NC_unsupport/cache_for_vivado: copied from cache_v7_freeze/cache_for_vivado/scripts (itself from cache_v6/cache_for_vivado,
# same behaviour), 2026-12-21. The file list holds ../rtl (the NC-free cache, read in place), ../../cache_v8/{dummy_l2,wrapper}
# and ../wrapper, ../L2_port_arbiter paths; the failure dump copies them too (tar strips the leading ../ in the archive).
#
#   parse_test_line "<line>"  sets T (test module), NAME (unique folder name), DARGS_X (xvlog form: -d A=B), DARGS_I (iverilog form: -DA=B), SRC (tb file)
#   judge_run DIR             sets VERDICT=PASS|FAIL and WHY from run.log: PASS needs "TEST PASSED" and no failure marker
#   dump_failure DIR LINE     writes DIR/debug/ with EVERYTHING needed to debug a failed test (see README.md, section "Failure dump")

# ---- the pass / fail rule (same as scripts/ci_check.sh of cache_v6, plus the extra markers below) ----
#   PASS = run.log has "TEST PASSED" AND no line with  L1D ... ERROR  (the RTL's own checks, as in scripts/ci_check.sh)  AND no  TEST FAILED / FATAL_ERROR / Fatal:  line.
FAIL_MARKERS='L1D.*ERROR|TEST FAILED|FATAL_ERROR|Fatal:'

parse_test_line() {
    local line="$1"
    set -- $(echo "$line" | tr -d '"')
    T=$1; shift
    NAME=$T; DARGS_X=""; DARGS_I=""
    while [ $# -gt 0 ]; do
        if [ "$1" = "-d" ]; then
            DARGS_X="$DARGS_X -d $2"; DARGS_I="$DARGS_I -D$2"; NAME="${NAME}_$(echo "$2" | tr '=' '_')"; shift 2
        else shift; fi
    done
    SRC=tb/tests/$T.v; [ -f "$SRC" ] || SRC=tb/tests/$T.sv
}

judge_run() {
    local dir="$1"
    VERDICT=FAIL; WHY="no TEST PASSED"
    if [ ! -s "$dir/run.log" ]; then WHY="run.log is empty (the test printed nothing: hang, crash or killed by the timeout)"; return; fi
    if grep -qE "$FAIL_MARKERS" "$dir/run.log"; then WHY="failure marker: $(grep -m1 -E "$FAIL_MARKERS" "$dir/run.log" | cut -c1-160)"; return; fi
    if grep -q "TEST PASSED" "$dir/run.log"; then VERDICT=PASS; WHY="ok"; fi
}

# ---- the failure dump ----
# dump_failure DIR "<test line>" : DIR is the test's folder (holds compile.log, elab.log, run.log, result.txt, sim.f = the file list used)
dump_failure() {
    local dir="$1" line="$2" d="$1/debug"
    mkdir -p "$d/sources"
    parse_test_line "$line"
    echo "$line" > "$d/test_line.txt"
    cp "$dir/result.txt" "$d/" 2>/dev/null
    # 1. the logs, complete (compressed) and the readable parts
    for f in compile elab run; do
        [ -f "$dir/$f.log" ] && { gzip -c "$dir/$f.log" > "$d/$f.log.gz"; }
    done
    [ -f "$dir/compile.log" ] && head -300 "$dir/compile.log" > "$d/compile_head300.log"
    [ -f "$dir/elab.log" ]    && head -300 "$dir/elab.log"    > "$d/elab_head300.log"
    if [ -f "$dir/run.log" ]; then
        head -600 "$dir/run.log" > "$d/run_head600.log"
        tail -400 "$dir/run.log" > "$d/run_tail400.log"
        # 2. the first error with its surroundings, and every error line (max 500)
        local n; n=$(grep -nE "$FAIL_MARKERS|ERROR|mismatch|MISMATCH" "$dir/run.log" | head -1 | cut -d: -f1)
        if [ -n "$n" ]; then
            { echo "first error line number: $n of $(wc -l < "$dir/run.log")"; echo "-------- 40 lines before, the line, 15 after --------"
              sed -n "$(( n > 40 ? n-40 : 1 )),$(( n+15 ))p" "$dir/run.log"; } > "$d/first_error.txt"
        else
            echo "no error line in run.log (see result.txt: $(cat "$dir/result.txt" 2>/dev/null))" > "$d/first_error.txt"
        fi
        grep -nE "$FAIL_MARKERS|ERROR|mismatch|MISMATCH|WARNING" "$dir/run.log" | head -500 > "$d/errors_all.txt"
        # 3. what the test itself reported (coverage / check lines) and the last simulation time seen
        grep -hE "COVER|CHECK|RESULT|TEST " "$dir/run.log" | tail -80 > "$d/test_report_lines.txt"
        grep -oE '\[[ 0-9]+\]' "$dir/run.log" | tail -1 > "$d/last_time_seen.txt"
    else
        echo "no run.log: the test did not get to the run step (see compile / elab logs)" > "$d/first_error.txt"
    fi
    # 4. the exact sources of this run: file list, every file in it, the test bench file, the shared headers
    cp "$dir/sim.f" "$d/files_sim.f" 2>/dev/null
    local files=""
    while read -r l; do case "$l" in ""|"#"*|-i*) continue;; *) files="$files $l";; esac; done < "$dir/sim.f"
    ( cd "$HERE" && tar -czf "$d/sources.tgz" $files $SRC tb/common "$(dirname "$(sed -n 's/^-i //p' "$dir/sim.f" | head -1)")/include" 2>/dev/null )
    cp "$HERE/$SRC" "$d/sources/" 2>/dev/null
    # 5. environment and a repro script
    {
        echo "date:        $(date '+%Y-%m-%d %H:%M:%S')"; echo "host:        $(hostname 2>/dev/null)"
        echo "git commit:  $(cd "$HERE" && git rev-parse --short HEAD 2>/dev/null)  (dirty files: $(cd "$HERE" && git status --short . 2>/dev/null | wc -l))"
        echo "simulator:   ${SIM_NAME:-?}"; echo "rtl set:     ${RTL_SET:-?}"; echo "test line:   $line"
        echo "timeout:     ${TIMEOUT:-?} s"
        command -v xvlog >/dev/null 2>&1 && xvlog --version 2>&1 | head -3
        command -v iverilog >/dev/null 2>&1 && iverilog -V 2>&1 | head -1
        echo "checksums of the key RTL files:"; ( cd "$HERE" && cksum $(sed -n 's/^\(\.\.\/rtl[a-z_]*\/bank\/s0\/l1d_bank_s0\.v\|\.\.\/rtl[a-z_]*\/bank\/l1d_bank\.v\|\.\.\/rtl[a-z_]*\/front\/l1d_resp_merge\.v\|\.\.\/rtl[a-z_]*\/include\/l1d_defines\.vh\)$/\1/p' "$dir/sim.f") 2>/dev/null )
    } > "$d/env.txt" 2>&1
    cat > "$d/repro.sh" <<REPRO
#!/usr/bin/env bash
# repro.sh: run this failed test again with waveform dump (generated by dump_failure).  Usage: bash repro.sh
cd "$HERE" || exit 1
bash scripts/rerun_debug.sh ${RTL_SET:-ncf} ${SIM_NAME:-xsim} "$line"
REPRO
    echo "dump written: $d"
}
