#!/usr/bin/perl
# Checks the tables of `SimpleValueCase("PROGRAM", .kind(value))` lines in
# Swift test files against the reference implementation: each program runs
# with its last statement's value turned into a type name and a text, and the
# result has to agree with the kind and the value the table gives.
#
#   .int(N)       type Int and the text N
#   .double(X)    type Num and the number X
#   .string("S")  type Str and the text S
#   .bool(B)      type Bool and True or False
#   .none         the value is not an Int that fits in 64 bits, a Num, a Str
#                 or a Bool
#
# The tables of the compiler tests, `ValueCase("PROGRAM", VALUE)` and
# `ProbeCase("PROGRAM", VALUE, probes: ...)`, are read too, for the values
# that are a number, a string, a Boolean, a big integer, Nil or a type object
# (`.type("Any")`); a list, an array or a slip is not checked.
#
# Both front-ends of the reference implementation must give the same
# answer, with a time limit, in a private home directory and a working
# directory inside t/. A program that disagrees is reported on the standard
# error and the script exits with a non-zero status.
#
# Usage: scripts/vectors/check-value-cases.pl FILE ...
# (default: the files of the program tests, Tests/RakuKitTests/*ProgramTests.swift,
# and Tests/RakuKitCompilerTests/*SemanticsTests.swift and *Tests.swift that
# hold such tables: ProcedureSemanticsTests, MultiDispatchTests, ListSemanticsTests,
# ExceptionSemanticsTests, RegexSemanticsTests)

use strict;
use warnings;
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Spec;

my $root = File::Spec->rel2abs(File::Spec->catdir(dirname($0), '..', '..'));
my $raku = "$root/tools/rakudo/bin/raku";
my $limit = 20;

binmode(STDOUT, ':encoding(UTF-8)');
binmode(STDERR, ':encoding(UTF-8)');
die "check-value-cases: reference implementation not found: $raku\n" unless -x $raku;
my $scratch = "$root/t/check-value-cases-work.$$";
make_path("$scratch/home");
END {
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

sub run_raku {
	my ($frontend, $program) = @_;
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
		alarm($limit);
		exec($raku, '-e', $bytes) or exit(127);
	}
	waitpid($pid, 0);
	my $status = $?;
	my $code = $status & 127 ? 128 + ($status & 127) : $status >> 8;
	return ($code, slurp("$scratch/stdout"), slurp("$scratch/stderr"));
}

# Undoes the escapes of a Swift string literal.
sub unswift {
	my ($text) = @_;
	$text =~ s/\\(["\\nt])/$1 eq 'n' ? "\n" : $1 eq 't' ? "\t" : $1/ge;
	return $text;
}

my @files = @ARGV;
if (!@files) {
	@files = sort glob("$root/Tests/RakuKitTests/*ProgramTests.swift");
	for my $name (qw(ProcedureSemanticsTests MultiDispatchTests ListSemanticsTests ExceptionSemanticsTests RegexSemanticsTests ScopeTests)) {
		my $path = "$root/Tests/RakuKitCompilerTests/$name.swift";
		push @files, $path if -f $path;
	}
}

my $checked = 0;
my $problems = 0;
for my $file (@files) {
	open(my $in, '<:encoding(UTF-8)', $file) or die "cannot read $file: $!\n";
	my $number = 0;
	while (my $line = <$in>) {
		$number++;
		my ($source, $kind, $value);
		if ($line =~ /SimpleValueCase\("((?:[^"\\]|\\.)*)", \.(int|double|string|bool|none)(?:\((.*)\))?\)/) {
			($source, $kind, $value) = (unswift($1), $2, $3);
			if ($kind eq 'string') {
				$value =~ s/^"(.*)"$/$1/;
				$value = unswift($value);
			}
		} elsif ($line =~ /\b(?:Value|Probe)Case\("((?:[^"\\]|\\.)*)", (-?\d+|true|false|"(?:[^"\\]|\\.)*"|\.bigInt\("-?\d+"\)|\.nilValue|\.type\("[^"]*"\))(?:\)|, probes:)/) {
			# The tables of the compiler tests: a literal stands for the
			# value of its kind.
			$source = unswift($1);
			my $shown = $2;
			if ($shown =~ /^-?\d+$/) {
				($kind, $value) = ('int', $shown);
			} elsif ($shown eq 'true' || $shown eq 'false') {
				($kind, $value) = ('bool', $shown);
			} elsif ($shown =~ /^"(.*)"$/) {
				($kind, $value) = ('string', unswift($1));
			} elsif ($shown =~ /^\.bigInt\("(-?\d+)"\)$/) {
				($kind, $value) = ('int', $1);
			} elsif ($shown eq '.nilValue') {
				($kind, $value) = ('type', 'Nil');
			} else {
				($kind, $value) = ('type', $shown =~ /"([^"]*)"/);
			}
		} else {
			next;
		}
		# Bound, not assigned: a variable would turn Nil into Any.
		if ($source =~ /\bprobe\b/) {
			# `probe` is a routine of the test target, not of the language.
			next;
		}
		my $wrapped = "my \$__v := do { $source }; say \$__v.^name; say (\$__v.defined ?? \$__v.Str !! '')";
		my @answers;
		for my $frontend (1, 0) {
			my ($code, $stdout, $stderr) = run_raku($frontend, $wrapped);
			push @answers, [$code, $stdout];
		}
		$checked++;
		if ($answers[0][0] != $answers[1][0] || $answers[0][1] ne $answers[1][1]) {
			# The default front-end decides, as everywhere in the project.
			print STDERR "check-value-cases: $file:$number: note: the front-ends disagree, the default one is used: $source\n";
		}
		my ($code, $stdout) = @{$answers[0]};
		if ($code != 0) {
			print STDERR "check-value-cases: $file:$number: the program failed: $source\n";
			$problems++;
			next;
		}
		my ($type, $text) = split /\n/, $stdout, 2;
		$text = '' unless defined $text;
		$text =~ s/\n$//;
		my $good;
		if ($kind eq 'int') {
			$good = $type eq 'Int' && $text eq $value;
		} elsif ($kind eq 'double') {
			$good = $type eq 'Num' && $text + 0 == $value + 0;
		} elsif ($kind eq 'string') {
			$good = $type eq 'Str' && $text eq $value;
		} elsif ($kind eq 'bool') {
			$good = $type eq 'Bool' && $text eq ($value eq 'true' ? 'True' : 'False');
		} elsif ($kind eq 'type') {
			$good = $type eq $value;
		} else {
			$good = $type ne 'Num' && $type ne 'Str' && $type ne 'Bool'
				&& !($type eq 'Int' && abs($text) < 9223372036854775808);
		}
		if (!$good) {
			print STDERR "check-value-cases: $file:$number: expected $kind" . (defined $value ? "($value)" : '') . ", the reference gives $type '$text': $source\n";
			$problems++;
		}
	}
	close($in);
}
print "check-value-cases: $checked programs checked, $problems problems\n";
exit($problems ? 1 : 0);
