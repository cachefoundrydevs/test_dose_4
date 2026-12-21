// =====================================================================================================================
// SameBinaryNax.scala - way 10 of same_binary_compare: the NaxRiscv generator config + D-cache probes (new file)
// =====================================================================================================================
// In simple words: upstream's Gen64 (first block only: the simulation Verilog, not NaxRiscvSynt.v) with two changes,
// both WITHOUT editing any upstream file. config/build_sim.sh copies this file into the WORK copy as
// src/main/scala/naxriscv/sbc/SameBinaryNax.scala; 10_naxriscv/src/ is never changed.
//   1. D-cache shape: after Config.plugins(...) the DataCachePlugin's vars are set (cacheSize, wayCount), the same
//      mutation upstream's platform/asic/NaxAsicGen.scala does. lineSize stays 64 (DataCachePlugin default).
//      Default 64 KB / 4 ways = 16 KB per way: larger than a 4 KB page (VIPT index above the page offset). That is safe
//      here ONLY because the program runs in bare M-mode (no translation, no aliases); no upstream require() forbids it.
//   2. SameBinaryProbePlugin: copies of a few D-cache signals into the NaxRiscv top module, each with a FIXED name
//      (setName) and the "verilator public" attribute, so the C++ testbench reads them as topInternal-><name>.
//      Pattern: misc/PerfCsrPlugin.scala (create late, getService[DataCachePlugin], d.logic.cache.refill.push.fire,
//      .pull() of a signal inside the DataCache component). Nothing drives back into the core.
//      It also writes SBC_DCACHE_* properties into nax.h (DocPlugin) so the build can check the generated shape.
//
// Probes (all 1 bit unless noted; sampled by the testbench once per cycle before the rising edge):
//   sbDcacheRefillPush        refill.push.valid: a new refill slot is taken (= one line read will be sent)
//   sbDcacheRefillPushUnique  refill.push.unique: 1 = pushed by the STORE pipeline (store miss; it always sets True),
//                             0 = pushed by the LOAD pipeline (unique := NEED_UNIQUE, False for plain loads; LR / AMO
//                             loads ask unique and would count as store-side, the default binary has no atomics)
//   sbDcacheWritebackPush     writeback.push.valid: a victim line is written back (dirty) or flushed
//   sbDcacheLoadCmdFire       io.load.cmd fire (load pipeline entries: LSU loads incl. replays / wrong path, MMU walks)
//   sbDcacheLoadRspValid      io.load.rsp.valid, sbDcacheLoadRspRedo = valid && redo (miss, refill hit, bank busy, ...)
//   sbDcacheStoreCmdFire      io.store.cmd fire (store-queue writebacks after commit, incl. redo re-sends, IO, flush)
//   sbDcacheStoreCmdAddress   io.store.cmd.address (32 bits), sbDcacheStoreCmdData (64 bits), sbDcacheStoreCmdMask (8)
//   sbDcacheStoreCmdIo / Prefetch / Flush   the cmd flags
//   sbDcacheStoreRspRedo      io.store.rsp.valid && redo && !generationKo
//
// Generator arguments: --dcache-bytes N (default 65536)  --dcache-ways N (default 4)  --withRvc (default off)
// Example (from the NaxRiscv work copy): sbt "runMain naxriscv.sbc.SameBinaryGen64 --dcache-bytes 65536 --dcache-ways 4"
// Output: NaxRiscv.v and nax.h in the current folder (as Gen64), plus "SBC_SHAPE ..." lines on stdout.
// =====================================================================================================================
package naxriscv.sbc

import spinal.core._
import spinal.lib._
import naxriscv._
import naxriscv.compatibility._
import naxriscv.lsu.DataCachePlugin
import naxriscv.utilities._

