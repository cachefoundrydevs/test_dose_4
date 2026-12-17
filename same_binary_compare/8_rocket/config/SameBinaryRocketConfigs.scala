// =====================================================================================================================
// SameBinaryRocketConfigs.scala - way 8 (Rocket) of same_binary_compare: Chipyard configs with an L1D of 64 KB / 4 / 64 B
// =====================================================================================================================
// Installed by common/chipyard/build_sim.sh into the Chipyard work copy as
//   generators/chipyard/src/main/scala/samebinary/SameBinaryRocketConfigs.scala   (package chipyard, so CONFIG=<class>)
// Base = Chipyard's own RocketConfig (WithNHugeCores(1) ++ AbstractConfig), everything else default.
//
// D-cache kind: WithNHugeCores sets DCacheParams(nSets = 64, nWays = 8, nMSHRs = 0) = 32 KB, and nMSHRs = 0 selects
// rocket's BLOCKING DCache (rocket/HellaCache.scala: nMSHRs == 0 -> new DCache, else NonBlockingDCache). So the default
// Chipyard Rocket uses the blocking DCache; SameBinaryRocketConfig keeps it.
//
// Shape: 64 KB / 4 ways / 64 B = 256 sets. rocket/DCache.scala has
//   require(!usingVM || tagLSB <= pgIdxBits, "D$ set size must not exceed 4 KiB")
// and 256 sets x 64 B = 16 KB per way, so the exact shape needs WithoutVM (useVM = false: no Sv39 / TLB translation;
// the default binary runs bare-metal in M-mode and never writes satp). The alternative that keeps VM is
// SameBinaryRocket16WayConfig (64 KB / 16 ways / 64 B, 64 sets = 4 KB per way).
//
// Order matters: the cache / VM fragments edit the tiles that WithNHugeCores creates, so they stand LEFT of it
// (a fragment on the wrong side matches nothing and gives no error; build_sim.sh checks the generated DTS instead).
// =====================================================================================================================
package chipyard

import org.chipsalliance.cde.config.Config

/** Way 8 default: blocking DCache 64 KB / 4 / 64 B (256 sets), no VM, + measurement (trace / TL monitors, UART stub). */
class SameBinaryRocketConfig extends Config(
  new chipyard.samebinary.WithSameBinaryMeasurement() ++
  new freechips.rocketchip.rocket.WithL1DCacheSets(256) ++
  new freechips.rocketchip.rocket.WithL1DCacheWays(4) ++
  new freechips.rocketchip.rocket.WithoutVM ++
  new freechips.rocketchip.rocket.WithNHugeCores(1) ++
  new chipyard.config.AbstractConfig)

/** Same, but the NON-blocking NBDcache with 2 MSHRs (as Chipyard's PrefetchingRocketConfig uses). Untested. */
class SameBinaryRocketNBConfig extends Config(
  new chipyard.samebinary.WithSameBinaryMeasurement() ++
  new freechips.rocketchip.rocket.WithL1DCacheNonblocking(2) ++
  new freechips.rocketchip.rocket.WithL1DCacheSets(256) ++
  new freechips.rocketchip.rocket.WithL1DCacheWays(4) ++
  new freechips.rocketchip.rocket.WithoutVM ++
  new freechips.rocketchip.rocket.WithNHugeCores(1) ++
  new chipyard.config.AbstractConfig)

/** VM kept: blocking DCache 64 KB / 16 ways / 64 B (64 sets, 4 KB per way). Untested. */
class SameBinaryRocket16WayConfig extends Config(
  new chipyard.samebinary.WithSameBinaryMeasurement() ++
  new freechips.rocketchip.rocket.WithL1DCacheSets(64) ++
  new freechips.rocketchip.rocket.WithL1DCacheWays(16) ++
  new freechips.rocketchip.rocket.WithNHugeCores(1) ++
  new chipyard.config.AbstractConfig)
