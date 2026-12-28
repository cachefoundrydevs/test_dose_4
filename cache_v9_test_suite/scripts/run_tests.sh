#!/usr/bin/env bash
set -uo pipefail
export HERE=$(cd "$(dirname "$0")/.." && pwd); cd "$HERE" || exit 1
export MARKERS='L1D.*ERROR|TEST FAILED|FATAL_ERROR|Fatal:|%Error'
die() { echo "run_tests.sh: $*" >&2; exit 2; }

LIST_ONLY=0; LINES=""
[ $# -gt 0 ] || { sed -n '2,29p' scripts/run_tests.sh; exit 2; }
add_list() { [ -f "$1" ] || die "no list $1"; LINES+=$(tr -d '\r' < "$1" | sed 's/#.*//; s/[[:space:]]*$//' | grep -v '^$')$'\n'; }
AIMS=(); for a in [0-9][0-9]_*/tests.txt; do AIMS+=("${a%/tests.txt}"); done
add_aim() {
    local aim; for aim in "${AIMS[@]}"; do if [ "$aim" = "${1%/}" ] || [ "${aim#??_}" = "$1" ]; then add_list "$aim/tests.txt"; return; fi; done
    die "unknown argument '$1' (all, a folder: ${AIMS[*]}, a list .txt, or a test line tb_...)"
}
write_list() {
    { echo "# tests_all.txt: every test of this folder in one list. Made by 'bash scripts/run_tests.sh --write-list' from the tests.txt of the aim"
      echo "# folders: change a test there, not here."; local aim; for aim in "${AIMS[@]}"; do echo; cat "$aim/tests.txt"; done; } > sim/tests_all.txt
    echo "sim/tests_all.txt: $(sed 's/#.*//' sim/tests_all.txt | grep -c '[^[:space:]]') tests from ${#AIMS[@]} folders"
}
for a in "$@"; do
    case "$a" in
        --list) LIST_ONLY=1;;
        --write-list) write_list; exit 0;;
        all)    for d in "${AIMS[@]}"; do add_list "$d/tests.txt"; done;;
        *.txt)  add_list "$a";;
        tb_*)   LINES+=$a$'\n';;
        *)      add_aim "$a";;
    esac
done
[ -n "${VIVADO_SETTINGS:-}" ] && ! command -v xvlog >/dev/null 2>&1 && source "$VIVADO_SETTINGS"
verilator_ok() { command -v verilator >/dev/null 2>&1 && verilator --version | awk '{ split($2, v, "."); exit !(v[1] > 5 || (v[1] == 5 && v[2] + 0 >= 36)) }'; }
if [ -z "${SIM:-}" ]; then
    if command -v xvlog >/dev/null 2>&1; then SIM=xsim; elif verilator_ok; then SIM=verilator; else SIM=icarus; fi
fi
if [ "$LIST_ONLY" = 0 ]; then case "$SIM" in
    xsim)      command -v xvlog >/dev/null 2>&1 || die "xvlog not found: set VIVADO_SETTINGS=/path/to/settings64.sh";;
    verilator) verilator_ok || die "Verilator 5.036 or newer is needed (5.020 drives the request pins of these benches wrongly)";;
    icarus)    command -v iverilog >/dev/null 2>&1 || die "iverilog not found";;
    *)         die "SIM must be xsim, icarus or verilator";;
esac; fi
export SIM
export RTL=$(cd "${RTL:-$HERE/../../cache_v9_timing_opt/rtl}" 2>/dev/null && pwd); [ -f "$RTL/files.f" ] || die "no files.f in the RTL folder (set RTL=...)"
CPUS=$(nproc 2>/dev/null || echo 4); [ "$SIM" = xsim ] && [ "$CPUS" -gt 16 ] && CPUS=16
export TRACES=${TRACES:-$HERE/13_programs/traces}
JOBS=${JOBS:-$CPUS}; export RUNS=${RUNS:-1} TIMEOUT=${TIMEOUT:-14400} KEEP=${KEEP:-0}
export FAST_ECC=${FAST_ECC:-$([ "$SIM" = xsim ] && echo 0 || echo 1)}
OUT=${OUT:-sim_out_$SIM}

W=$(mktemp -d); trap 'rm -rf "$W"' EXIT; export W
printf '%s' "$LINES" | awk '!seen[$0]++' > "$W/lines"
awk -v w="$W" '{ key = $1; plus = ""
       for (i = 2; i <= NF; i++) if ($i == "-d") key = key " -d " $(++i); else plus = plus " " $i
       if (!(key in no)) { no[key] = ++n; print n "\t" key > (w "/builds") }
       print key "\t" plus > (w "/runs." no[key]) }' "$W/lines"
