// =====================================================================================================================
// SameBinary.scala - measurement + boot-compatibility code for way 11 (NutShell) of same_binary_compare
// =====================================================================================================================
// Installed by config/overlay.pl into a WORK copy of NutShell aa012af as
//   src/main/scala/samebinary/SameBinary.scala   (package samebinary)
// together with the generated SameBinaryShape.scala (the D-cache size of the chosen config). src/ is never changed.
// Simulation-only measurement code: nothing here changes what the D-cache does; the monitor only reads taps.
//
//  1. SameBinaryTaps     called from 3 one-line hooks that overlay.pl puts into the work copy:
//       Cache.scala (dcache instance only)  request port, s2 -> s3 hand-over (hit / mmio / probe), s3 memory port,
//                                           coherence port                (same pattern as Cache.scala's own
//                                           BoringUtils.addSource(..., "lsuMMIO") / perfCntCondM<cache>Hit lines)
//       WBU.scala                           commit: valid && !exception (= minstret rule), pc, instruction
//     Each tap is a legacy BoringUtils source (the API NutShell uses everywhere at Chisel 7.11).
//  2. SameBinaryMonitor  instantiated once in sim/NutShellSim.scala. Counts, snapshots the committed counts at every
//     committed store, records the address / data / mask of the last store sent to the D-cache, and ENDS THE RUN at
//     the first committed self-loop (a jump to itself, `j .` = 0x0000006f or `c.j 0` = 0xa001, committed twice in a
//     row; CVA6's CoreMark ends with the tohost store, a nop and `j .`), or at SameBinaryLimits.maxCycles (a hang).
//     At the end it prints "SB key=value" lines (Chisel printf: difftest compiles with +define+PRINTF_COND=1) and
//     drives BoringUtils sources "sbEnd" / "sbEndCode", which EXU.scala (hook 3) puts into the difftest trap event
//     (code 0 after the self-loop -> "HIT GOOD TRAP", 1 at the cycle cap -> "HIT BAD TRAP"). run.sh decides PASS / FAIL from the SB
//     lines: last store address == the ELF's tohost and low word == 1. No runtime parameter is needed (the difftest
//     emu rejects unknown arguments such as +plusargs: getopt -> print_help(); exit(0)).
//  3. SameBinaryUart16550Stub  an NS16550-like stub at 0x1000_0000 (4 KB) on NutShell's MMIO crossbar. CVA6's CoreMark
//     prints through a 16550 there (registers 4 bytes apart) and polls LSR (+0x14) bit 5 before every character;
//     NutShell treats 0x1000_0000 as DRAM. The stub: LSR reads 0x60 ALWAYS (THR empty + transmitter empty, so every
//     character costs exactly one poll, as on CVA6 and in ways 7 / 8), THR (+0x00, DLAB = 0) write = one character
//     printed with printf("%c"), LCR (+0x0c) kept for the DLAB bit, every other offset reads 0 / ignores writes.
//     Read data: the LSR byte is replicated on all 8 byte lanes (Fill(8, ...), as device/AXI4Flash.scala does), so
//     UnpipelinedLSU's lane select (rdataLatch >> 8 * addr[2:0]) finds it for lb / lbu / lw at 0x1000_0014.
// =====================================================================================================================
package samebinary

import chisel3._
import chisel3.util._
import chisel3.util.experimental.BoringUtils

import bus.axi4._
import bus.simplebus.SimpleBusCmd
import device.AXI4SlaveModule
import nutcore.AddressSpace

// ---------------------------------------------------------------------------------------------------------------------
// 1. Taps (sources). Widths are fixed here so that every source / sink pair has exactly the same type.
// ---------------------------------------------------------------------------------------------------------------------
object SameBinaryTaps {
  private def tap(x: Data, name: String): Unit = { BoringUtils.addSource(WireInit(x), name, disableDedup = true) }

