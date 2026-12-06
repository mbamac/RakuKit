#!/usr/bin/perl
# Reproduces the files in Tests/Vectors/programs/: small programs with the
# output, the exception class and the message the reference implementation
# gives them.
#
# Two kinds of program lists are read from scripts/vectors/programs/:
#
#   NAME.programs   programs run through the library API; the expectation is
#                   the output and, when the program fails, the class and
#                   the first line of the message of the exception;
#   NAME.cli        programs run through the command-line tool; the
#                   expectation is the standard output, the first line of
#                   the standard error and the exit code.
#
# In both kinds a line is a program, one per line: blank lines and lines
# starting with # are ignored. In a .programs file a line may also be
#
#   PROGRAM <TAB> => OUTPUT                   the output given by hand, where
#                                             the language deliberately
#                                             differs from the reference;
#   PROGRAM <TAB> !! CLASS <TAB> MESSAGE [<TAB> OUTPUT]
#                                             a failure given by hand: the
#                                             class, the start of the first
#                                             line of the message, and the
#                                             output printed before it.
#
# (OUTPUT is escaped as below.) An exception that is a group (X::Comp::Group)
# is replaced by the first exception inside it, the way a program meets its
# first compile error; the suffix of a role (+{X::Comp}) is dropped from a
# class name.
#
# Each program runs in both front-ends of the reference implementation,
# with a time limit, in a private home directory, with the working directory
# inside t/. The two have to agree on everything that goes into the
# expectation; a program on which they disagree is reported on the standard
# error and left out, and the script exits with a non-zero status.
#
# The output file NAME.txt has one vector per line, fields separated by a
# tab, with a backslash, a tab and a line end written \\, \t and \n:
#
#   ok   <TAB> PROGRAM <TAB> OUTPUT
#   err  <TAB> PROGRAM <TAB> OUTPUT BEFORE THE ERROR <TAB> CLASS <TAB> MESSAGE
#   errp <TAB> PROGRAM <TAB> OUTPUT BEFORE THE ERROR <TAB> CLASS <TAB> START OF THE MESSAGE
#   cli  <TAB> PROGRAM <TAB> STDOUT <TAB> FIRST LINE OF STDERR <TAB> EXIT CODE
#
# Usage: scripts/vectors/program-vectors.pl [NAME ...]    (default: all)

use strict;
use warnings;
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Spec;
use JSON::PP;

my $root = File::Spec->rel2abs(File::Spec->catdir(dirname($0), '..', '..'));
my $raku = "$root/tools/rakudo/bin/raku";
my $sources = "$root/scripts/vectors/programs";
# VECTORS_TARGET redirects the output, to compare it with the files kept.
my $target = $ENV{VECTORS_TARGET} // "$root/Tests/Vectors/programs";
my $limit = 20;

binmode(STDERR, ':encoding(UTF-8)');
die "program-vectors: reference implementation not found: $raku\n" unless -x $raku;
make_path($target);
# The working directory is inside t/, so that no cache of precompiled
# modules lands in the project directory.
my $scratch = "$root/t/program-vectors-work.$$";
make_path("$scratch/home");
END {
	# system() would replace the exit code of the script.
	local $?;
	if (defined $scratch && -d $scratch) {
		system('rm', '-r', '-f', $scratch);
	}
}

sub slurp {
	my ($path) = @_;
	open(my $in, '<:encoding(UTF-8)', $path) or return '';
	local $/;
	my $text = <$in>;
	close($in);
	return defined $text ? $text : '';
}

# Runs the reference implementation on a program in one front-end; returns
# the exit code, the output and the standard error.
sub run_raku {
	my ($frontend, $program, $json) = @_;
	my $bytes = $program;
	utf8::encode($bytes);
	my $pid = fork();
	die "fork failed: $!\n" unless defined $pid;
	if ($pid == 0) {
		chdir($scratch) or exit(127);
		open(STDIN, '<', '/dev/null');
		open(STDOUT, '>', "$scratch/stdout");
		open(STDERR, '>', "$scratch/stderr");
		$ENV{HOME} = "$scratch/home";
		$ENV{RAKU_LANGUAGE_VERSION} = 'v6.d';
		$ENV{RAKUDO_RAKUAST} = $frontend;
		if ($json) {
			$ENV{RAKU_EXCEPTIONS_HANDLER} = 'JSON';
		}
		alarm($limit);
		exec($raku, '-e', $bytes) or exit(127);
	}
	waitpid($pid, 0);
	my $status = $?;
	my $code = $status & 127 ? 128 + ($status & 127) : $status >> 8;
	return ($code, slurp("$scratch/stdout"), slurp("$scratch/stderr"));
}

