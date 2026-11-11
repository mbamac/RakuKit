#!/usr/bin/perl
# Reproduces the files in Tests/Vectors/numbers/: small programs about
# numbers and strings with the output (or the error) the reference
# implementation gives them.
#
# Every scripts/vectors/numbers/NAME.programs is a list of programs, one per
# line: blank lines and lines starting with # are ignored; a line is
#
#   PROGRAM                    run in the reference implementation, whose
#                              output or error becomes the expectation;
#   PROGRAM <TAB> => OUTPUT    the expectation is given by hand, where the
#                              language deliberately differs from the
#                              reference (OUTPUT escaped as below);
#   PROGRAM <TAB> !! MESSAGE   an error whose message starts with MESSAGE,
#                              by hand.
#
# Each program runs in both front-ends of the reference implementation,
# with a time limit, in a private home directory. The two have to agree on
# the output, the exit code and the message of an error; a program on which
# they disagree is reported on the standard error and left out, and the
# script exits with a non-zero status.
#
# The output file NAME.txt has one vector per line, fields separated by a
# tab, with a backslash, a tab and a line end written \\, \t and \n:
#
#   ok  <TAB> PROGRAM <TAB> OUTPUT
#   err <TAB> PROGRAM <TAB> OUTPUT BEFORE THE ERROR <TAB> MESSAGE
#   errp <TAB> PROGRAM <TAB> OUTPUT BEFORE THE ERROR <TAB> START OF THE MESSAGE
#
# Usage: scripts/vectors/number-vectors.pl [NAME ...]    (default: all)

use strict;
use warnings;
use File::Basename qw(dirname);
use File::Path qw(make_path remove_tree);
use File::Spec;
use File::Temp qw(tempdir);
use JSON::PP;

my $root = File::Spec->rel2abs(File::Spec->catdir(dirname($0), '..', '..'));
my $raku = "$root/tools/rakudo/bin/raku";
my $sources = "$root/scripts/vectors/numbers";
my $target = "$root/Tests/Vectors/numbers";
my $limit = 20;

binmode(STDERR, ':encoding(UTF-8)');
die "number-vectors: reference implementation not found: $raku\n" unless -x $raku;
make_path($target);
my $work = tempdir('number-vectors.XXXXXX', TMPDIR => 1, CLEANUP => 1);
make_path("$work/home");

# Runs a program in one front-end; returns the exit code, the output and the
# message of the exception, when there is one.
sub run_program {
	my ($frontend, $program) = @_;
	my $file = "$work/program.raku";
	open(my $out, '>:encoding(UTF-8)', $file) or die "cannot write $file: $!\n";
	print {$out} $program, "\n";
	close($out);
	my $pid = fork();
	die "fork failed: $!\n" unless defined $pid;
	if ($pid == 0) {
		open(STDIN, '<', '/dev/null');
		open(STDOUT, '>', "$work/stdout");
		open(STDERR, '>', "$work/stderr");
		$ENV{HOME} = "$work/home";
		$ENV{RAKU_LANGUAGE_VERSION} = 'v6.d';
		$ENV{RAKUDO_RAKUAST} = $frontend;
		$ENV{RAKU_EXCEPTIONS_HANDLER} = 'JSON';
		alarm($limit);
		exec($raku, $file) or exit(127);
	}
	waitpid($pid, 0);
	my $status = $?;
	my $code = $status & 127 ? 128 + ($status & 127) : $status >> 8;
	my $stdout = slurp("$work/stdout");
	my $message;
	if ($code != 0) {
		for my $line (split /\n/, slurp("$work/stderr")) {
			next unless $line =~ /^\{"/;
			my $decoded = eval { JSON::PP->new->decode($line) };
			next unless $decoded;
			for my $class (keys %$decoded) {
				$message = $decoded->{$class}{message} if ref $decoded->{$class} eq 'HASH';
			}
		}
	}
	return ($code, $stdout, $message);
}

sub slurp {
	my ($path) = @_;
	open(my $in, '<:encoding(UTF-8)', $path) or return '';
	local $/;
	my $text = <$in>;
	close($in);
	return defined $text ? $text : '';
}

sub escape {
	my ($text) = @_;
	$text =~ s/\\/\\\\/g;
	$text =~ s/\t/\\t/g;
	$text =~ s/\n/\\n/g;
	return $text;
}

sub first_line {
	my ($text) = @_;
	my ($line) = split /\n/, $text, 2;
	return defined $line ? $line : '';
}

my @names = @ARGV;
if (!@names) {
	opendir(my $directory, $sources) or die "cannot read $sources: $!\n";
	@names = sort map { /^(.*)\.programs$/ ? $1 : () } readdir($directory);
	closedir($directory);
}

my $problems = 0;
for my $name (@names) {
	my $input = "$sources/$name.programs";
	open(my $in, '<:encoding(UTF-8)', $input) or die "cannot read $input: $!\n";
	my @vectors;
	my $number = 0;
	while (my $line = <$in>) {
		$number++;
		chomp $line;
		next if $line =~ /^\s*$/ || $line =~ /^#/;
		if ($line =~ /^(.*?)\t=> ?(.*)$/) {
			push @vectors, join("\t", 'ok', escape($1), $2);
			next;
		}
		if ($line =~ /^(.*?)\t!! ?(.*)$/) {
			push @vectors, join("\t", 'errp', escape($1), '', escape($2));
			next;
		}
		my ($code1, $stdout1, $message1) = run_program(1, $line);
		my ($code0, $stdout0, $message0) = run_program(0, $line);
		if ($code1 == 127 || $code0 == 127) {
			die "number-vectors: cannot run $raku\n";
		}
		if ($code1 != $code0 || $stdout1 ne $stdout0 || (defined $message1 ? $message1 : '') ne (defined $message0 ? $message0 : '')) {
			print STDERR "number-vectors: $name:$number: the front-ends disagree: $line\n";
			$problems++;
			next;
		}
		if ($code1 == 0) {
			push @vectors, join("\t", 'ok', escape($line), escape($stdout1));
		} elsif (defined $message1) {
			push @vectors, join("\t", 'err', escape($line), escape($stdout1), escape(first_line($message1)));
		} else {
			print STDERR "number-vectors: $name:$number: exit code $code1 without an exception: $line\n";
			$problems++;
		}
	}
	close($in);
	open(my $out, '>:encoding(UTF-8)', "$target/$name.txt") or die "cannot write $target/$name.txt: $!\n";
	print {$out} "# Written by scripts/vectors/number-vectors.pl from scripts/vectors/numbers/$name.programs\n";
	print {$out} "$_\n" for @vectors;
	close($out);
}
exit($problems ? 1 : 0);