  /** WBU: one committed instruction per cycle at most (in-order, single commit). */
  def commit(valid: Bool, exception: Bool, pc: UInt, instr: UInt): Unit = {
    tap(valid, "sbCommitValid")                  // io.in.valid && !io.in.bits.exception (minstret rule)
    tap(exception, "sbCommitException")          // io.in.valid && io.in.bits.exception (trap taken, not retired)
    tap(pc.pad(64)(63, 0), "sbCommitPc")         // VAddrBits = 39 -> 64
    tap(instr(31, 0), "sbCommitInstr")           // RVC: the low 16 bits are the compressed encoding
  }

  /** Cache.scala, dcache instance only. */
  def dcache(inFire: Bool, inAddr: UInt, inCmd: UInt, inWdata: UInt, inWmask: UInt,
             s2Fire: Bool, s2Hit: Bool, s2Mmio: Bool, s2Probe: Bool, s2Write: Bool,
             s3Write: Bool,
             memReqFire: Bool, memReqCmd: UInt, memRespFire: Bool, memRespCmd: UInt,
             cohReqFire: Bool, cohRespFire: Bool, cohRespCmd: UInt): Unit = {
    tap(inFire, "sbDcInFire");   tap(inAddr(31, 0), "sbDcInAddr"); tap(inCmd(3, 0), "sbDcInCmd")
    tap(inWdata(63, 0), "sbDcInWdata"); tap(inWmask(7, 0), "sbDcInWmask")
    tap(s2Fire, "sbDcS2Fire");   tap(s2Hit, "sbDcS2Hit");  tap(s2Mmio, "sbDcS2Mmio")
    tap(s2Probe, "sbDcS2Probe"); tap(s2Write, "sbDcS2Write")
    tap(s3Write, "sbDcS3Write")
    tap(memReqFire, "sbDcMemReqFire");   tap(memReqCmd(3, 0), "sbDcMemReqCmd")
    tap(memRespFire, "sbDcMemRespFire"); tap(memRespCmd(3, 0), "sbDcMemRespCmd")
    tap(cohReqFire, "sbDcCohReqFire");   tap(cohRespFire, "sbDcCohRespFire"); tap(cohRespCmd(3, 0), "sbDcCohRespCmd")
  }
}

/** Fixed limits (part of the build stamp: run.sh hashes this file). */
object SameBinaryLimits {
  val maxCycles: Long = 20000000L    // end the run with end_reason=cycle_limit (trap code 1) if no self-loop came first
}

// ---------------------------------------------------------------------------------------------------------------------
// 2. Monitor (sinks, counters, end of run, SB lines)
// ---------------------------------------------------------------------------------------------------------------------
class SameBinaryMonitor extends Module {
  val io = IO(new Bundle {})

  private def sink[T <: Data](init: T, name: String): T = { val w = WireInit(init); BoringUtils.addSink(w, name); w }
  private def counter(cond: Bool): UInt = { val r = RegInit(0.U(64.W)); when (cond) { r := r + 1.U }; r }

  // ---- taps ----
  val commitValid = sink(false.B, "sbCommitValid")
  val commitExcept = sink(false.B, "sbCommitException")
  val commitPc    = sink(0.U(64.W), "sbCommitPc")
  val commitInstr = sink(0.U(32.W), "sbCommitInstr")
  val inFire      = sink(false.B, "sbDcInFire")
  val inAddr      = sink(0.U(32.W), "sbDcInAddr")
  val inCmd       = sink(0.U(4.W), "sbDcInCmd")
  val inWdata     = sink(0.U(64.W), "sbDcInWdata")
  val inWmask     = sink(0.U(8.W), "sbDcInWmask")
  val s2Fire      = sink(false.B, "sbDcS2Fire")
  val s2Hit       = sink(false.B, "sbDcS2Hit")
  val s2Mmio      = sink(false.B, "sbDcS2Mmio")
  val s2Probe     = sink(false.B, "sbDcS2Probe")
  val s2Write     = sink(false.B, "sbDcS2Write")
  val s3Write     = sink(false.B, "sbDcS3Write")
  val memReqFire  = sink(false.B, "sbDcMemReqFire")
  val memReqCmd   = sink(0.U(4.W), "sbDcMemReqCmd")
  val memRespFire = sink(false.B, "sbDcMemRespFire")
  val memRespCmd  = sink(0.U(4.W), "sbDcMemRespCmd")
  val cohReqFire  = sink(false.B, "sbDcCohReqFire")
  val cohRespFire = sink(false.B, "sbDcCohRespFire")
  val cohRespCmd  = sink(0.U(4.W), "sbDcCohRespCmd")
  val uartChars   = sink(0.U(64.W), "sbUartChars")

