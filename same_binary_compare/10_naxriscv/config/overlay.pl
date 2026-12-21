#!/usr/bin/perl
# ======================================================================================================================
# overlay.pl - way 10: exact-match edits to a WORK copy of NaxRiscv's Verilator testbench (src/test/cpp/naxriscv/src)
# ======================================================================================================================
# PURPOSE  The upstream testbench (main.cpp + memory.h at NaxRiscv 9f452d5) is used as it is, plus these edits. Every
#          anchor must match EXACTLY ONCE, otherwise nothing is written and the script fails (no silent half patch).
#            memory.h  1. fresh memory pages are filled with 0x00 instead of 0xFF. CVA6's crt.S never clears .bss (it
#                         relies on zeroed RAM, as CVA6's harness, Spike, Chipyard and way 6 give). The same Memory class
#                         backs the core AND the lock-step Spike, so both see the same zeros.
#            main.cpp  2. NS16550 LSR: a read of 0x1000_0014 returns 0x60 (THR empty). CVA6's CoreMark polls it before
#                         every character; upstream answers unknown peripheral addresses with a bus error (= a trap,
#                         then tohost_exit(1337)). THR = 0x1000_0000 is already the testbench's PUTC.
#                         NOT handled (CoreMark never calls init_uart): IER +4, FCR +8 (= PUT_HEX here), LCR +0xC,
#                         MCR +0x10 (= the machine external interrupt control here!).
#                     2b. spikeStep(): minstret / instret reads are synchronised to the core's value, as upstream does
#                         for mcycle (CVA6's crt reads mcycle AND minstret around the benchmark)
#                      3. class SbcProbe (a SimElement) + global sbcProbe, inserted before parseArgFirst(): counts the
#                         committed instructions / loads / stores (decoded from the whitebox's instruction of each
#                         committed ROB entry), the D-cache refills / writebacks (the DataCachePlugin_mem_* bus the
#                         testbench serves, plus the probes of config/SameBinaryNax.scala), the peripheral accesses,
#                         and detects the END: after each lock-step Spike step, the first non-zero value of the ELF's
#                         tohost in Spike's memory (= the tohost store just committed). Counts are then snapshotted,
#                         DRAIN cycles more are simulated (the store leaves the store queue, its miss / refill is
#                         counted), then success(). Settings come from the environment (no getopt change):
#                           SBC_TOHOST (hex, required)  SBC_DRAIN_CYCLES (default 2000)  SBC_PROG_BASE / SBC_PROG_BYTES (hex)
#                      4. rtlInit(): the probe is added to simElements right after the whitebox
#                      5. commit loop: sbcProbe->onCommit(robId, pc) after the lock-step checks of each commit
#                      6. cleanup(): sbcProbe->report() prints the "SB key=value" lines (pass or fail)
# INPUTS   overlay.pl patch <dir>        dir = a work copy of src/test/cpp/naxriscv (edits src/main.cpp, src/memory.h)
#          overlay.pl check <dir> <tmp>  copies <dir>/src/{main.cpp,memory.h} to <tmp>/ and patches the copies (offline test)
# OUTPUTS  the patched files; stdout: one line per edit ("edit N: <file> ok"); exit 1 on any anchor problem
# EXAMPLE  perl config/overlay.pl check src/src/test/cpp/naxriscv /tmp/ov && diff -u src/src/test/cpp/naxriscv/src/main.cpp /tmp/ov/main.cpp
# ======================================================================================================================
use strict;
use warnings;
use File::Copy qw(copy);

