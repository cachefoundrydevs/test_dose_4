// =====================================================================================================================
// SameBinaryMonitors.scala - measurement + boot-compatibility fragments for ways 7 (BOOM) and 8 (Rocket)
// =====================================================================================================================
// Installed by common/chipyard/build_sim.sh into the Chipyard WORK copy as
//   generators/chipyard/src/main/scala/samebinary/SameBinaryMonitors.scala   (package chipyard.samebinary)
// Nothing in Chipyard, rocket-chip or BOOM is modified: everything below hooks into extension points that upstream
// code already uses (each one names the upstream pattern it copies, at Chipyard 1.15.0 / rocket-chip ece7b9a /
// testchipip 555ff3f / bar-fetchers bd02692):
//
//  1. WithSameBinaryUartStub   an NS16550-like stub at 0x1000_0000 (4 KB) on the periphery bus. CVA6's CoreMark (the
//     default binary) prints through a 16550 at 0x1000_0000 (verif/tests/custom/coremark/uart.h) and polls LSR bit 5
//     before every character; Chipyard has nothing at that address (its SiFive UART sits at 0x1002_0000 with another
//     register map). The stub: offset 0x00 (THR) write = one character to the simulator's stdout; offset 0x14 (LSR)
//     reads 0x60 (transmitter empty) ALWAYS, so every character costs exactly one poll (one committed load), as on
//     CVA6; every other offset reads 0 and ignores writes (TLRegisterNode undefZero). Pattern: chipyard.example.GCDTL
//     (ClockSinkDomain + TLRegisterNode + regmap) attached with testchipip.soc.BankedScratchpadInjector
//     (SubsystemInjector + bus.coupleTo); DigitalTop already mixes in CanHaveSubsystemInjectors.
//
//  2. WithSameBinaryTLMonitor  an identity TileLink adapter on each tile's MASTER port (the interconnect side of the
//     tile, where the L1 D-cache, the I-cache and the D-cache MMIO path leave the tile). It counts, per TL message,
//     with the D-cache told apart by the diplomatic client names ("Core N DCache", "Core N DCache MMIO",
//     "Core N ICache": rocket HellaCache / ICache, BOOM BoomNonBlockingDCache) and their source-id ranges:
//       Acquire (AcquireBlock / AcquirePerm) by grow param NtoB / NtoT / BtoT, GrantData / Grant, ReleaseData /
//       Release, Probe, ProbeAck[Data], GrantAck, uncached Get / Put of the D-cache MMIO client, I-cache Gets.
//     Pattern: barf.TilePrefetchingMasterPortParams (a HierarchicalElementPortParamsLike whose injectNode puts an
//     adapter in front of base.injectNode) and barf.TLPrefetcher (TLAdapterNode, out <> in). The counting itself is
//     plain Verilog (BlackBox, inline) that prints "SB key=value" lines from a final block when the simulation ends.
//
//  3. WithSameBinaryTraceMonitor  a harness binder for Chipyard's TracePort (enabled by chipyard.config.WithTraceIO,
//     which also sets trace = true in BOOM cores). Per tile, per retire slot: valid, exception, iaddr, insn. Counts
//     committed instructions / loads / stores / AMOs with a PC inside the program window (+sb_prog_base, +sb_prog_size;
//     default 0x8000_0000 + 256 MB, so the boot ROM at 0x1_0000 is excluded) and SNAPSHOTS the counts at the last
//     committed store (= the tohost store; CVA6's CoreMark then loops in "j ." without memory accesses).
//     Pattern: chipyard.harness.WithCospike + testchipip.cosim.SpikeCosim (BlackBox on TileTraceIO).
//
// Why not Chisel printf: Chipyard guards every printf with PRINTF_COND = TestDriver.printf_cond = +verbose, and
// +verbose also turns on Rocket's per-instruction commit log. The Verilog $display / $write below are unguarded.
// The Verilog is simulation-only measurement code (not RTL of the cache): it never drives a design signal.
// =====================================================================================================================
package chipyard.samebinary

