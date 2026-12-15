# Runs a command for at most SECONDS; on timeout stops it and every process under it (swift test's
# swiftpm-testing-helper runs in a process group of its own, so killing the group alone left it running for days),
# printing first where each test process and app (the UI smoke's) stood.
# Usage: perl scripts/within.pl SECONDS command args...   (e.g. perl scripts/within.pl 900 swift test --filter X)
use strict;
my $secs = shift @ARGV;
my $pid = fork();
if ($pid == 0) { setpgrp(0, 0); exec @ARGV or die "exec: $!"; }
sub tree {
    my @all = ($_[0]);
    my %kids;
    for (`ps -Ao pid=,ppid=`) { my ($p, $pp) = split; push @{ $kids{$pp} }, $p; }
    for (my $i = 0; $i < @all; $i++) { push @all, @{ $kids{ $all[$i] } || [] }; }
    return @all;
}
$SIG{ALRM} = sub {
    my @procs = tree($pid);
    # Where a hung test process or app stands, before it goes: its log stops at what it started, not what waits.
    for my $p (@procs) {
        next unless `ps -o command= -p $p` =~ /swiftpm-testing-helper|\.xctest|KelpApp/;
        print STDERR "timed out: the stacks of $p\n", `sample $p 1 2>&1`;
    }
    kill 'TERM', @procs;
    # Up to 3 s to go, then KILL; the command, our child, is reaped first (a zombie still answers kill 0).
    for (1 .. 30) { waitpid($pid, 1); last unless grep { kill 0, $_ } @procs; select(undef, undef, undef, 0.1); }
    kill 'KILL', grep { kill 0, $_ } @procs;
    print STDERR "timed out after $secs s; stopped " . scalar(@procs) . " processes\n";
    exit 124;
};
alarm $secs;
waitpid($pid, 0);
exit($? & 127 ? 128 + ($? & 127) : $? >> 8);   # ended by a signal (a crash): failed, as the shell says it