  // ---- time ----
  val cycle = RegInit(0.U(64.W))
  cycle := cycle + 1.U

  // ---- committed instruction classes (32-bit opcodes and the RVC load / store forms) ----
  val isRvc     = commitInstr(1, 0) =/= 3.U
  val opcode    = commitInstr(6, 0)
  val funct5    = commitInstr(31, 27)
  val quadrant  = commitInstr(1, 0)
  val rvcFunct3 = commitInstr(15, 13)
  val isAmoOp   = !isRvc && opcode === "b0101111".U
  val isLr      = isAmoOp && funct5 === "b00010".U
  val isSc      = isAmoOp && funct5 === "b00011".U
  val isAmo     = isAmoOp && !isLr && !isSc
  val rvcMemQ   = isRvc && (quadrant === 0.U || quadrant === 2.U)          // C.(F)L* / C.(F)S* (and *SP forms)
  val isLoadC   = rvcMemQ && (rvcFunct3 === 1.U || rvcFunct3 === 2.U || rvcFunct3 === 3.U)
  val isStoreC  = rvcMemQ && (rvcFunct3 === 5.U || rvcFunct3 === 6.U || rvcFunct3 === 7.U)
  val isLoad    = (!isRvc && (opcode === "b0000011".U || opcode === "b0000111".U)) || isLoadC || isLr
  val isStore   = (!isRvc && (opcode === "b0100011".U || opcode === "b0100111".U)) || isStoreC || isSc

  val comInstr  = RegInit(0.U(64.W))
  val comLoads  = RegInit(0.U(64.W))
  val comStores = RegInit(0.U(64.W))
  val comAmos   = RegInit(0.U(64.W))
  when (commitValid) {
    comInstr := comInstr + 1.U
    when (isLoad)  { comLoads := comLoads + 1.U }
    when (isStore) { comStores := comStores + 1.U }
    when (isAmo)   { comAmos := comAmos + 1.U }
  }
  val started    = RegInit(false.B)
  val startCycle = RegInit(0.U(64.W))
  when (commitValid && !started) { started := true.B; startCycle := cycle }

  // ---- D-cache request port (core side; MMIO accesses also pass the dcache pipeline) ----
  val inIsWrite = inCmd(0)
  val inIsRead  = !inCmd(0) && !inCmd(3)
  val inMmio    = AddressSpace.isMMIO(inAddr)
  val loadsSeen       = counter(inFire && inIsRead && !inMmio)
  val storesSeen      = counter(inFire && inIsWrite && !inMmio)
  val uncachedLoads   = counter(inFire && inIsRead && inMmio)
  val uncachedStores  = counter(inFire && inIsWrite && inMmio)
  val inOther         = counter(inFire && !inIsRead && !inIsWrite)
  val lastStoreAddr = RegInit(0.U(32.W))
  val lastStoreData = RegInit(0.U(64.W))
  val lastStoreMask = RegInit(0.U(8.W))
  val lastStoreMmio = RegInit(false.B)
  val storeSent     = RegInit(false.B)
  when (inFire && inIsWrite) {
    lastStoreAddr := inAddr; lastStoreData := inWdata; lastStoreMask := inWmask; lastStoreMmio := inMmio
    storeSent := true.B
  }

  // ---- lookups (a request moving from s2 to s3 carries s2's hit / mmio decision) ----
  val lookup = s2Fire && !s2Probe && !s2Mmio
  val lookupLoadHits    = counter(lookup && !s2Write && s2Hit)
  val lookupLoadMisses  = counter(lookup && !s2Write && !s2Hit)
  val lookupStoreHits   = counter(lookup && s2Write && s2Hit)
  val lookupStoreMisses = counter(lookup && s2Write && !s2Hit)
  val lookupMmio        = counter(s2Fire && !s2Probe && s2Mmio)
  val lookupProbes      = counter(s2Fire && s2Probe)