import chisel3._
import chisel3.util._
import chisel3.experimental.IntParam

import org.chipsalliance.cde.config.{Config, Field, Parameters}
import freechips.rocketchip.diplomacy._
import freechips.rocketchip.prci._
import freechips.rocketchip.regmapper.{RegField, RegWriteFn}
import freechips.rocketchip.subsystem.{Attachable, HierarchicalElementPortParamsLike, InSubsystem, PBUS,
  RocketTileAttachParams, TilesLocated}
import freechips.rocketchip.tilelink._

import testchipip.soc.{SubsystemInjector, SubsystemInjectorKey}
import chipyard.harness.{HarnessBinder, HasHarnessInstantiators}
import chipyard.iobinders.TracePort

// ---------------------------------------------------------------------------------------------------------------------
// 1. NS16550 stub (THR write -> stdout, LSR always 0x60)
// ---------------------------------------------------------------------------------------------------------------------
case object SameBinaryUartStubKey extends Field[Option[BigInt]](None)   // base address, None = no stub

/** Prints each THR byte with $write (stdout) and counts them; final: "SB uart_chars=N". */
class SameBinaryUartSink extends BlackBox with HasBlackBoxInline {
  val io = IO(new Bundle {
    val clock = Input(Clock())
    val reset = Input(Bool())
    val valid = Input(Bool())        // one cycle per accepted THR write
    val data  = Input(UInt(8.W))     // the character
  })
  setInline("SameBinaryUartSink.v",
    """// SameBinaryUartSink - simulation-only: THR bytes of the NS16550 stub to stdout (same_binary_compare ways 7 / 8)
      |module SameBinaryUartSink (
      |  input       clock,
      |  input       reset,
      |  input       valid,
      |  input [7:0] data
      |);
      |  reg [63:0] chars_written;
      |  initial chars_written = 64'd0;
      |  always @(posedge clock) begin
      |    if (!reset && valid) begin
      |      $write("%c", data);
      |      chars_written <= chars_written + 64'd1;
      |    end
      |  end
      |  final $display("\nSB uart_chars=%0d", chars_written);
      |endmodule
      |""".stripMargin)
}

class SameBinaryUartStub(base: BigInt, beatBytes: Int)(implicit p: Parameters)
    extends ClockSinkDomain(ClockSinkParameters())(p) {
  val device = new freechips.rocketchip.resources.SimpleDevice("same-binary-uart-stub", Seq("same-binary,ns16550-stub"))
  val node = TLRegisterNode(Seq(AddressSet(base, 0xfff)), device, "reg/control", beatBytes = beatBytes)
  override lazy val module = new SameBinaryUartStubImpl
  class SameBinaryUartStubImpl extends Impl {
    withClockAndReset(clock, reset) {
      val sink = Module(new SameBinaryUartSink)
      sink.io.clock := clock
      sink.io.reset := reset.asBool
      sink.io.valid := false.B
      sink.io.data  := 0.U
      node.regmap(
        0x00 -> Seq(RegField.w(8, RegWriteFn((valid: Bool, data: UInt) => {
          when (valid) {
            sink.io.valid := true.B
            sink.io.data  := data
          }
          true.B
        }))),                                         // THR (no DLAB: a divisor write would print too; CVA6 CoreMark never calls init_uart)
        0x14 -> Seq(RegField.r(8, 0x60.U(8.W))))       // LSR: THR empty + transmitter empty, always
    }
  }
}

case object SameBinaryUartStubInjector extends SubsystemInjector((p, baseSubsystem) => {
  p(SameBinaryUartStubKey).foreach { base =>
    implicit val q: Parameters = p
    val pbus = baseSubsystem.locateTLBusWrapper(PBUS)
    val stub = LazyModule(new SameBinaryUartStub(base, pbus.beatBytes)(q))
    stub.clockNode := pbus.fixedClockNode
    pbus.coupleTo("same_binary_uart_stub") { stub.node := TLFragmenter(pbus.beatBytes, pbus.blockBytes) := _ }
  }
})

