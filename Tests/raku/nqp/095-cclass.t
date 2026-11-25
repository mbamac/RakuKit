# Source: vendor/nqp/t/nqp/095-cclass.t
# License: Artistic 2.0
# Omitted: nothing.
# Changed: the source tests the VM operations nqp::iscclass, nqp::findcclass
#   and nqp::findnotcclass with the CCLASS_* constants. Raku has no such
#   operations, so each class is rewritten as a regex, and the same 42
#   assertions are made through it:
#   - "iscclass": the pattern of results of the regex on every position of
#     the test string (the 12 character patterns are those of the source);
#   - "findcclass" / "findnotcclass": the first position in a window of the
#     string where a regex for the class (or for its complement) matches,
#     compared with the position a mock computes from the character
#     patterns, as in the source. Where nothing matches, the answer is the
#     end of the window.
#   The classes map to: ANY `.`, NUMERIC `\d`, WHITESPACE `\s`, WORD `\w`,
#   NEWLINE `\n`, ALPHABETIC `<:Alphabetic>` (not `<alpha>`, which also
#   accepts `_`), UPPERCASE `<upper>`, LOWERCASE `<lower>`, HEXADECIMAL
#   `<xdigit>`, BLANK `<blank>`, CONTROL `<cntrl>`, PRINTING `<print>`,
#   PUNCTUATION `<punct>`, ALPHANUMERIC `<:Alphabetic> | <:Nd>`.
#   The source iterates a hash of constants; here three parallel lists keep
#   the order fixed. `:=` became `=`, `nqp::chars` became `.chars`.

use Test;

plan(42);

#               012 3456 789
my $teststr = "aB\n.8 \t!π_\c[EN QUAD]\c[EM QUAD]";

my @names = 'ANY', 'NUMERIC', 'WHITESPACE', 'WORD', 'NEWLINE', 'ALPHABETIC',
	'UPPERCASE', 'LOWERCASE', 'HEXADECIMAL', 'BLANK', 'CONTROL', 'PRINTING',
	'PUNCTUATION', 'ALPHANUMERIC';

my @rx = /./, /\d/, /\s/, /\w/, /\n/, /<:Alphabetic>/,
	/<upper>/, /<lower>/, /<xdigit>/, /<blank>/, /<cntrl>/, /<print>/,
	/<punct>/, /[ <:Alphabetic> | <:Nd> ]/;

# The complement of each class: a position the class does not match.
my @not-rx = /<!before .> ./, /<!before \d> ./, /<!before \s> ./,
	/<!before \w> ./, /<!before \n> ./, /<!before <:Alphabetic>> ./,
	/<!before <upper>> ./, /<!before <lower>> ./, /<!before <xdigit>> ./,
	/<!before <blank>> ./, /<!before <cntrl>> ./, /<!before <print>> ./,
	/<!before <punct>> ./, /<!before [ <:Alphabetic> | <:Nd> ]> ./;

#          0123456789AB
my @matches = '111111111111',
	'000010000000',
	'001001100011',
	'110010001100',
	'001000000000',
	'110000001000',
	'010000000000',
	'100000001000',
	'110010000000',
	'000001100011',
	'001000100000',
	'110111011111',
	'000100010100',
	'110010001000';

sub test_cclass($rx, $str) {
	my $s = '';
	my $i = 0;
	my $len = $str.chars;
	while $i < $len {
		$s ~= ($str.substr($i, 1) ~~ $rx) ?? '1' !! '0';
		$i++;
	}
	return $s;
}

my $k = 0;
while $k < @names.elems {
	is( test_cclass(@rx[$k], $teststr), @matches[$k], "iscclass {@names[$k]}");
	$k++;
}

# What the answer must be when the character pattern is known.
sub mock_find($pattern, $want, $str, $offset, $count) {
	my $i = $offset;
	my $end = $offset + $count;

	$end = $str.chars < $end ?? $str.chars !! $end;

	while $i < $end {
		if $pattern.substr($i, 1) eq $want {
			return $i;
		}
		$i++;
	}
	$end;
}

# The first position at or after $offset, inside the window of $count
# characters, where the regex matches; the end of the window if none does.
sub find_by_regex($rx, $str, $offset, $count) {
	my $window = $str.substr($offset, $count);
	my $m = $window ~~ $rx;
	return $m ?? $offset + $m.from !! $offset + $window.chars;
}

sub test_find($rx, $str, $len) {
	my $s = '';
	my $i = 0;
	while $i < $len {
		$s ~= find_by_regex($rx, $str, $i, $len);
		$s ~= ';';
		$i++;
	}
	return $s;
}

sub test_mock_find($pattern, $want, $str, $len) {
	my $s = '';
	my $i = 0;
	while $i < $len {
		$s ~= mock_find($pattern, $want, $str, $i, $len);
		$s ~= ';';
		$i++;
	}
	return $s;
}

$k = 0;
while $k < @names.elems {
	my $got = test_find(@rx[$k], $teststr, 10);
	my $expected = test_mock_find(@matches[$k], '1', $teststr, 10);
	is($got, $expected, "findcclass {@names[$k]}");
	$k++;
}

$k = 0;
while $k < @names.elems {
	my $got = test_find(@not-rx[$k], $teststr, 12);
	my $expected = test_mock_find(@matches[$k], '0', $teststr, 12);
	is($got, $expected, "findnotcclass {@names[$k]}");
	$k++;
}