  // ---- s3 memory port (to the L2) ----
  val isReadBurst = memReqCmd === SimpleBusCmd.readBurst
  val fills       = counter(memReqFire && isReadBurst)
  val fillsLoad   = counter(memReqFire && isReadBurst && !s3Write)
  val fillsStore  = counter(memReqFire && isReadBurst && s3Write)
  val fillsDone   = counter(memRespFire && memRespCmd === SimpleBusCmd.readLast)
  val writebacks  = counter(memReqFire && memReqCmd === SimpleBusCmd.writeLast)
  val wbBeats     = counter(memReqFire && (memReqCmd === SimpleBusCmd.writeBurst || memReqCmd === SimpleBusCmd.writeLast))
  val memOther    = counter(memReqFire && !isReadBurst && memReqCmd =/= SimpleBusCmd.writeBurst &&
                            memReqCmd =/= SimpleBusCmd.writeLast)

  // ---- coherence port (the I-cache CoherenceManager probes the D-cache on every I-cache miss) ----
  val probes    = counter(cohReqFire)
  val probeHits = counter(cohRespFire && cohRespCmd === SimpleBusCmd.probeHit)

  // ---- snapshot at every committed store (the last one is the tohost store) ----
  val snapValid  = RegInit(false.B)
  val snapInstr  = RegInit(0.U(64.W))
  val snapLoads  = RegInit(0.U(64.W))
  val snapStores = RegInit(0.U(64.W))
  val snapAmos   = RegInit(0.U(64.W))
  val snapCycle  = RegInit(0.U(64.W))
  val snapFills  = RegInit(0.U(64.W))
  when (commitValid && isStore) {
    snapValid  := true.B
    snapInstr  := comInstr + 1.U
    snapLoads  := Mux(isLoad, comLoads + 1.U, comLoads)   // an SC is a store, not a load; kept general
    snapStores := comStores + 1.U
    snapAmos   := comAmos
    snapCycle  := cycle
    snapFills  := fills                                  // the store's own fill (if any) came before its commit
  }

  // ---- end of run: the same PC committed twice in a row ----
  val prevPc    = RegInit(0.U(64.W))
  val prevValid = RegInit(false.B)
  when (commitValid) { prevPc := commitPc; prevValid := true.B }
  // only a jump to itself counts: jal x0, 0 (0x0000006f) or c.j 0 (0xa001)
  val isJumpSelf = (!isRvc && commitInstr === "h0000006f".U) || (isRvc && commitInstr(15, 0) === "ha001".U)
  val loopNow  = commitValid && prevValid && commitPc === prevPc && isJumpSelf
  // safety cap: difftest's -C compares with the trap event's cycle count, which is only updated at a trap, so a hang
  // (e.g. a UART poll that never sees "THR empty") would otherwise run into the wall-clock limit without SB lines
  val capNow   = cycle === SameBinaryLimits.maxCycles.U
  val done     = RegInit(false.B)
  val endNow   = (loopNow || capNow) && !done
  val endByCap = RegInit(false.B)
  val endCycle = RegInit(0.U(64.W))
  val endPc    = RegInit(0.U(64.W))
  when (endNow) { done := true.B; endByCap := !loopNow; endCycle := cycle; endPc := prevPc }
  BoringUtils.addSource(WireInit(done), "sbEnd")
  BoringUtils.addSource(WireInit(Mux(endByCap, 1.U(64.W), 0.U(64.W))), "sbEndCode")  // trap code: 0 GOOD, 1 BAD
  val trapsTaken = counter(commitExcept)
  val printNow = RegNext(endNow, false.B)          // one cycle later: every counter includes the end cycle