class SameBinaryProbePlugin extends Plugin {
  val logic = create late new Area {
    val dataCache = getService[DataCachePlugin]
    val cache = dataCache.logic.cache

    // one probe = a combinational copy with a fixed name and the verilator public attribute
    def probe[T <: Data](name: String, that: T): T = {
      val copy = CombInit(that)
      copy.setName(name)
      Verilator.public(copy)
    }

    // refill / writeback slots (internal signals of the DataCache component: pulled up, as PerfCsrPlugin does)
    val refillPush       = probe("sbDcacheRefillPush",       cache.refill.push.valid.pull())
    val refillPushUnique = probe("sbDcacheRefillPushUnique", cache.refill.push.payload.unique.pull())
    val writebackPush    = probe("sbDcacheWritebackPush",    cache.writeback.push.valid.pull())

    // the D-cache ports (io of the child component, readable from here)
    val loadCmdFire      = probe("sbDcacheLoadCmdFire",      cache.io.load.cmd.fire)
    val loadRspValid     = probe("sbDcacheLoadRspValid",     cache.io.load.rsp.valid)
    val loadRspRedo      = probe("sbDcacheLoadRspRedo",      cache.io.load.rsp.valid && cache.io.load.rsp.payload.redo)
    val storeCmdFire     = probe("sbDcacheStoreCmdFire",     cache.io.store.cmd.fire)
    val storeCmdAddress  = probe("sbDcacheStoreCmdAddress",  cache.io.store.cmd.payload.address)
    val storeCmdData     = probe("sbDcacheStoreCmdData",     cache.io.store.cmd.payload.data)
    val storeCmdMask     = probe("sbDcacheStoreCmdMask",     cache.io.store.cmd.payload.mask)
    val storeCmdIo       = probe("sbDcacheStoreCmdIo",       cache.io.store.cmd.payload.io)
    val storeCmdPrefetch = probe("sbDcacheStoreCmdPrefetch", cache.io.store.cmd.payload.prefetch)
    val storeCmdFlush    = probe("sbDcacheStoreCmdFlush",    cache.io.store.cmd.payload.flush)
    val storeRspRedo     = probe("sbDcacheStoreRspRedo",
                                 cache.io.store.rsp.valid && cache.io.store.rsp.payload.redo && !cache.io.store.rsp.payload.generationKo)

    // the generated shape, for the build check (nax.h is written by DocPlugin.genC after the generation)
    val parameters = dataCache.setup.dataCacheParameters
    val doc = getService[DocPlugin]
    doc.property("SBC_DCACHE_BYTES", parameters.cacheSize)
    doc.property("SBC_DCACHE_WAYS", parameters.wayCount)
    doc.property("SBC_DCACHE_LINE_BYTES", parameters.lineSize)
    doc.property("SBC_DCACHE_REFILL_SLOTS", parameters.refillCount)
    doc.property("SBC_DCACHE_WRITEBACK_SLOTS", parameters.writebackCount)
  }
}

object SameBinaryGen64 extends App {
  var dcacheBytes = 65536
  var dcacheWays = 4
  var withRvc = false
  // minimal argument parser (no scopt needed): --dcache-bytes N --dcache-ways N --withRvc
  var argIndex = 0
  while (argIndex < args.length) {
    args(argIndex) match {
      case "--dcache-bytes" => dcacheBytes = args(argIndex + 1).toInt; argIndex += 2
      case "--dcache-ways"  => dcacheWays = args(argIndex + 1).toInt; argIndex += 2
      case "--withRvc"      => withRvc = true; argIndex += 1
      case other            => throw new IllegalArgumentException(s"SameBinaryGen64: unknown argument $other")
    }
  }
  LutInputs.set(6)

  // = Gen64.plugins (Gen.scala at 9f452d5) + the two changes described in the header
  def plugins = {
    val l = Config.plugins(
      sideChannels = false,
      xlen = 64,
      withRdTime = false,
      aluCount    = 2,
      decodeCount = 2,
      withRvc = withRvc,
      withDebug = false,
      withEmbeddedJtagTap = false,
      debugTriggers = 4,
      withFloat = false,
      withDouble = false,
      withSupervisor = true,
      withUser = true,
      lqSize = 16,
      sqSize = 16,
      asic = false
    )
    l.foreach {
      case p: DataCachePlugin => p.cacheSize = dcacheBytes; p.wayCount = dcacheWays
      case _ =>
    }
    l += new SameBinaryProbePlugin()
    l
  }

  val spinalConfig = SpinalConfig(inlineRom = true, anonymSignalPrefix = "_zz")
  spinalConfig.addTransformationPhase(new MemReadDuringWriteHazardPhase)
  spinalConfig.addTransformationPhase(new MemReadDuringWritePatcherPhase)
  spinalConfig.addTransformationPhase(new MultiPortWritesSymplifier)
  spinalConfig.includeSimulation

  val report = spinalConfig.generateVerilog(new NaxRiscv(plugins))
  val doc = report.toplevel.framework.getService[DocPlugin]
  doc.genC()

  val generated = report.toplevel.framework.getService[DataCachePlugin]
  println(s"SBC_SHAPE dcache_bytes=${generated.cacheSize} ways=${generated.wayCount} line_bytes=${generated.lineSize} " +
          s"sets=${generated.linePerWay} refill_slots=${generated.refillCount} writeback_slots=${generated.writebackCount}")
}
