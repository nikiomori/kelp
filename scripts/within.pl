# Runs a command for at most SECONDS; on timeout stops it and every process under it (swift test's
# swiftpm-testing-helper runs in a process group of its own, so killing the group alone left it running for days).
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
    kill 'TERM', @procs;
    sleep 3;
    kill 'KILL', grep { kill 0, $_ } @procs;
    print STDERR "timed out after $secs s; stopped " . scalar(@procs) . " processes\n";
    exit 124;
};
alarm $secs;
waitpid($pid, 0);
exit($? >> 8);