class WithSameBinaryUartStub(base: BigInt = 0x10000000L) extends Config((site, here, up) => {
  case SameBinaryUartStubKey => Some(base)
  case SubsystemInjectorKey  => up(SubsystemInjectorKey) + SameBinaryUartStubInjector
})

// ---------------------------------------------------------------------------------------------------------------------
// 2. TileLink monitor on the tile master port
// ---------------------------------------------------------------------------------------------------------------------
/** The counters (plain Verilog). Inputs are already qualified per D-cache / MMIO / I-cache client in Chisel. */
class SameBinaryTLCounter(tileId: Int) extends BlackBox(Map("TILE" -> IntParam(tileId))) with HasBlackBoxInline {
  val io = IO(new Bundle {
    val clock     = Input(Clock())
    val reset     = Input(Bool())
    val a_fire    = Input(Bool())
    val a_first   = Input(Bool())
    val a_opcode  = Input(UInt(3.W))
    val a_param   = Input(UInt(3.W))
    val a_dcache  = Input(Bool())   // source belongs to "Core N DCache"
    val a_mmio    = Input(Bool())   // source belongs to "Core N DCache MMIO"
    val a_icache  = Input(Bool())   // source belongs to "Core N ICache"
    val b_fire    = Input(Bool())
    val c_fire    = Input(Bool())
    val c_first   = Input(Bool())
    val c_opcode  = Input(UInt(3.W))
    val c_dcache  = Input(Bool())
    val d_fire    = Input(Bool())
    val d_first   = Input(Bool())
    val d_opcode  = Input(UInt(3.W))
    val d_dcache  = Input(Bool())
    val e_fire    = Input(Bool())
  })
  setInline("SameBinaryTLCounter.v",
    """// SameBinaryTLCounter - simulation-only TileLink message counts at a tile master port (same_binary_compare)
      |// A: PutFull 0, PutPartial 1, Get 4, AcquireBlock 6, AcquirePerm 7; grow param NtoB 0, NtoT 1, BtoT 2
      |// C: ProbeAck 4, ProbeAckData 5, Release 6, ReleaseData 7.  D: AccessAck 0, AccessAckData 1, Grant 4,
      |// GrantData 5, ReleaseAck 6.  Multi-beat messages are counted once (first beat).
      |module SameBinaryTLCounter #(parameter TILE = 0) (
      |  input clock, input reset,
      |  input a_fire, input a_first, input [2:0] a_opcode, input [2:0] a_param,
      |  input a_dcache, input a_mmio, input a_icache,
      |  input b_fire,
      |  input c_fire, input c_first, input [2:0] c_opcode, input c_dcache,
      |  input d_fire, input d_first, input [2:0] d_opcode, input d_dcache,
      |  input e_fire
      |);
      |  reg [63:0] acquire_ntob, acquire_ntot, acquire_btot, acquire_other, acquire_perm;
      |  reg [63:0] grant_data, grant_nodata, release_ack;
      |  reg [63:0] release_data, release_clean, probe_ack_data, probe_ack, probes, grant_acks;
      |  reg [63:0] mmio_get, mmio_put, mmio_other, icache_get, other_a, cycles, first_acquire_cycle, last_acquire_cycle;
      |  initial begin
      |    acquire_ntob = 0; acquire_ntot = 0; acquire_btot = 0; acquire_other = 0; acquire_perm = 0;
      |    grant_data = 0; grant_nodata = 0; release_ack = 0;
      |    release_data = 0; release_clean = 0; probe_ack_data = 0; probe_ack = 0; probes = 0; grant_acks = 0;
      |    mmio_get = 0; mmio_put = 0; mmio_other = 0; icache_get = 0; other_a = 0; cycles = 0;
      |    first_acquire_cycle = 0; last_acquire_cycle = 0;
      |  end
      |  always @(posedge clock) begin
      |    if (!reset) begin
      |      cycles <= cycles + 64'd1;
      |      if (a_fire && a_first) begin
      |        if (a_dcache && (a_opcode == 3'd6 || a_opcode == 3'd7)) begin
      |          if (a_opcode == 3'd7) acquire_perm <= acquire_perm + 64'd1;
      |          if (acquire_ntob + acquire_ntot + acquire_btot + acquire_other == 64'd0) first_acquire_cycle <= cycles;
      |          last_acquire_cycle <= cycles;
      |          case (a_param)
      |            3'd0:    acquire_ntob  <= acquire_ntob  + 64'd1;
      |            3'd1:    acquire_ntot  <= acquire_ntot  + 64'd1;
      |            3'd2:    acquire_btot  <= acquire_btot  + 64'd1;
      |            default: acquire_other <= acquire_other + 64'd1;
      |          endcase
      |        end else if (a_mmio) begin
      |          if (a_opcode == 3'd4) mmio_get <= mmio_get + 64'd1;
      |          else if (a_opcode == 3'd0 || a_opcode == 3'd1) mmio_put <= mmio_put + 64'd1;
      |          else mmio_other <= mmio_other + 64'd1;
      |        end else if (a_icache && a_opcode == 3'd4) icache_get <= icache_get + 64'd1;
      |        else other_a <= other_a + 64'd1;
      |      end
      |      if (b_fire) probes <= probes + 64'd1;
      |      if (c_fire && c_first && c_dcache) begin
      |        case (c_opcode)
      |          3'd4: probe_ack      <= probe_ack      + 64'd1;
      |          3'd5: probe_ack_data <= probe_ack_data + 64'd1;
      |          3'd6: release_clean  <= release_clean  + 64'd1;
      |          3'd7: release_data   <= release_data   + 64'd1;
      |          default: ;
      |        endcase
      |      end
      |      if (d_fire && d_first && d_dcache) begin
      |        case (d_opcode)
      |          3'd4: grant_nodata <= grant_nodata + 64'd1;
      |          3'd5: grant_data   <= grant_data   + 64'd1;
      |          3'd6: release_ack  <= release_ack  + 64'd1;
      |          default: ;
      |        endcase
      |      end
      |      if (e_fire) grant_acks <= grant_acks + 64'd1;
      |    end
      |  end
      |  final begin
      |    $display("SB tl_tile=%0d", TILE);
      |    $display("SB dc_acquire_ntob=%0d", acquire_ntob);
      |    $display("SB dc_acquire_ntot=%0d", acquire_ntot);
      |    $display("SB dc_acquire_btot=%0d", acquire_btot);
      |    $display("SB dc_acquire_other=%0d", acquire_other);
      |    $display("SB dc_acquire_perm=%0d", acquire_perm);
      |    $display("SB dc_grant_data=%0d", grant_data);
      |    $display("SB dc_grant_nodata=%0d", grant_nodata);
      |    $display("SB dc_grant_acks=%0d", grant_acks);
      |    $display("SB dc_release_data=%0d", release_data);
      |    $display("SB dc_release_clean=%0d", release_clean);
      |    $display("SB dc_release_ack=%0d", release_ack);
      |    $display("SB dc_probes=%0d", probes);
      |    $display("SB dc_probe_ack=%0d", probe_ack);
      |    $display("SB dc_probe_ack_data=%0d", probe_ack_data);
      |    $display("SB mmio_get=%0d", mmio_get);
      |    $display("SB mmio_put=%0d", mmio_put);
      |    $display("SB mmio_other=%0d", mmio_other);
      |    $display("SB icache_get=%0d", icache_get);
      |    $display("SB other_a=%0d", other_a);
      |    $display("SB tl_cycles=%0d", cycles);
      |    $display("SB dc_first_acquire_cycle=%0d", first_acquire_cycle);
      |    $display("SB dc_last_acquire_cycle=%0d", last_acquire_cycle);
      |  end
      |endmodule
      |""".stripMargin)
}

