# usage: perl portcheck.pl tb.sv file1.sv file2.v ...
# For each instantiation "modname #( .P(..) ) inst ( .port(..) )" in tb, check module exists in given files and
# every named parameter/port exists in its header; also report header ports NOT connected.
use strict; use warnings;
my ($tb, @files) = @ARGV;
my %mods;
for my $f (@files) {
  open my $h, '<', $f or die "$f"; local $/; my $t = <$h>; close $h;
  $t =~ s{//[^\n]*}{}g; $t =~ s{/\*.*?\*/}{}gs;
  while ($t =~ /\bmodule\s+(\w+)\s*(?:import[^;]*;\s*)*(#\s*\((.*?)\)\s*)?\((.*?)\)\s*;/gs) {
    my ($m, $par, $ports) = ($1, $3 // '', $4);
    my (%p, %q);
    for my $d (split /,/, $par) { $p{$1} = 1 if $d =~ /(\w+)\s*(?:=|$)/s && $d =~ /(\w+)\s*=/; }
    for my $d (split /,/, $ports) { $q{$1} = 1 if $d =~ /(\w+)\s*(\[[^\]]*\]\s*)*$/s; }
    $mods{$m} = { file => $f, params => \%p, ports => \%q };
  }
}
open my $h, '<', $tb or die; local $/; my $t = <$h>; close $h;
$t =~ s{//[^\n]*}{}g;
my $bad = 0;
while ($t =~ /^\s*(\w+)\s*#\s*\((.*?)\)\s*(\w+)\s*\((.*?)\);/gms) {
  my ($m, $par, $inst, $ports) = ($1, $2, $3, $4);
  unless ($mods{$m}) { print "MISSING MODULE $m ($inst)\n"; $bad++; next; }
  my %used;
  while ($par =~ /\.(\w+)\s*\(/g) { unless ($mods{$m}{params}{$1}) { print "$m/$inst: unknown parameter $1\n"; $bad++; } }
  while ($ports =~ /\.(\w+)\s*\(/g) { $used{$1}=1; unless ($mods{$m}{ports}{$1}) { print "$m/$inst: unknown port $1\n"; $bad++; } }
  my @un = grep { !$used{$_} } sort keys %{$mods{$m}{ports}};
  printf "%-26s %-22s ok: %d ports connected, header has %d%s  [%s]\n", $m, $inst, scalar(keys %used), scalar(keys %{$mods{$m}{ports}}), (@un ? ", NOT connected: @un" : ""), $mods{$m}{file} =~ s{.*/}{}r;
}
print $bad ? "FAIL: $bad problems\n" : "PASS: all instantiated modules, parameters and ports exist\n";
