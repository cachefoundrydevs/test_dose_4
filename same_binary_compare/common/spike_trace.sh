#!/usr/bin/env bash
# ======================================================================================================================
# spike_trace.sh - run the ELF on Spike, make the load / store trace and the memory image for the cache replay (ways 1, 2)
# ======================================================================================================================
# PURPOSE  Same steps as the test_dose_4 workflow cva6_binary_trace.yml (job "trace"), plus safety checks:
#            1. spike --isa=rv64imafdc_zicsr_zifencei -m0x80000000:0x10000000 --log-commits  (stops on tohost)
#            2. spike2trace.pl: one line per committed load / store (address, size, data, PC, cacheable, check)
#            3. checks: every commit-log line with a memory access became a trace line (a compressed, FP or atomic
#               access would be dropped by spike2trace.pl -> FAIL, never a silent gap); every cacheable access lies in
#               the RAM window the L2 line model preloads (else its data would come from elsewhere -> FAIL)
#            4. END marker store (data 3 at MARK) appended: the hit monitor writes its report there (1 extra store)
#            5. ram_image.hex (image as 512-bit lines, bin2linehex.pl), rom_image.hex (one zero line, ROM unused)
#          The log is cut after the program's first store to tohost (Spike polls tohost only every few thousand
#          instructions and keeps logging the final loop; the cores stop at the store): cut_stats.txt records it.
#          Committed-instruction count = commit-log lines from the program (PC >= 0x10000, Spike's boot ROM left out)
#          up to and including that store.
# INPUTS   $1 ELF, $2 output folder, $3 tools folder (with spike2trace.pl and bin2linehex.pl; a way's src/tools)
#          env: SPIKE (spike binary; default: spike on PATH), RAM_BASE_HEX (80000000), RAM_BYTES (1048576),
#               MARK_HEX (800fffc0), SPIKE_TIMEOUT (900 s), SPIKE_MEM (-m0x80000000:0x10000000: Spike memory map),
#               SPIKE_PC (empty: start at the ELF entry; e.g. 0x10000 for a ROM build)
# OUTPUTS  <out>/trace.txt, ram_image.hex, rom_image.hex, image.bin, trace_summary.txt (key=value), elf_sha256.txt,
#          spike_console.txt, spike_log_head.txt, spike_log_tail.txt  (spike.log itself is deleted: ~100 MB)
# EXAMPLE  SPIKE=$HOME/spike/bin/spike bash common/spike_trace.sh coremark.elf out/trace 1_cache_v8_pf_off/src/tools
# ======================================================================================================================
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ELF="${1:?usage: spike_trace.sh <elf> <out dir> <tools dir>}"
OUT="${2:?usage: spike_trace.sh <elf> <out dir> <tools dir>}"
TOOLS="${3:?usage: spike_trace.sh <elf> <out dir> <tools dir>}"
SPIKE="${SPIKE:-spike}"
RAM_BASE_HEX="${RAM_BASE_HEX:-80000000}"
RAM_BYTES="${RAM_BYTES:-1048576}"
MARK_HEX="${MARK_HEX:-800fffc0}"
SPIKE_TIMEOUT="${SPIKE_TIMEOUT:-900}"
[ -f "$ELF" ] || { echo "ERROR: ELF not found: $ELF" >&2; exit 1; }
for F in spike2trace.pl bin2linehex.pl; do [ -f "$TOOLS/$F" ] || { echo "ERROR: $TOOLS/$F missing" >&2; exit 1; }; done
TOOLS="$(cd "$TOOLS" && pwd)"                              # absolute: the script works inside $OUT below (a relative tools path broke the 2026-12-16 CI run)
command -v "$SPIKE" >/dev/null || { echo "ERROR: Spike not found ('$SPIKE'). Build it: bash $HERE/install_spike.sh, then SPIKE=<prefix>/bin/spike" >&2; exit 1; }
mkdir -p "$OUT"
ELF_ABS="$(cd "$(dirname "$ELF")" && pwd)/$(basename "$ELF")"
cd "$OUT"

perl "$HERE/elf_tool.pl" check "$ELF_ABS" --ram-base "$RAM_BASE_HEX" --ram-bytes "$RAM_BYTES" | tee elf_check.txt
bash "$HERE/hash_binary.sh" "$ELF_ABS" elf_sha256.txt > /dev/null
perl "$HERE/elf_tool.pl" image "$ELF_ABS" image.bin --ram-base "$RAM_BASE_HEX"

echo "spike: $(command -v "$SPIKE"), commit $(cat "$(dirname "$(command -v "$SPIKE")")/../spike_commit.txt" 2>/dev/null || echo unknown)" | tee spike_console.txt
set +e
timeout "$SPIKE_TIMEOUT" "$SPIKE" --isa=rv64imafdc_zicsr_zifencei ${SPIKE_MEM:--m0x80000000:0x10000000} ${SPIKE_PC:+--pc=$SPIKE_PC} --log-commits --log=spike.log \
    "$ELF_ABS" >> spike_console.txt 2>&1
