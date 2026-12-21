#!/usr/bin/perl
# ======================================================================================================================
# overlay.pl - turn a WORK copy of NutShell aa012af into the way-11 build (D-cache size, UART stub, monitor hooks)
# ======================================================================================================================
# PURPOSE  Exact-anchor text edits (each anchor must occur EXACTLY ONCE in its file, else nothing is written and the
#          script fails) + two new Scala files. Never run it on 11_nutshell/src/ (the reference copy): run.sh runs it on
#          <home>/build/<CONFIG>/NutShell only. Edits (all marked "same_binary_compare"):
#            nutcore/NutCore.scala      AddressSpace.mmio += (0x1000_0000, 4 KB) so the dcache sends the UART there
#                                       uncached; the in-order dcache gets samebinary.SameBinaryShape.dcacheConfig
#                                       (totalSize = <KB>, ways = 4) instead of CacheConfig(ro = false, name = "dcache")
#            system/NutShell.scala      the MMIO crossbar gets a 4th region (0x1000_0000, 4 KB) -> SameBinaryUart16550Stub
#                                       (without it SimpleBusCrossbar1toN asserts "address decode error")
#            nutcore/mem/Cache.scala    class Cache, dcache instance only: passive taps (SameBinaryTaps.dcache)
#            nutcore/backend/seq/WBU.scala   commit taps (SameBinaryTaps.commit)
#            nutcore/backend/seq/EXU.scala   difftest trap event: hasTrap ||= sbEnd, code = sbEndCode at sbEnd
#            sim/NutShellSim.scala      one SameBinaryMonitor instance
#          New: src/main/scala/samebinary/SameBinary.scala (copy of config/SameBinary.scala) and
#               src/main/scala/samebinary/SameBinaryShape.scala (generated: the size of this config)
# INPUTS   overlay.pl <nutshell work tree> <dcache KB (power of 2)> <dcache ways (4)> <config name> <SameBinary.scala>
# OUTPUTS  the edited work tree; stdout: one line per edit ("patched <file>: <what>")
# EXAMPLE  perl config/overlay.pl ~/sbc_nutshell/build/SameBinaryNutShellConfig/NutShell 64 4 SameBinaryNutShellConfig config/SameBinary.scala
# ======================================================================================================================
use strict;
use warnings;
use File::Path qw(make_path);
use File::Copy qw(copy);

die "usage: perl overlay.pl <nutshell tree> <dcache KB> <dcache ways> <config name> <SameBinary.scala>\n" unless @ARGV == 5;
my ($tree, $kb, $ways, $cfg, $scala) = @ARGV;
my $S = "$tree/src/main/scala";
die "ERROR: $tree is not a NutShell tree (no $S/nutcore/mem/Cache.scala)\n" unless -f "$S/nutcore/mem/Cache.scala";
die "ERROR: dcache KB must be a power of 2 between 1 and 1024 (got $kb)\n" unless $kb =~ /^\d+$/ && $kb >= 1 && $kb <= 1024 && ($kb & ($kb - 1)) == 0;
die "ERROR: NutShell's Cache supports exactly 4 ways (refillInvalidWaymask), got $ways\n" unless $ways eq '4';
die "ERROR: config name must be a Scala-safe word (got $cfg)\n" unless $cfg =~ /^\w+$/;
die "ERROR: $scala not found\n" unless -f $scala;
die "ERROR: $S/samebinary exists already: the work tree was patched before (run.sh makes a fresh copy)\n" if -e "$S/samebinary";

my %text;                                         # file -> edited content (written only if every edit succeeded)
sub get { my $f = shift; return $text{$f} if exists $text{$f};
          open(my $h, '<:raw', $f) or die "ERROR: cannot read $f: $!\n"; local $/; my $t = <$h>; close $h;
          die "ERROR: $f has CR line endings (unexpected)\n" if $t =~ /\r/; $text{$f} = $t }
# edit(file, anchor, replacement, what): the anchor must occur exactly once
sub edit {
    my ($rel, $anchor, $repl, $what) = @_;
    my $f = "$S/$rel";
    my $t = get($f);
    my $n = () = $t =~ /\Q$anchor\E/g;
    die "ERROR: $rel: anchor for '$what' found $n times (need exactly 1):\n$anchor\n" unless $n == 1;
    $t =~ s/\Q$anchor\E/$repl/;
    $text{$f} = $t;
    print "patched $rel: $what\n";
}
my $M = '// same_binary_compare (work copy only)';

# ---- nutcore/NutCore.scala ----
edit('nutcore/NutCore.scala',
     "    (0x30000000L, 0x10000000L),  // internal devices, such as CLINT and PLIC\n",
     "    (0x30000000L, 0x10000000L),  // internal devices, such as CLINT and PLIC\n" .
     "    (0x10000000L, 0x00001000L),  // NS16550 stub (CVA6 CoreMark UART), uncached $M\n",
     'AddressSpace.mmio += 0x1000_0000 / 4 KB');
edit('nutcore/NutCore.scala',
     "enable = HasDcache)(CacheConfig(ro = false, name = \"dcache\"))\n",
     "enable = HasDcache)(samebinary.SameBinaryShape.dcacheConfig) $M: ${kb} KB / ${ways} ways\n",
     "in-order dcache CacheConfig -> ${kb} KB / ${ways} ways / 64 B lines");

# ---- system/NutShell.scala ----
edit('system/NutShell.scala',
     "    (Settings.getLong(\"MMIOBase\"), Settings.getLong(\"MMIOSize\")), // external devices\n",
     "    (Settings.getLong(\"MMIOBase\"), Settings.getLong(\"MMIOSize\")), // external devices\n" .
     "    (0x10000000L, 0x00001000L), // NS16550 stub $M\n",
     'MMIO crossbar region 3 = 0x1000_0000 / 4 KB');