  private def put(key: String, v: UInt): Unit = { printf("SB " + key + "=%d\n", v) }
  private def putHex(key: String, v: UInt): Unit = { printf("SB " + key + "=%x\n", v) }
  when (printNow) {
    printf("\nSB end_found=1\n")
    when (endByCap) { printf("SB end_reason=cycle_limit\n") } .otherwise { printf("SB end_reason=self_loop\n") }
    put("trace_exceptions", trapsTaken);     put("max_cycles_cap", SameBinaryLimits.maxCycles.U)
    put("end_cycle", endCycle);              putHex("end_pc", endPc)
    put("snapshot_valid", snapValid.asUInt)
    put("committed_instr", snapInstr);       put("committed_loads", snapLoads)
    put("committed_stores", snapStores);     put("committed_amos", snapAmos)
    put("last_store_cycle", snapCycle);      put("program_start_cycle", startCycle)
    put("retired_instr_total", comInstr);    put("retired_loads_total", comLoads)
    put("retired_stores_total", comStores);  put("cycles_total", cycle)
    put("store_sent", storeSent.asUInt)
    putHex("last_store_addr", lastStoreAddr); putHex("last_store_data", lastStoreData)
    putHex("last_store_mask", lastStoreMask); put("last_store_mmio", lastStoreMmio.asUInt)
    put("dc_loads_seen", loadsSeen);         put("dc_stores_seen", storesSeen)
    put("dc_uncached_loads", uncachedLoads); put("dc_uncached_stores", uncachedStores)
    put("dc_in_other", inOther)
    put("dc_lookup_load_hits", lookupLoadHits);   put("dc_lookup_load_misses", lookupLoadMisses)
    put("dc_lookup_store_hits", lookupStoreHits); put("dc_lookup_store_misses", lookupStoreMisses)
    put("dc_lookup_mmio", lookupMmio);       put("dc_lookup_probes", lookupProbes)
    put("dc_fills", fills);                  put("dc_fills_load", fillsLoad)
    put("dc_fills_store", fillsStore);       put("dc_fills_done", fillsDone)
    put("dc_fills_at_last_store", snapFills)
    put("dc_writebacks", writebacks);        put("dc_writeback_beats", wbBeats)
    put("dc_mem_other", memOther)
    put("dc_probes", probes);                put("dc_probe_hits", probeHits)
    put("uart_chars", uartChars)
    put("dcache_total_kb", SameBinaryShape.dcacheKB.U)
    put("dcache_ways", SameBinaryShape.dcacheWays.U)
    put("dcache_line_bytes", SameBinaryShape.lineBytes.U)
    put("dcache_sets", SameBinaryShape.sets.U)
  }
}

// ---------------------------------------------------------------------------------------------------------------------
// 3. NS16550-like UART stub (AXI4-Lite slave, attached to NutShell's MMIO crossbar by overlay.pl)
// ---------------------------------------------------------------------------------------------------------------------
class SameBinaryUart16550Stub extends AXI4SlaveModule(new AXI4Lite) {
  // reads: offset registered when the address is accepted; data is sampled while r is valid (after ar.fire)
  val readOffset = RegEnable(in.ar.bits.addr(11, 0), 0.U(12.W), in.ar.fire)
  val readsLsr   = readOffset(11, 3) === (0x14 >> 3).U                       // the 8-byte word holding LSR (+0x14)
  in.r.bits.data := Mux(readsLsr, Fill(8, 0x60.U(8.W)), 0.U)

  // writes: offset from aw (registered at aw.fire for the case w comes later)
  val writeOffsetNow = in.aw.bits.addr(11, 0)
  val writeOffsetReg = RegEnable(writeOffsetNow, 0.U(12.W), in.aw.fire)
  val writeOffset    = Mux(in.aw.fire, writeOffsetNow, writeOffsetReg)
  val writeByte      = (in.w.bits.data >> (writeOffset(2, 0) << 3))(7, 0)
  val lineControl    = RegInit(0.U(8.W))                                     // LCR, bit 7 = DLAB
  when (in.w.fire && writeOffset === 0x0c.U) { lineControl := writeByte }
  val thrWrite  = in.w.fire && writeOffset === 0x00.U && !lineControl(7)
  val charCount = RegInit(0.U(64.W))
  when (thrWrite) {
    charCount := charCount + 1.U
    printf("%c", writeByte)
  }
  BoringUtils.addSource(WireInit(charCount), "sbUartChars")
}