class SameBinaryTLMonitor(tileId: Int)(implicit p: Parameters) extends LazyModule {
  val node = TLAdapterNode()   // identity on both sides (rocket-chip default clientFn / managerFn)
  lazy val module = new LazyModuleImp(this) {
    (node.in zip node.out).foreach { case ((in, edgeIn), (out, _)) =>
      out <> in
      val clients = edgeIn.master.clients
      clients.foreach { c => println(s"[same_binary] tile $tileId master-port TL client '${c.name}' sources ${c.sourceId}") }
      def from(src: UInt, pick: String => Boolean): Bool =
        clients.filter(c => pick(c.name)).map(_.sourceId.contains(src)).foldLeft(false.B)(_ || _)
      val isCache: String => Boolean  = _.endsWith("DCache")
      val isMmio: String => Boolean   = _.endsWith("DCache MMIO")
      val isIcache: String => Boolean = _.endsWith("ICache")
      require(clients.exists(c => isCache(c.name)),
        s"[same_binary] tile $tileId: no TL client named '... DCache' on the master port: " + clients.map(_.name).mkString(", "))
      val counter = Module(new SameBinaryTLCounter(tileId))
      counter.io.clock    := clock
      counter.io.reset    := reset.asBool
      counter.io.a_fire   := in.a.fire
      counter.io.a_first  := edgeIn.first(in.a)
      counter.io.a_opcode := in.a.bits.opcode
      counter.io.a_param  := in.a.bits.param
      counter.io.a_dcache := from(in.a.bits.source, isCache)
      counter.io.a_mmio   := from(in.a.bits.source, isMmio)
      counter.io.a_icache := from(in.a.bits.source, isIcache)
      counter.io.b_fire   := in.b.fire
      counter.io.c_fire   := in.c.fire
      counter.io.c_first  := edgeIn.first(in.c)
      counter.io.c_opcode := in.c.bits.opcode
      counter.io.c_dcache := from(in.c.bits.source, isCache)
      counter.io.d_fire   := in.d.fire
      counter.io.d_first  := edgeIn.first(in.d)
      counter.io.d_opcode := in.d.bits.opcode
      counter.io.d_dcache := from(in.d.bits.source, isCache)
      counter.io.e_fire   := in.e.fire
    }
  }
}