export TOTAL=$(wc -l < "$W/lines"); BUILDS=$(wc -l < "$W/builds" 2>/dev/null || echo 0)
echo "$TOTAL tests in $BUILDS builds; simulator $SIM, RTL $RTL, FAST_ECC=$FAST_ECC, $JOBS builds x $RUNS runs at the same time"
[ "$TOTAL" -gt 0 ] || die "no test line"
export MAKE_JOBS=$(( BUILDS < JOBS ? (CPUS + BUILDS - 1) / BUILDS : (CPUS + JOBS - 1) / JOBS ))
[ "$LIST_ONLY" = 1 ] && exit 0
mkdir -p "$OUT"; export OUT=$(cd "$OUT" && pwd); : > "$OUT/results.tsv"; export T0=$(date +%s)

INC=("$RTL/include" "$HERE/common/tb" "$HERE/common/batch_bench"); FILES=()
while read -r f; do
    f=${f%%//*}; f=$(echo "$f" | tr -d '\r[:space:]'); case "$f" in rtl/*.v) ;; *) continue;; esac
    p=$RTL/${f#rtl/}; [ -f "$p" ] || die "missing $p"
    if [ "$FAST_ECC" = 1 ] && [ -f "common/models/fast_ecc/$(basename "$p")" ]; then p=$HERE/common/models/fast_ecc/$(basename "$p"); fi
    FILES+=("$p")
done < "$RTL/files.f"
while read -r f; do case "$f" in ''|'#'*|-i*) ;; *) [ -f "$f" ] || die "missing $f"; FILES+=("$HERE/$f");; esac; done < <(tr -d '\r' < common/filelists/test_side.f)
export INC_ALL="${INC[*]}" FILES_ALL="${FILES[*]}"

