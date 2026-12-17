// =====================================================================================================================
// SameBinaryBoomConfigs.scala - way 7 (SonicBOOM v3) of same_binary_compare: Chipyard configs, L1D 64 KB / 4 / 64 B
// =====================================================================================================================
// Installed by common/chipyard/build_sim.sh into the Chipyard work copy as
//   generators/chipyard/src/main/scala/samebinary/SameBinaryBoomConfigs.scala   (package chipyard, so CONFIG=<class>)
// Base = Chipyard's own MediumBoomV3Config (boom.v3.common.WithNMediumBooms(1) ++ AbstractConfig), everything else
// default. BOOM v3 = "performant, stable baseline" in Chipyard 1.15.0 (v4 configs exist too, not used here).
//
// D-cache: BOOM's own non-blocking BoomNonBlockingDCache (lsu/dcache.scala, MSHRs in lsu/mshrs.scala). Medium BOOM:
// DCacheParams(rowBits = 64, nSets = 64, nWays = 4, nMSHRs = 2, nTLBWays = 8) = 16 KB. WithBoomV3L1DShape changes
// nSets / nWays only (64 B lines = CacheBlockBytes, nMSHRs 2 kept). The rocket fragments WithL1DCacheSets / -Ways match
// only RocketTileAttachParams, hence the BOOM-specific fragment below (same form as Chipyard's TileFragments).
//
// Shape: 64 KB / 4 ways / 64 B = 256 sets. The BOOM LSU sends PHYSICAL addresses to the D-cache (lsu.scala:
// dmem_req.bits.addr := exe_tlb_paddr), so more than 4 KB per way is not an aliasing problem, and lsu/dcache.scala has
// no set-count require (the "nSets 2-64" remark in config-mixins.scala is a comment of the CS152 configs; the hard
// require nSets <= 64 is for the ICache). Not proven by a run: if BOOM misbehaves with 256 sets, use
// SameBinaryMediumBoom16WayConfig (64 sets x 16 ways = 64 KB, 4 KB per way). VM stays on (default BOOM).
// =====================================================================================================================
package chipyard

import org.chipsalliance.cde.config.Config
import freechips.rocketchip.subsystem.{InSubsystem, TilesLocated}

/** Sets / ways of the L1 D-cache of every BOOM v3 tile (stand LEFT of WithN*Booms). */
class WithBoomV3L1DShape(sets: Int, ways: Int) extends Config((site, here, up) => {
  case TilesLocated(InSubsystem) => up(TilesLocated(InSubsystem), site) map {
    case tp: boom.v3.common.BoomTileAttachParams => tp.copy(tileParams = tp.tileParams.copy(
      dcache = tp.tileParams.dcache.map(_.copy(nSets = sets, nWays = ways))))
    case other => other
  }
})

/** Way 7 default: Medium BOOM (2-wide), L1D 64 KB / 4 / 64 B, 2 MSHRs, + measurement (trace / TL monitors, UART stub). */
class SameBinaryMediumBoomConfig extends Config(
  new chipyard.samebinary.WithSameBinaryMeasurement() ++
  new WithBoomV3L1DShape(256, 4) ++
  new boom.v3.common.WithNMediumBooms(1) ++
  new chipyard.config.AbstractConfig)

/** CI fallback: Small BOOM (1-wide; smaller model, faster C++ compile), same L1D shape. */
class SameBinarySmallBoomConfig extends Config(
  new chipyard.samebinary.WithSameBinaryMeasurement() ++
  new WithBoomV3L1DShape(256, 4) ++
  new boom.v3.common.WithNSmallBooms(1) ++
  new chipyard.config.AbstractConfig)

/** Large BOOM (3-wide, 128-bit system bus as Chipyard's LargeBoomV3Config), same L1D shape. Heavy to build. Untested. */
class SameBinaryLargeBoomConfig extends Config(
  new chipyard.samebinary.WithSameBinaryMeasurement() ++
  new WithBoomV3L1DShape(256, 4) ++
  new boom.v3.common.WithNLargeBooms(1) ++
  new chipyard.config.WithSystemBusWidth(128) ++
  new chipyard.config.AbstractConfig)

/** Fallback shape: 64 KB / 16 ways / 64 B (64 sets = 4 KB per way). Untested. */
class SameBinaryMediumBoom16WayConfig extends Config(
  new chipyard.samebinary.WithSameBinaryMeasurement() ++
  new WithBoomV3L1DShape(64, 16) ++
  new boom.v3.common.WithNMediumBooms(1) ++
  new chipyard.config.AbstractConfig)
