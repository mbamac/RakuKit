#!/usr/bin/perl
# run-limited.pl - run a command in its own process group with a time limit.
#
# Usage: run-limited.pl seconds home command [argument...]
#
# The command runs with HOME set to "home" (only for the command: perl itself
# may be found through the caller's HOME) and inherits standard input, output
# and error. When it is still running after "seconds", the whole process group
# that this script started is stopped: TERM first, then KILL for whatever is
# left after two seconds. Nothing outside that group is touched, so processes
# that the command spawned do not outlive it, and processes of other runs do
# not die with it.
#
# Exit status: that of the command; 128 + n when a signal n ended it; 142 when
# the time limit stopped it; 127 when it could not be started; 2 for usage.
use strict;
use warnings;
use POSIX ();
use Time::HiRes qw(sleep time);

my ($LIMIT, $HOME, @COMMAND) = @ARGV;
if (!defined $LIMIT || $LIMIT !~ /^[0-9]+$/ || !defined $HOME || !@COMMAND) {
	print STDERR "usage: run-limited.pl seconds home command [argument...]\n";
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

my $DEADLINE = time + $LIMIT;
while (!reap(POSIX::WNOHANG())) {
	if (time >= $DEADLINE) {
		stop_group();
		exit 142;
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