for f in "$HERE"/[0-9][0-9]_*/cases/set?/*.tc; do d=$(basename "$(dirname "$f")"); mkdir -p "$OUT/.testcases/$d"; ln -sfn "$f" "$OUT/.testcases/$d/"; done

name_of() { echo "$1$2" | sed 's/ -d / /g; s/[ =+/]\{1,\}/_/g' | cut -c1-180; }
record() {
    printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >> "$OUT/results.tsv"
    local k; k=$(wc -l < "$OUT/results.tsv"); printf '[%s/%s] %s %s (%s s) %s  | elapsed %s min\n' "$k" "$TOTAL" "$1" "$3" "$2" "$4" $(( ($(date +%s) - T0) / 60 ))
}
build() {
    local key=$1 b=$2 tb src defs=() d inc=() f extra=()
    set -- $key; tb=$1; shift; while [ $# -gt 0 ]; do defs+=("$2"); shift 2; done
    src=$(ls "$HERE"/[0-9][0-9]_*/"$tb".v "$HERE"/[0-9][0-9]_*/"$tb".sv "$HERE/common/batch_bench/$tb.v" 2>/dev/null | head -1); [ -n "$src" ] || { echo "no testbench $tb" > "$b/build.log"; return 1; }
    if [ -f "$HERE/common/filelists/extra_$tb.f" ]; then
        while read -r f; do case "$f" in ''|'#'*) ;; '${CACHE}'*) extra+=("$(dirname "$RTL")${f#??CACHE?}");; *) extra+=("$HERE/$f");; esac; done < <(tr -d '\r' < "$HERE/common/filelists/extra_$tb.f")
        for f in "${extra[@]}"; do [ -f "$f" ] || { echo "error: missing file $f" > "$b/build.log"; return 1; }; done
    fi
    case "$SIM" in
    xsim)
        for d in $INC_ALL; do inc+=(-i "$d"); done; for d in "${defs[@]}"; do inc+=(-d "$d"); done
        ( cd "$b" && xvlog "${inc[@]}" $FILES_ALL "${extra[@]}" && xvlog $([ "${src##*.}" = sv ] && echo -sv) "${inc[@]}" "$src" && xelab -debug off -s snap -timescale 1ns/1ps "$tb" ) > "$b/build.log" 2>&1;;
    icarus)
        iverilog -g2012 $(printf -- '-I%s ' $INC_ALL) "${defs[@]/#/-D}" -s "$tb" -o "$b/sim" $FILES_ALL "${extra[@]}" "$src" > "$b/build.log" 2>&1;;
    verilator)
        local opt=-O0 ops=0; [[ "$key" =~ NOPS=([0-9]+)( |$) ]] && ops=${BASH_REMATCH[1]}
        case "$tb" in tb_ports*|tb_l1d_random|tb_l1d_coh|tb_l1d_soc) [ "$ops" = 0 ] && opt=-O1;; tb_trace*|tb_*stress|tb_l1d_mmio*) opt=-O1;; esac
        local jobs=$MAKE_JOBS; [ "$tb" = tb_v7_batch ] && [ "$jobs" -gt 2 ] && jobs=2
        case "$tb" in tb_s0_*) ;; *) [ "$ops" -ge 2000 ] && opt=-O1;; esac; case "$tb" in tb_s0_stress) opt=-O0;; esac
        verilator --cc --exe --main --timing -O3 -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD --timescale 1ns/1ps $(printf -- '-I%s ' $INC_ALL) "${defs[@]/#/-D}" \
            --top-module "$tb" -Mdir "$b/obj" -o "$b/sim" --output-split 20000 $FILES_ALL "${extra[@]}" "$src" > "$b/build.log" 2>&1 \
        && { [ "$tb" != tb_v7_batch ] || make -s -C "$b/obj" -f "V$tb.mk" OPT_FAST=$opt OPT_SLOW=-O0 OPT_GLOBAL=$opt "V${tb}___024root__0.o" >> "$b/build.log" 2>&1; } \
        && make -s -j "$jobs" -C "$b/obj" -f "V$tb.mk" OPT_FAST=$opt OPT_SLOW=-O0 OPT_GLOBAL=$opt >> "$b/build.log" 2>&1 && rm -rf "$b/obj";;
    esac
}
run_one() {
    local b=$1 key=${2%%$'\t'*} plus=${2#*$'\t'} r s rc why=ok verdict=PASS p args=()
    r=$OUT/$(name_of "$key" "$plus"); mkdir -p "$r"; ln -sfn "$OUT/.testcases" "$r/testcases"; ln -sfn "$TRACES" "$r/traces"; s=$(date +%s)
    case "$SIM" in
    xsim)      for p in $plus; do args+=(-testplusarg "${p#+}"); done; ln -sfn "$b/xsim.dir" "$r/xsim.dir"
               ( cd "$r" && timeout "$TIMEOUT" xsim snap -runall "${args[@]}" ) > "$r/run.log" 2>&1; rc=$?; rm -f "$r/xsim.dir";;
    icarus)    ( cd "$r" && timeout "$TIMEOUT" vvp -n "$b/sim" $plus ) > "$r/run.log" 2>&1; rc=$?;;
    verilator) ( cd "$r" && timeout "$TIMEOUT" "$b/sim" $plus ) > "$r/run.log" 2>&1; rc=$?;;
    esac
    rm -f "$r/testcases" "$r/traces"
    if [ "$rc" = 124 ]; then verdict=FAIL; why="timeout after $TIMEOUT s"
    elif grep -qE "$MARKERS" "$r/run.log"; then verdict=FAIL; why="$(grep -m1 -E "$MARKERS" "$r/run.log" | tr '\t' ' ' | cut -c1-160)"
    elif ! grep -q "TEST PASSED" "$r/run.log"; then verdict=FAIL; why="no TEST PASSED (exit code $rc)"; fi
    record "$verdict" $(( $(date +%s) - s )) "$key$plus" "$why"
}
group() {
    local n=$1 key=$2 b="$OUT/.build_$1" line; rm -rf "$b"; mkdir -p "$b"
    if build "$key" "$b"; then tr '\n' '\0' < "$W/runs.$n" | xargs -0 -P "$RUNS" -I{} bash -c 'run_one "$@"' _ "$b" {}
    else
        while IFS= read -r line; do r=$OUT/$(name_of "$key" "${line#*$'\t'}"); mkdir -p "$r"; cp "$b/build.log" "$r/"; record FAIL 0 "$key${line#*$'\t'}" "build failed: $(grep -m1 -iE 'error' "$b/build.log" | tr '\t' ' ' | cut -c1-160)"; done < "$W/runs.$n"
    fi
    [ "$KEEP" = 1 ] || rm -rf "$b"
}
export -f name_of record build run_one group
tr '\t\n' '\0\0' < "$W/builds" | xargs -0 -n 2 -P "$JOBS" bash -c 'group "$1" "$2"' _
sort -o "$OUT/results.tsv" "$OUT/results.tsv"
P=$(grep -c '^PASS' "$OUT/results.tsv"); F=$(grep -c '^FAIL' "$OUT/results.tsv")
echo "================ RESULT: $P passed, $F failed, $TOTAL tests ($SIM, $(( ($(date +%s) - T0) / 60 )) min) ================"
grep '^FAIL' "$OUT/results.tsv"
echo "results: $OUT/results.tsv"
[ "$P" = "$TOTAL" ]