object SameBinaryTLMonitor {
  def apply(tileId: Int)(implicit p: Parameters): TLNode = {
    val monitor = LazyModule(new SameBinaryTLMonitor(tileId))
    monitor.node
  }
}

case class SameBinaryMonitoredMasterPortParams(tileId: Int, base: HierarchicalElementPortParamsLike)
    extends HierarchicalElementPortParamsLike {
  val where = base.where
  def injectNode(context: Attachable)(implicit p: Parameters): TLNode = {
    SameBinaryTLMonitor(tileId) :*=* base.injectNode(context)(p)
  }
}

class WithSameBinaryTLMonitor extends Config((site, here, up) => {
  case TilesLocated(InSubsystem) => up(TilesLocated(InSubsystem), site) map {
    case tp: RocketTileAttachParams => tp.copy(crossingParams = tp.crossingParams.copy(
      master = SameBinaryMonitoredMasterPortParams(tp.tileParams.tileId, tp.crossingParams.master)))
    case tp: boom.v3.common.BoomTileAttachParams => tp.copy(crossingParams = tp.crossingParams.copy(
      master = SameBinaryMonitoredMasterPortParams(tp.tileParams.tileId, tp.crossingParams.master)))
    case other => other
  }
})

// ---------------------------------------------------------------------------------------------------------------------
// 3. Commit-trace monitor in the test harness
// ---------------------------------------------------------------------------------------------------------------------
class SameBinaryTraceMonitor(retireWidth: Int, hart: Int)
    extends BlackBox(Map("NW" -> IntParam(retireWidth), "HART" -> IntParam(hart))) with HasBlackBoxInline {
  val io = IO(new Bundle {
    val clock     = Input(Clock())
    val reset     = Input(Bool())
    val valid     = Input(UInt(retireWidth.W))
    val exception = Input(UInt(retireWidth.W))
    val iaddr     = Input(UInt((64 * retireWidth).W))
    val insn      = Input(UInt((32 * retireWidth).W))
  })
  setInline("SameBinaryTraceMonitor.v",
    """// SameBinaryTraceMonitor - simulation-only committed-instruction counts from the trace port (same_binary_compare)
      |// Counts slots with valid && !exception whose PC lies in [+sb_prog_base, +sb_prog_base + +sb_prog_size).
      |// Loads: LOAD / LOAD-FP / LR / c.lw c.ld c.fld c.lwsp c.ldsp c.fldsp; stores: STORE / STORE-FP / SC / c.sw c.sd
      |// c.fsd c.swsp c.sdsp c.fsdsp; AMOs counted apart. Snapshot at the last committed store or AMO (= tohost store).
      |module SameBinaryTraceMonitor #(parameter NW = 1, parameter HART = 0) (
      |  input              clock,
      |  input              reset,
      |  input  [NW-1:0]    valid,
      |  input  [NW-1:0]    exception,
      |  input  [64*NW-1:0] iaddr,
      |  input  [32*NW-1:0] insn
      |);
      |  reg [63:0] prog_base, prog_size, cycle;
      |  reg [63:0] instr_count, load_count, store_count, amo_count, outside_count, exception_count;
      |  reg [63:0] snap_instr, snap_loads, snap_stores, snap_amos, snap_cycle, snap_pc, first_cycle, first_pc;
      |  reg        seen_first, seen_store;
      |  reg [63:0] slot_pc;
      |  reg [31:0] slot_insn;
      |  reg [2:0]  kind;
      |  integer    slot;
      |  // {amo, store, load}
      |  function [2:0] mem_kind;
      |    input [31:0] word;
      |    begin
      |      mem_kind = 3'b000;
      |      if (word[1:0] == 2'b11) begin
      |        case (word[6:0])
      |          7'b0000011, 7'b0000111: mem_kind = 3'b001;
      |          7'b0100011, 7'b0100111: mem_kind = 3'b010;
      |          7'b0101111: begin
      |            if (word[31:27] == 5'b00010)      mem_kind = 3'b001;   // LR
      |            else if (word[31:27] == 5'b00011) mem_kind = 3'b010;   // SC
      |            else                              mem_kind = 3'b100;   // AMO*
      |          end
      |          default: mem_kind = 3'b000;
      |        endcase
      |      end else begin
      |        case ({word[1:0], word[15:13]})
      |          5'b00001, 5'b00010, 5'b00011, 5'b10001, 5'b10010, 5'b10011: mem_kind = 3'b001;
      |          5'b00101, 5'b00110, 5'b00111, 5'b10101, 5'b10110, 5'b10111: mem_kind = 3'b010;
      |          default: mem_kind = 3'b000;
      |        endcase
      |      end
      |    end
      |  endfunction
      |  initial begin
      |    if (!$value$plusargs("sb_prog_base=%h", prog_base)) prog_base = 64'h80000000;
      |    if (!$value$plusargs("sb_prog_size=%h", prog_size)) prog_size = 64'h10000000;
      |    cycle = 0; instr_count = 0; load_count = 0; store_count = 0; amo_count = 0; outside_count = 0;
      |    exception_count = 0; snap_instr = 0; snap_loads = 0; snap_stores = 0; snap_amos = 0; snap_cycle = 0;
      |    snap_pc = 0; first_cycle = 0; first_pc = 0; seen_first = 1'b0; seen_store = 1'b0;
      |  end
      |  always @(posedge clock) begin
      |    if (!reset) begin
      |      cycle = cycle + 64'd1;
      |      for (slot = 0; slot < NW; slot = slot + 1) begin
      |        if (valid[slot] && exception[slot]) exception_count = exception_count + 64'd1;
      |        if (valid[slot] && !exception[slot]) begin
      |          slot_pc   = iaddr[slot*64 +: 64];
      |          slot_insn = insn[slot*32 +: 32];
      |          if (slot_pc >= prog_base && slot_pc < prog_base + prog_size) begin
      |            kind = mem_kind(slot_insn);
      |            instr_count = instr_count + 64'd1;
      |            if (kind[0]) load_count  = load_count  + 64'd1;
      |            if (kind[1]) store_count = store_count + 64'd1;
      |            if (kind[2]) amo_count   = amo_count   + 64'd1;
      |            if (!seen_first) begin seen_first = 1'b1; first_cycle = cycle; first_pc = slot_pc; end
      |            if (kind[1] || kind[2]) begin
      |              seen_store = 1'b1; snap_instr = instr_count; snap_loads = load_count; snap_stores = store_count;
      |              snap_amos = amo_count; snap_cycle = cycle; snap_pc = slot_pc;
      |            end
      |          end else begin
      |            outside_count = outside_count + 64'd1;
      |          end
      |        end
      |      end
      |    end
      |  end
      |  final begin
      |    $display("SB trace_hart=%0d", HART);
      |    $display("SB trace_retire_width=%0d", NW);
      |    $display("SB committed_instr=%0d", snap_instr);
      |    $display("SB committed_loads=%0d", snap_loads);
      |    $display("SB committed_stores=%0d", snap_stores);
      |    $display("SB committed_amos=%0d", snap_amos);
      |    $display("SB end_found=%0d", seen_store);
      |    $display("SB end_cycle=%0d", snap_cycle);
      |    $display("SB end_pc=%h", snap_pc);
      |    $display("SB program_start_cycle=%0d", first_cycle);
      |    $display("SB program_start_pc=%h", first_pc);
      |    $display("SB retired_instr_total=%0d", instr_count);
      |    $display("SB retired_loads_total=%0d", load_count);
      |    $display("SB retired_stores_total=%0d", store_count);
      |    $display("SB retired_outside_window=%0d", outside_count);
      |    $display("SB trace_exceptions=%0d", exception_count);
      |    $display("SB trace_cycles=%0d", cycle);
      |  end
      |endmodule
      |""".stripMargin)
}

