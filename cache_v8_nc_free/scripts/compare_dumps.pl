#!/usr/bin/perl
# compare_dumps.pl REF_DUMP NEW_DUMP [BELOW_CYCLE]
# With BELOW_CYCLE only the lines of cycles < BELOW_CYCLE are compared (used when a run was cut by a time limit).
# Compares two pin dumps of tb_nc_free_equiv ("<cycle> <group> <hex>" lines) line by line.
# First line printed: "IDENTICAL <n> lines (last cycle <c>)" (exit 0) or "DIFFER at line <k>, cycle <c>" (exit 1),
# then, on a difference, the ten lines before it and the twenty lines from it on, of both files.
use strict;
use warnings;

die "usage: compare_dumps.pl REF_DUMP NEW_DUMP [BELOW_CYCLE]\n" unless @ARGV == 2 || @ARGV == 3;
my $below = @ARGV == 3 ? $ARGV[2] : undef;
sub keep { my ($line) = @_; return $line unless defined $below && defined $line; my ($c) = $line =~ /^(\d+)/; return (defined $c && $c < $below) ? $line : undef; }
open(my $ref_fh, '<', $ARGV[0]) or do { print "DIFFER: cannot read $ARGV[0]\n"; exit 1; };
open(my $new_fh, '<', $ARGV[1]) or do { print "DIFFER: cannot read $ARGV[1]\n"; exit 1; };
my @history;            # last ten equal lines
my $line_number = 0;
my $last_cycle  = -1;
while (1) {
    my $ref_line = keep(scalar <$ref_fh>);
    my $new_line = keep(scalar <$new_fh>);
    last if !defined $ref_line && !defined $new_line;
    $line_number++;
    if (!defined $ref_line || !defined $new_line || $ref_line ne $new_line) {
        my $shown = defined $ref_line ? $ref_line : (defined $new_line ? $new_line : '');
        my ($cycle) = $shown =~ /^(\d+)/;
        $cycle = 'end of file' unless defined $cycle;
        print "DIFFER at line $line_number, cycle $cycle\n";
        print "---- equal lines before it ----\n", @history;
        print "---- reference from here ----\n";
        for my $k (1 .. 20) { last unless defined $ref_line; print substr($ref_line, 0, 300), (length($ref_line) > 300 ? "...\n" : ''); $ref_line = <$ref_fh>; }
        print "---- new from here ----\n";
        for my $k (1 .. 20) { last unless defined $new_line; print substr($new_line, 0, 300), (length($new_line) > 300 ? "...\n" : ''); $new_line = <$new_fh>; }
        exit 1;
    }
    ($last_cycle) = $ref_line =~ /^(\d+)/;
    push @history, (length($ref_line) > 300 ? substr($ref_line, 0, 300) . "...\n" : $ref_line);
    shift @history if @history > 10;
}
if ($line_number == 0) { print "DIFFER: both dumps are empty\n"; exit 1; }
print "IDENTICAL $line_number lines (last cycle $last_cycle)\n";
exit 0;