# The class and the first line of the message of the exception a failed
# program threw, read from the JSON report.
sub exception_of {
	my ($frontend, $program) = @_;
	my ($code, $stdout, $stderr) = run_raku($frontend, $program, 1);
	for my $line (split /\n/, $stderr) {
		next unless $line =~ /^\{"/;
		my $decoded = eval { JSON::PP->new->decode($line) };
		next unless $decoded;
		my ($class) = keys %$decoded;
		my $body = $decoded->{$class};
		return unless ref $body eq 'HASH';
		while ($class eq 'X::Comp::Group') {
			my $inner;
			for my $list ('sorrows', 'worries') {
				if (ref $body->{$list} eq 'ARRAY' && @{$body->{$list}}) {
					$inner = $body->{$list}[0];
					last;
				}
			}
			last unless $inner;
			($class) = keys %$inner;
			$body = $inner->{$class};
		}
		$class =~ s/\+\{.*\}$//;
		my $message = defined $body->{message} ? $body->{message} : '';
		return ($class, first_line($message));
	}
	return;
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

my $problems = 0;

# One interpreter-level program: returns the vector line, or nothing.
sub program_vector {
	my ($name, $number, $program) = @_;
	my @runs;
	for my $frontend (1, 0) {
		my ($code, $stdout, $stderr) = run_raku($frontend, $program, 0);
		if ($code == 127) {
			die "program-vectors: cannot run $raku\n";
		}
		my @exception;
		if ($code != 0) {
			@exception = exception_of($frontend, $program);
		}
		push @runs, [$code, $stdout, join("\x{1}", @exception), @exception];
	}
	my ($first, $second) = @runs;
	for my $index (0 .. 2) {
		if ($first->[$index] ne $second->[$index]) {
			print STDERR "program-vectors: $name:$number: the front-ends disagree: $program\n";
			$problems++;
			return;
		}
	}
	my ($code, $stdout, undef, $class, $message) = @$first;
	if ($code == 0) {
		return join("\t", 'ok', escape($program), escape($stdout));
	}
	if (!defined $class) {
		print STDERR "program-vectors: $name:$number: exit code $code without an exception report: $program\n";
		$problems++;
		return;
	}
	return join("\t", 'err', escape($program), escape($stdout), $class, escape($message));
}

# One command-line program: returns the vector line, or nothing.
sub cli_vector {
	my ($name, $number, $program) = @_;
	my @runs;
	for my $frontend (1, 0) {
		my ($code, $stdout, $stderr) = run_raku($frontend, $program, 0);
		if ($code == 127) {
			die "program-vectors: cannot run $raku\n";
		}
		push @runs, [$code, $stdout, first_line($stderr)];
	}
	my ($first, $second) = @runs;
	for my $index (0 .. 2) {
		if ($first->[$index] ne $second->[$index]) {
			print STDERR "program-vectors: $name:$number: the front-ends disagree: $program\n";
			$problems++;
			return;
		}
	}
	my ($code, $stdout, $stderr) = @$first;
	return join("\t", 'cli', escape($program), escape($stdout), escape($stderr), $code);
}

my @names = @ARGV;
if (!@names) {
	opendir(my $directory, $sources) or die "cannot read $sources: $!\n";
	@names = sort map { /^(.*\.(?:programs|cli))$/ ? $1 : () } readdir($directory);
	closedir($directory);
} else {
	@names = map { -e "$sources/$_" ? $_ : ("$_.programs") } @names;
}

for my $file (@names) {
	my ($name, $kind) = $file =~ /^(.*)\.(programs|cli)$/ or die "program-vectors: not a list: $file\n";
	my $input = "$sources/$file";
	open(my $in, '<:encoding(UTF-8)', $input) or die "cannot read $input: $!\n";
	my @vectors;
	my $number = 0;
	while (my $line = <$in>) {
		$number++;
		chomp $line;
		next if $line =~ /^\s*$/ || $line =~ /^#/;
		if ($kind eq 'programs' && $line =~ /^(.*?)\t=> ?(.*)$/) {
			push @vectors, join("\t", 'ok', escape($1), $2);
			next;
		}
		if ($kind eq 'programs' && $line =~ /^(.*?)\t!! ?([^\t]*)\t([^\t]*)(?:\t(.*))?$/) {
			push @vectors, join("\t", 'errp', escape($1), defined $4 ? $4 : '', $2, escape($3));
			next;
		}
		my $vector = $kind eq 'programs' ? program_vector($name, $number, $line) : cli_vector($name, $number, $line);
		push @vectors, $vector if defined $vector;
	}
	close($in);
	open(my $out, '>:encoding(UTF-8)', "$target/$name.txt") or die "cannot write $target/$name.txt: $!\n";
	print {$out} "# Written by scripts/vectors/program-vectors.pl from scripts/vectors/programs/$file\n";
	print {$out} "$_\n" for @vectors;
	close($out);
}
exit($problems ? 1 : 0);