class WithSameBinaryTraceMonitor extends HarnessBinder({
  case (th: HasHarnessInstantiators, port: TracePort, chipId: Int) => {
    port.io.traces.zipWithIndex.foreach { case (tileTrace, hart) =>
      val insns = tileTrace.trace.insns
      val monitor = Module(new SameBinaryTraceMonitor(insns.size, hart))
      monitor.io.clock     := tileTrace.clock
      monitor.io.reset     := tileTrace.reset
      monitor.io.valid     := VecInit(insns.map(_.valid)).asUInt
      monitor.io.exception := VecInit(insns.map(_.exception)).asUInt
      monitor.io.iaddr     := Cat(insns.reverse.map(i => i.iaddr.pad(64)(63, 0)))   // slot 0 in the low 64 bits
      monitor.io.insn      := Cat(insns.reverse.map(i => i.insn.pad(32)(31, 0)))
    }
  }
})

// ---------------------------------------------------------------------------------------------------------------------
// Everything a way needs, in one fragment: trace port + trace monitor + TL monitor + UART stub
// (put it LEFT of the core fragment, e.g. WithNHugeCores / WithNMediumBooms, so the tile edits see the tiles)
// ---------------------------------------------------------------------------------------------------------------------
class WithSameBinaryMeasurement(uartBase: BigInt = 0x10000000L) extends Config(
  new WithSameBinaryTraceMonitor ++
  new WithSameBinaryTLMonitor ++
  new WithSameBinaryUartStub(uartBase) ++
  new chipyard.config.WithTraceIO)