RC=$?
set -e
echo "spike exit code $RC" | tee -a spike_console.txt
[ "$RC" -eq 124 ] && { echo "ERROR: Spike timed out after $SPIKE_TIMEOUT s (program does not reach tohost?)" >&2; exit 1; }
head -5 spike.log > spike_log_head.txt; tail -5 spike.log > spike_log_tail.txt

# cut the log after the program's tohost store: Spike polls tohost only every few thousand instructions and logs the
# final loop meanwhile; the cores (CVA6 commit counter) stop at that store. Counts and trace then end at the same point.
TOHOST_HEX="$(perl "$HERE/elf_tool.pl" symbol "$ELF_ABS" tohost)"
export TOHOST_HEX
perl -ne 'BEGIN { $t = hex $ENV{TOHOST_HEX}; }
    if (!$done) {
        print;
        $done = 1 if /^core\s+\d+:\s+\d+\s+0x([0-9a-f]+)\s+\(0x([0-9a-f]+)\).*\bmem 0x([0-9a-f]+) 0x/
                     && hex($1) >= 0x10000 && (hex($2) & 0x7f) == 0x23 && hex($3) == $t;
        next;
    }
    $after++ if /^core\s+\d+:\s+\d+\s+0x/;
    END { open(my $o, ">", "cut_stats.txt") or die;
          printf $o "tohost=0x%x\ntohost_store_found=%d\nspike_instr_after_tohost=%d\n", $t, $done ? 1 : 0, $after // 0; }' \
    spike.log > spike_prog.log
mv spike_prog.log spike.log
perl "$TOOLS/spike2trace.pl" spike.log trace.txt | tee trace_tool.txt
# commit-log statistics, independent of spike2trace.pl: instructions and memory-access lines of the program
perl -ne 'next unless /^core\s+\d+:\s+\d+\s+0x([0-9a-f]+)\s+\(0x[0-9a-f]+\)(.*)$/; next if hex($1) < 0x10000;
          $i++; $m++ if $2 =~ /\bmem 0x/;
          END { printf "spike_instr=%d\nspike_mem_lines=%d\n", $i // 0, $m // 0 }' spike.log > spike_stats.txt
rm -f spike.log
perl -ane '$l++ if $F[0] eq "L"; $s++ if $F[0] eq "S"; $nc++ unless $F[5]; $u++ if $F[0] eq "L" && !$F[6];
           if ($F[5]) { $l64{int(hex($F[1]) / 64)} = 1; $l16{int(hex($F[1]) / 16)} = 1; }
           END { printf "trace_loads=%d\ntrace_stores=%d\ntrace_noncacheable=%d\ntrace_loads_unchecked=%d\ndistinct_lines=%d\ndistinct_lines_16=%d\n",
                 $l // 0, $s // 0, $nc // 0, $u // 0, scalar keys %l64, scalar keys %l16 }' trace.txt > trace_stats.txt
# every cacheable access must be inside the preloaded RAM window
export RAM_BASE_HEX RAM_BYTES
perl -ane 'next unless $F[5]; $a = hex $F[1]; $lo = $a if !defined $lo || $a < $lo; $hi = $a if !defined $hi || $a > $hi;
           $o = $a - hex($ENV{RAM_BASE_HEX}); $bad++ if $o < 0 || $o >= $ENV{RAM_BYTES};
           END { printf "cacheable_lo=0x%x\ncacheable_hi=0x%x\noutside_ram_window=%d\n", $lo // 0, $hi // 0, $bad // 0 }' \
    trace.txt > window_stats.txt
cat spike_stats.txt trace_stats.txt window_stats.txt cut_stats.txt > trace_summary.txt
echo "spike_exit_code=$RC" >> trace_summary.txt
perl "$TOOLS/bin2linehex.pl" image.bin ram_image.hex | tee -a trace_tool.txt
printf '%0128d\n' 0 > rom_image.hex
echo "S $MARK_HEX 3 0000000000000003 0 1 1" >> trace.txt          # END marker for the hit monitor report

# ---- verdict of the trace step ----
. ./trace_summary.txt 2>/dev/null || true
ERR=""
[ "$((trace_loads + trace_stores))" -eq "$spike_mem_lines" ] || ERR="$ERR; $spike_mem_lines memory-access lines in the Spike log but $((trace_loads + trace_stores)) in the trace (compressed / FP / atomic access?)"
[ "$outside_ram_window" -eq 0 ] || ERR="$ERR; $outside_ram_window cacheable accesses outside the RAM window 0x$RAM_BASE_HEX + $RAM_BYTES"
[ "$trace_loads_unchecked" -eq 0 ] || echo "note: $trace_loads_unchecked loads to x0 cannot be checked (value unknown)"
[ "$RC" -eq 0 ] || ERR="$ERR; Spike exit code $RC (tohost != 0: the program reports a failure)"
if [ -n "$ERR" ]; then echo "trace_status=FAIL${ERR}" | tee -a trace_summary.txt; exit 1; fi
echo "trace_status=OK" | tee -a trace_summary.txt
cat trace_summary.txt