edit('system/NutShell.scala',
     "  val extDev = mmioXbar.io.out(2)\n",
     "  val extDev = mmioXbar.io.out(2)\n" .
     "  val sbUartStub = Module(new samebinary.SameBinaryUart16550Stub) $M\n" .
     "  sbUartStub.io.in <> mmioXbar.io.out(3).toAXI4Lite\n",
     'UART stub on crossbar output 3');

# ---- nutcore/mem/Cache.scala (class Cache; the anchor exists only there, Cache_fake / Cache_dummy differ) ----
edit('nutcore/mem/Cache.scala',
     "  io.empty := !s2.io.in.valid && !s3.io.in.valid\n",
     "  io.empty := !s2.io.in.valid && !s3.io.in.valid\n" .
     "  if (cacheName == \"dcache\") { $M: passive taps for samebinary.SameBinaryMonitor\n" .
     "    samebinary.SameBinaryTaps.dcache(\n" .
     "      inFire = io.in.req.fire, inAddr = io.in.req.bits.addr, inCmd = io.in.req.bits.cmd,\n" .
     "      inWdata = io.in.req.bits.wdata, inWmask = io.in.req.bits.wmask,\n" .
     "      s2Fire = s2.io.out.fire, s2Hit = s2.io.out.bits.hit, s2Mmio = s2.io.out.bits.mmio,\n" .
     "      s2Probe = s2.io.out.bits.req.isProbe(), s2Write = s2.io.out.bits.req.isWrite(),\n" .
     "      s3Write = s3.io.in.bits.req.isWrite(),\n" .
     "      memReqFire = s3.io.mem.req.fire, memReqCmd = s3.io.mem.req.bits.cmd,\n" .
     "      memRespFire = s3.io.mem.resp.fire, memRespCmd = s3.io.mem.resp.bits.cmd,\n" .
     "      cohReqFire = io.out.coh.req.fire, cohRespFire = io.out.coh.resp.fire, cohRespCmd = io.out.coh.resp.bits.cmd)\n" .
     "  }\n",
     'dcache taps (request port, s2 -> s3, memory port, coherence port)');

# ---- nutcore/backend/seq/WBU.scala ----
edit('nutcore/backend/seq/WBU.scala',
     "  BoringUtils.addSource(falseWire, \"perfCntCondMultiCommit\")\n",
     "  BoringUtils.addSource(falseWire, \"perfCntCondMultiCommit\")\n" .
     "  samebinary.SameBinaryTaps.commit(io.in.valid && !io.in.bits.exception, io.in.valid && io.in.bits.exception, io.in.bits.decode.cf.pc, io.in.bits.decode.cf.instr) $M\n",
     'commit taps');

# ---- nutcore/backend/seq/EXU.scala ----
edit('nutcore/backend/seq/EXU.scala',
     "    difftest.hasTrap  := nutcoretrap\n    difftest.code     := io.in.bits.data.src1\n",
     "    val sbEnd = WireInit(false.B) $M: end of run from samebinary.SameBinaryMonitor\n" .
     "    BoringUtils.addSink(sbEnd, \"sbEnd\")\n" .
     "    val sbEndCode = WireInit(0.U(64.W))\n" .
     "    BoringUtils.addSink(sbEndCode, \"sbEndCode\")\n" .
     "    difftest.hasTrap  := nutcoretrap || sbEnd\n" .
     "    difftest.code     := Mux(sbEnd, sbEndCode, io.in.bits.data.src1)\n",
     'difftest trap event ends the run at sbEnd (code sbEndCode: 0 = HIT GOOD TRAP, 1 = cycle cap)');

# ---- sim/NutShellSim.scala ----
edit('sim/NutShellSim.scala',
     "  val mmio = Module(new SimMMIO)\n",
     "  val mmio = Module(new SimMMIO)\n" .
     "  val sbMonitor = Module(new samebinary.SameBinaryMonitor) $M\n",
     'one SameBinaryMonitor');

# ---- write everything ----
for my $f (sort keys %text) { open(my $h, '>:raw', $f) or die "ERROR: cannot write $f: $!\n"; print $h $text{$f}; close $h; }
make_path("$S/samebinary");
copy($scala, "$S/samebinary/SameBinary.scala") or die "ERROR: copy $scala: $!\n";
my $sets = $kb * 1024 / 64 / $ways;
open(my $o, '>:raw', "$S/samebinary/SameBinaryShape.scala") or die "ERROR: cannot write SameBinaryShape.scala: $!\n";
print $o <<"EOS";
// SameBinaryShape.scala - GENERATED by same_binary_compare/11_nutshell/config/overlay.pl for config $cfg (do not edit)
// The D-cache configuration passed to Cache(...) for the in-order dcache in nutcore/NutCore.scala (work copy only).
// NutShell's Cache: LineSize = XLEN bytes (64 B on RV64), Sets = totalSize * 1024 / LineSize / ways.
package samebinary

import nutcore.CacheConfig

object SameBinaryShape {
  val configName = "$cfg"
  val dcacheKB   = $kb
  val dcacheWays = $ways
  val lineBytes  = 64
  val sets       = dcacheKB * 1024 / lineBytes / dcacheWays   // $sets
  val dcacheConfig: CacheConfig = CacheConfig(ro = false, name = "dcache", totalSize = dcacheKB, ways = dcacheWays)
  println(s"SB_SHAPE dcache totalKB=\$dcacheKB ways=\$dcacheWays lineBytes=\$lineBytes sets=\$sets config=\$configName")
}
EOS
close $o;
print "added src/main/scala/samebinary/SameBinary.scala, SameBinaryShape.scala ($kb KB / $ways ways / 64 B, $sets sets)\n";
