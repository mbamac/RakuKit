#!/usr/bin/perl
# run-limited.pl - run a command in its own process group with a time limit and
# a memory limit.
#
# Usage: run-limited.pl seconds home command [argument...]
#
# Environment:
#   RUN_LIMITED_MEMORY  megabytes that the whole group may use together
#                       (default 2048; 0 - no limit)
#
# The command runs with HOME set to "home" (only for the command: perl itself
# may be found through the caller's HOME) and inherits standard input, output
# and error. When it is still running after "seconds", the whole process group
# that this script started is stopped: TERM first, then KILL for whatever is
# left after two seconds. Nothing outside that group is touched, so processes
# that the command spawned do not outlive it, and processes of other runs do
# not die with it.
#
# A time limit does not protect the machine: a program that loops while it
# allocates can take all the memory there is, compressed and swapped, long
# before the time is up. So the memory of the group is added up ten times a
# second, and when it is over the limit the group is stopped with KILL at once,
# since every further second costs gigabytes; a line on standard error says so.
# "ulimit -v" is no help, the system does not enforce it.
#
# Exit status: that of the command; 128 + n when a signal n ended it; 142 when
# the time limit stopped it; 140 when the memory limit did; 127 when it could
# not be started; 2 for usage.
use strict;
use warnings;
use POSIX ();
use Time::HiRes qw(sleep time);

my ($LIMIT, $HOME, @COMMAND) = @ARGV;
if (!defined $LIMIT || $LIMIT !~ /^[0-9]+$/ || !defined $HOME || !@COMMAND) {
	print STDERR "usage: run-limited.pl seconds home command [argument...]\n";
	exit 2;
}
my $MEMORY = $ENV{RUN_LIMITED_MEMORY};
$MEMORY = 2048 if !defined $MEMORY || $MEMORY eq '';
if ($MEMORY !~ /^[0-9]+$/) {
	print STDERR "run-limited.pl: RUN_LIMITED_MEMORY must be a number of megabytes\n";
	exit 2;
}

$ENV{HOME} = $HOME;

my $PID = fork();
die "run-limited.pl: cannot fork: $!\n" unless defined $PID;
if ($PID == 0) {
	POSIX::setpgid(0, 0);
	{ exec @COMMAND; }
	print STDERR "run-limited.pl: cannot run $COMMAND[0]: $!\n";
	POSIX::_exit(127);
}
# Both sides set the group so that no kill can come before it exists; the
# parent's call fails harmlessly once the child has executed the command.
POSIX::setpgid($PID, $PID);

my $REAPED = 0;
my $STATUS = 0;

sub reap {
	my ($flags) = @_;
	return 1 if $REAPED;
	my $done = waitpid($PID, $flags);
	if ($done == $PID) {
		$REAPED = 1;
		$STATUS = $?;
		return 1;
	}
	return 0;
}

sub group_alive {
	return kill(0, -$PID) ? 1 : 0;
}

# stop_group - TERM, a short wait, then KILL; the group is the one started here.
sub stop_group {
	kill('TERM', -$PID);
	my $until = time + 2;
	while (time < $until) {
		reap(POSIX::WNOHANG());
		last if $REAPED && !group_alive();
		sleep(0.05);
	}
	kill('KILL', -$PID);
	reap(0);
}

for my $name (qw(INT TERM HUP)) {
	$SIG{$name} = sub {
		stop_group();
		exit(128 + POSIX::SIGINT()) if $name eq 'INT';
		exit(128 + ($name eq 'TERM' ? POSIX::SIGTERM() : POSIX::SIGHUP()));
	};
}

# group_memory - megabytes in use by the processes of the group together, or
# undef when the system does not tell. The kernel is asked directly (the call
# behind libproc), because "ps" may not run inside a sandbox, where most trial
# programs do. The figure is the physical footprint, which unlike the resident
# size counts what has been compressed or swapped out.
sub group_memory {
	return undef if $^O ne 'darwin';
	my ($PROC_INFO, $LIST_PIDS, $PID_RUSAGE, $OF_GROUP) = (336, 1, 9, 2);
	my $pids = "\0" x 4096;
	my $bytes = syscall($PROC_INFO, $LIST_PIDS, $OF_GROUP, $PID, 0, $pids, length $pids);
	return undef if $bytes <= 0;
	my $sum = 0;
	for my $member (grep { $_ > 0 } unpack('l*', substr($pids, 0, $bytes))) {
		# struct rusage_info_v0: 16 bytes of UUID, then eight 64-bit fields,
		# the footprint last. A process that is gone by now adds nothing.
		my $usage = "\0" x 512;
		next if syscall($PROC_INFO, $PID_RUSAGE, $member, 0, 0, $usage, 0) != 0;
		$sum += (unpack('x16 Q8', $usage))[7];
	}
	return $sum / 2**20;
}

my $DEADLINE = time + $LIMIT;
my $LOOK = time + 0.1;
while (!reap(POSIX::WNOHANG())) {
	if (time >= $DEADLINE) {
		stop_group();
		exit 142;
	}
	if ($MEMORY > 0 && time >= $LOOK) {
		my $used = group_memory();
		if (defined $used && $used > $MEMORY) {
			kill('KILL', -$PID);
			reap(0);
			printf STDERR "run-limited.pl: stopped, %d MB in use and the limit is %d MB\n", $used, $MEMORY;
			exit 140;
		}
		$LOOK = time + 0.1;
	}
	sleep(0.02);
}

# The command ended on its own. Anything it left running in the group is not
# waited for, but it must not outlive the run either.
if (group_alive()) {
	kill('KILL', -$PID);
}
if (POSIX::WIFSIGNALED($STATUS)) {
	exit(128 + POSIX::WTERMSIG($STATUS));
}
exit(POSIX::WEXITSTATUS($STATUS));