my ($mode, $dir, $tmp) = @ARGV;
die "usage: perl overlay.pl patch <tb dir> | check <tb dir> <tmp dir>\n" unless defined $dir && ($mode // '') =~ /^(patch|check)$/;
my ($main, $memory) = ("$dir/src/main.cpp", "$dir/src/memory.h");
if ($mode eq 'check') {
    die "check needs a tmp dir\n" unless defined $tmp;
    mkdir $tmp unless -d $tmp;
    copy($main, "$tmp/main.cpp") or die "copy $main: $!\n";
    copy($memory, "$tmp/memory.h") or die "copy $memory: $!\n";
    ($main, $memory) = ("$tmp/main.cpp", "$tmp/memory.h");
}

sub slurp { my $f = shift; open(my $h, '<:raw', $f) or die "ERROR: cannot read $f: $!\n"; local $/; my $t = <$h>; close $h; $t =~ s/\r\n/\n/g; $t }
sub spew  { my ($f, $t) = @_; open(my $h, '>:raw', $f) or die "ERROR: cannot write $f: $!\n"; print $h $t; close $h; }
sub count { my ($text, $anchor) = @_; my ($n, $pos) = (0, 0); while (($pos = index($text, $anchor, $pos)) >= 0) { $n++; $pos += length $anchor; } $n }
my $edit = 0;
# replace (where = 'replace') or insert before / after the anchor; the anchor must occur exactly once
sub apply_edit {
    my ($textref, $file, $where, $anchor, $new) = @_;
    $edit++;
    my $n = count($$textref, $anchor);
    die "ERROR edit $edit ($file): anchor found $n times (must be 1):\n$anchor\n" unless $n == 1;
    my $pos = index($$textref, $anchor);
    if    ($where eq 'replace') { substr($$textref, $pos, length $anchor) = $new; }
    elsif ($where eq 'before')  { substr($$textref, $pos, 0) = $new; }
    elsif ($where eq 'after')   { substr($$textref, $pos + length($anchor), 0) = $new; }
    else { die "bad where $where\n"; }
    print "edit $edit: $file $where ok\n";
}

# ---------------------------------------------------------------------------------------------------------------- memory.h
my $mem = slurp($memory);
die "ERROR: $memory was already patched\n" if index($mem, 'same_binary_compare') >= 0;
apply_edit(\$mem, 'memory.h', 'replace',
"\t\t\t\tptr[i + 0] = 0xFF;\n\t\t\t\tptr[i + 1] = 0xFF;\n\t\t\t\tptr[i + 2] = 0xFF;\n\t\t\t\tptr[i + 3] = 0xFF;\n",
"\t\t\t\tptr[i + 0] = 0x00; // same_binary_compare: zeroed RAM (upstream 0xFF), see 10_naxriscv/config/overlay.pl\n" .
"\t\t\t\tptr[i + 1] = 0x00;\n\t\t\t\tptr[i + 2] = 0x00;\n\t\t\t\tptr[i + 3] = 0x00;\n");

# ---------------------------------------------------------------------------------------------------------------- main.cpp
my $cpp = slurp($main);
die "ERROR: $main was already patched\n" if index($cpp, 'same_binary_compare') >= 0;

# 2. NS16550 LSR in Soc::peripheralRead (CLINT_TIME read case is unique: "case CLINT_TIME:{")
apply_edit(\$cpp, 'main.cpp', 'before', "        case CLINT_TIME:{\n",
"        case BASE + 0x14: { u64 value = 0x60; memcpy(data, &value, length); } break; // same_binary_compare: NS16550 LSR = THR empty\n");

# 2b. lock-step: minstret / instret reads synchronised like upstream's mcycle (spikeStep). CVA6's crt (setStats) reads
#     mcycle AND minstret; upstream syncs only mcycle (it writes Spike's minstret, which also backs mcycle in Spike).
#     unlogged_write(x + 1): Spike's counter write subtracts the increment of the current instruction, so the read
#     returns the core's value and the counter continues from it. Not restored afterwards (the core's count is kept).
apply_edit(\$cpp, 'main.cpp', 'before', "        case CSR_MCYCLE:\n        case CSR_UCYCLE:\n",
"        case CSR_MINSTRET: // same_binary_compare: sync minstret / instret reads like mcycle\n" .
"        case CSR_INSTRET:\n" .
"            state->minstret->unlogged_write(robCtx.csrReadData+1);\n" .
"            break;\n");

# 3. the probe class, after every global it uses (wrap, whitebox, spike_enabled, main_time)
my $probe = <<'CPP';
// =====================================================================================================================
// same_binary_compare (way 10): measurement added to a WORK copy by 10_naxriscv/config/overlay.pl (upstream unchanged)
// =====================================================================================================================
// Counts per cycle (preCycle, before the rising edge, like the whitebox) and per commit (onCommit, after the lock-step
// checks). END = the first commit after which the ELF's tohost (SBC_TOHOST) is non-zero in Spike's memory; then
// SBC_DRAIN_CYCLES more cycles (counted from the later of that commit and the tohost store leaving the store queue,
// capped at 20 x drain), then success(). report() prints "SB key=value" lines from cleanup().
static u64 sbcEnvHex(const char *name, u64 fallback){ const char *v = getenv(name); return (v && *v) ? strtoull(v, NULL, 16) : fallback; }
static u64 sbcEnvDec(const char *name, u64 fallback){ const char *v = getenv(name); return (v && *v) ? strtoull(v, NULL, 10) : fallback; }

struct SbcDcacheCounts {
    u64 refillPush = 0, refillLoad = 0, refillStore = 0, writebackPush = 0;   // probes (SameBinaryProbePlugin)
    u64 memReadCmd = 0, memReadBeats = 0, memWriteBeats = 0;                   // the DataCachePlugin_mem bus (testbench side)
    u64 loadCmd = 0, loadRsp = 0, loadRedo = 0;                                // D-cache load port
    u64 storeCmd = 0, storeCmdIo = 0, storeCmdPrefetch = 0, storeCmdFlush = 0, storeRedo = 0;   // D-cache store port
    u64 ioRead = 0, ioWrite = 0, uartChars = 0;                                // LsuPlugin_peripheralBus
};

class SbcProbe : public SimElement{
public:
    VNaxRiscv *top;
    VNaxRiscv_NaxRiscv *nax;
    u64 tohostAddr, drainCycles, progBase, progBytes;
    bool tohostKnown;
    u64 cycles = 0, commitsTotal = 0, commitsOutside = 0;
    u64 instr = 0, loads = 0, stores = 0, amos = 0, fpLoads = 0, fpStores = 0, lr = 0, sc = 0;
    bool started = false; u64 programStartCycle = 0;
    bool ended = false; u64 endCycle = 0, tohostValue = 0; const char *endSource = "none";
    bool dutTohostSeen = false; u64 dutTohostCycle = 0, dutTohostData = 0, dutTohostMask = 0;
    u64 lastRefillCycle = 0, lastCommitCycle = 0;
    const char *stopReason = "none";
    SbcDcacheCounts dc, dcAtEnd;

    SbcProbe(VNaxRiscv *top, VNaxRiscv_NaxRiscv *nax) : top(top), nax(nax){
        tohostAddr  = sbcEnvHex("SBC_TOHOST", 0);
        tohostKnown = tohostAddr != 0;
        drainCycles = sbcEnvDec("SBC_DRAIN_CYCLES", 2000);
        progBase    = sbcEnvHex("SBC_PROG_BASE", 0x80000000ull);
        progBytes   = sbcEnvHex("SBC_PROG_BYTES", 0x10000000ull);
        if(!tohostKnown) printf("SBC WARNING: SBC_TOHOST not set, the run cannot end on tohost\n");
    }

    void markEnd(u64 value, const char *source){
        ended = true; endCycle = cycles; tohostValue = value; endSource = source; dcAtEnd = dc;
    }

    virtual void preCycle(){
        cycles += 1;
        if(nax->sbDcacheRefillPush){
            dc.refillPush += 1; lastRefillCycle = cycles;
            if(nax->sbDcacheRefillPushUnique) dc.refillStore += 1; else dc.refillLoad += 1;
        }
        if(nax->sbDcacheWritebackPush) dc.writebackPush += 1;
        if(top->DataCachePlugin_mem_read_cmd_valid && top->DataCachePlugin_mem_read_cmd_ready) dc.memReadCmd += 1;
        if(top->DataCachePlugin_mem_read_rsp_valid) dc.memReadBeats += 1;
        if(top->DataCachePlugin_mem_write_cmd_valid && top->DataCachePlugin_mem_write_cmd_ready) dc.memWriteBeats += 1;
        if(nax->sbDcacheLoadCmdFire) dc.loadCmd += 1;
        if(nax->sbDcacheLoadRspValid) dc.loadRsp += 1;
        if(nax->sbDcacheLoadRspRedo) dc.loadRedo += 1;
        if(nax->sbDcacheStoreCmdFire){
            dc.storeCmd += 1;
            if(nax->sbDcacheStoreCmdIo) dc.storeCmdIo += 1;
            if(nax->sbDcacheStoreCmdPrefetch) dc.storeCmdPrefetch += 1;
            if(nax->sbDcacheStoreCmdFlush) dc.storeCmdFlush += 1;
            u64 address = (u64)nax->sbDcacheStoreCmdAddress;
            if(tohostKnown && !dutTohostSeen && !nax->sbDcacheStoreCmdIo && !nax->sbDcacheStoreCmdPrefetch && !nax->sbDcacheStoreCmdFlush
               && (address & ~7ull) == (tohostAddr & ~7ull)){
                dutTohostSeen = true; dutTohostCycle = cycles;
                u64 data = (u64)nax->sbDcacheStoreCmdData, mask = (u64)nax->sbDcacheStoreCmdMask, masked = 0;
                for(int b = 0; b < 8; b++) if((mask >> b) & 1) masked |= data & (0xFFull << (8*b));
                dutTohostData = masked >> (8 * (tohostAddr & 7)); dutTohostMask = mask;
                if(!spike_enabled && !ended) markEnd(dutTohostData, "dut_store");
            }
        }
        if(nax->sbDcacheStoreRspRedo) dc.storeRedo += 1;
        if(top->LsuPlugin_peripheralBus_cmd_valid && top->LsuPlugin_peripheralBus_cmd_ready){
            if(top->LsuPlugin_peripheralBus_cmd_payload_write){
                dc.ioWrite += 1;
                if((u64)top->LsuPlugin_peripheralBus_cmd_payload_address == 0x10000000ull) dc.uartChars += 1;
            } else dc.ioRead += 1;
        }
        if(ended){
            u64 from = (dutTohostSeen && dutTohostCycle > endCycle) ? dutTohostCycle : endCycle;
            if((dutTohostSeen && cycles - from >= drainCycles) || cycles - endCycle >= 20 * drainCycles){
                stopReason = dutTohostSeen ? "drained" : "drain_cap_without_dut_store";
                success();
            }
        }
    }

    void onCommit(int robId, RvData pc){
        commitsTotal += 1; lastCommitCycle = cycles;
        if(ended) return;
        if((u64)pc < progBase || (u64)pc - progBase >= progBytes){ commitsOutside += 1; }
        else {
            if(!started){ started = true; programStartCycle = cycles; }
            instr += 1;
            u32 insn = (u32)whitebox->opCtx[whitebox->robCtx[robId].opId].instruction;
            switch(insn & 0x7F){
            case 0x03: loads += 1; break;                    // LB .. LD, LBU .. LWU
            case 0x07: loads += 1; fpLoads += 1; break;      // FLW / FLD (not in this core config)
            case 0x23: stores += 1; break;                   // SB .. SD
            case 0x27: stores += 1; fpStores += 1; break;    // FSW / FSD
            case 0x2F: {                                     // A extension
                u32 funct5 = insn >> 27;
                if(funct5 == 0x02){ loads += 1; lr += 1; }        // LR = load
                else if(funct5 == 0x03){ stores += 1; sc += 1; }  // SC = store
                else amos += 1;
            } break;
            default: break;
            }
        }
        if(spike_enabled && tohostKnown){
            u64 value = 0;
            wrap->memory.read((uint32_t)tohostAddr, 8, (uint8_t*)&value);
            if(value != 0) markEnd(value, "spike_memory_after_commit");
        }
    }

    void line(const char *key, u64 value){ printf("SB %s=%llu\n", key, (unsigned long long)value); }
    void dcLines(const char *suffix, SbcDcacheCounts &c){
        char k[96];
#define SBC_DC(name, field) snprintf(k, sizeof k, "dc_%s%s", name, suffix); line(k, c.field);
        SBC_DC("refill_push", refillPush) SBC_DC("refill_load", refillLoad) SBC_DC("refill_store", refillStore)
        SBC_DC("writeback_push", writebackPush) SBC_DC("mem_read_cmd", memReadCmd) SBC_DC("mem_read_beats", memReadBeats)
        SBC_DC("mem_write_beats", memWriteBeats) SBC_DC("load_cmd", loadCmd) SBC_DC("load_rsp", loadRsp)
        SBC_DC("load_redo", loadRedo) SBC_DC("store_cmd", storeCmd) SBC_DC("store_cmd_io", storeCmdIo)
        SBC_DC("store_cmd_prefetch", storeCmdPrefetch) SBC_DC("store_cmd_flush", storeCmdFlush) SBC_DC("store_redo", storeRedo)
        SBC_DC("io_read", ioRead) SBC_DC("io_write", ioWrite) SBC_DC("uart_chars", uartChars)
#undef SBC_DC
    }
    void report(){
        printf("\n");
        printf("SB end_found=%d\nSB end_source=%s\nSB stop_reason=%s\n", ended ? 1 : 0, endSource, stopReason);
        line("end_cycle", endCycle); line("tohost_value", tohostValue);
        printf("SB tohost_addr=%llx\n", (unsigned long long)tohostAddr);
        line("dut_tohost_seen", dutTohostSeen ? 1 : 0); line("dut_tohost_cycle", dutTohostCycle);
        line("dut_tohost_value", dutTohostData); line("dut_tohost_mask", dutTohostMask);
        line("spike_lockstep", spike_enabled ? 1 : 0);
        line("committed_instr", instr); line("committed_loads", loads); line("committed_stores", stores);
        line("committed_amos", amos); line("committed_lr", lr); line("committed_sc", sc);
        line("committed_fp_loads", fpLoads); line("committed_fp_stores", fpStores);
        line("retired_instr_total", commitsTotal); line("retired_outside_window", commitsOutside);
        line("program_start_cycle", programStartCycle); line("cycles_total", cycles);
        line("last_refill_cycle", lastRefillCycle); line("last_commit_cycle", lastCommitCycle);
        line("drain_cycles", drainCycles);
        line("line_bytes", DATA_LINE_BYTES); line("mem_data_bytes", DATA_MEM_DATA_BITS / 8);
        line("dcache_bytes", SBC_DCACHE_BYTES); line("dcache_ways", SBC_DCACHE_WAYS);
        line("refill_slots", DATA_CACHE_REFILL_COUNT); line("writeback_slots", DATA_CACHE_WRITEBACK_COUNT);
        dcLines("", dc);
        dcLines("_at_end", dcAtEnd);
        fflush(stdout);
    }
};
SbcProbe *sbcProbe = NULL;
// =====================================================================================================================

CPP
apply_edit(\$cpp, 'main.cpp', 'before', "void parseArgFirst(int argc, char** argv){\n", $probe);

# 4. rtlInit: add the probe after the whitebox
apply_edit(\$cpp, 'main.cpp', 'after', "    simElements.push_back(whitebox);\n",
"    sbcProbe = new SbcProbe(top, top->NaxRiscv); simElements.push_back(sbcProbe); // same_binary_compare\n");

# 5. commit loop: after the lock-step checks, before the pc events (this block is unique: statsToggleAt follows)
my $commit_anchor = "                            if(pcToEvent.count(pc) != 0){\n" .
                    "                                for(auto event : pcToEvent[pc]){\n" .
                    "                                    event(pc);\n" .
                    "                                }\n" .
                    "                            }\n" .
                    "\n" .
                    "                            if(pc == statsToggleAt) {\n";
apply_edit(\$cpp, 'main.cpp', 'before', $commit_anchor,
"                            if(sbcProbe) sbcProbe->onCommit(robId, pc); // same_binary_compare\n");

# 6. cleanup: print the SB lines (pass, fail or timeout)
apply_edit(\$cpp, 'main.cpp', 'after', "void cleanup(){\n",
"    if(sbcProbe) sbcProbe->report(); // same_binary_compare\n");

spew($memory, $mem);
spew($main, $cpp);
print "overlay: $edit edits applied to $main and $memory\n";
