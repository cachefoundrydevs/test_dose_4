
// test_dose_4: the minimal core with the L1 D-cache shape of DefaultConfig (64 KB, 4-way, 64 B)
class MinimalL1D64Config(n: Int = 1) extends Config(
  WithNKBL1D(64, ways = 4)
    ++ new MinimalConfig(n)
)
