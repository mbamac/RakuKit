# Reproduces Tests/Vectors/textforms.txt: the text forms of numbers as the
# reference implementation prints them.
#
#   num HEX STR            the Num with the 64-bit pattern HEX and its .Str
#   rat N D STR GIST RAKU  Rat.new(N, D) with its .Str, .gist and .raku
#
# A Rat with a zero denominator cannot be stringified: STR and GIST are then
# the word DIES. Nums are random bit patterns (every exponent), decimal
# literals of one to seventeen digits around the switching points between
# fixed and exponent notation, and special values. Rats are the boundary
# cases of the denominator (below, at and above 2^64) and random fractions.
#
# The generator is a 64-bit linear congruential one written out here, so the
# file does not depend on how the implementation picks random elements. One
# vector per line, separated by single spaces; the first line records the
# seed.
#
# Usage: RAKU_LANGUAGE_VERSION=v6.d tools/rakudo/bin/raku \
#   scripts/vectors/textform-vectors.raku [SEED] > Tests/Vectors/textforms.txt

sub MAIN(Int $seed = 20261110) {
	my $state = $seed;
	sub below(Int $n) {
		$state = ($state * 6364136223846793005 + 1442695040888963407) % 2**64;
		($state +> 33) % $n;
	}
	sub random-digits(Int $count) {
		(1 + below(9)) ~ (^($count - 1)).map({ below(10) }).join;
	}
	sub random-bits(--> Int) {
		(below(2**32) +< 32) +| below(2**32);
	}

	sub num-from-bits(Int $bits) {
		my $buffer = buf8.new(0 xx 8);
		$buffer.write-uint64(0, $bits, LittleEndian);
		$buffer.read-num64(0, LittleEndian);
	}
	sub show-num($number) {
		my $bits = do {
			my $buffer = buf8.new(0 xx 8);
			$buffer.write-num64(0, $number, LittleEndian);
			$buffer.read-uint64(0, LittleEndian);
		}
		say "num {$bits.base(16).fmt('%016s')} {$number.Str}";
	}

	say "# seed $seed";

	# Special values and the switching points of the notation.
	for 0e0, -0e0, Inf, -Inf, NaN, 1e0, 1.5e0, 1e15, 1e16, 9.99e15, 9999999999999998e0, 1e-4, 9.9e-5, 1e-5,
		5e-324, 1.7976931348623157e308, 2.2250738585072014e-308, 0.1e0 + 0.2e0, 12345678901234567e0, 9007199254740993e0 {
		show-num($_);
	}
	# Random bit patterns that are finite numbers.
	my $produced = 0;
	while $produced < 150 {
		my $number = num-from-bits(random-bits());
		next if $number.isNaN || $number == Inf || $number == -Inf;
		show-num($number);
		$produced++;
	}
	# Decimal literals: few digits, exponents around the switching points.
	for ^200 {
		my $digits = 1 + below(17);
		my $exponent = below(46) - 25;
		my $sign = below(2) == 0 ?? '-' !! '';
		show-num("{$sign}{random-digits($digits)}e{$exponent}".Num);
	}
	# Whole numbers and simple fractions of Num.
	for ^60 {
		show-num((random-digits(1 + below(18)).Int * (below(2) == 0 ?? 1 !! -1)).Num);
		show-num((random-digits(1 + below(5)).Int / (1 + below(1000))).Num);
	}

	sub show-rat(Int $n, Int $d) {
		my $rat = Rat.new($n, $d);
		my $str = $d == 0 ?? 'DIES' !! $rat.Str;
		my $gist = $d == 0 ?? 'DIES' !! $rat.gist;
		say "rat $n $d $str $gist {$rat.raku}";
	}

	# Boundary cases.
	for (1, 99999), (2, 99999), (99998, 99999), (1, 100000), (1, 100001), (7, 100001), (1, 3), (2, 3), (1, 7),
		(-1, 3), (-2, 3), (1, 1024), (-1, 1024), (1, 128), (3, 1024), (1, 3000000), (1, 2000000), (1, 999999),
		(999999, 1000000), (5, 2), (-5, 2), (22, 7), (355, 113), (1, 6), (1, 9), (1, 11), (1, 12), (5, 6),
		(4, 2), (3, 1), (-3, 1), (0, 5), (1, 8), (1, 1), (0, 1), (1000001, 10000), (13, 39),
		(1, 2**63), (1, 2**63 + 1), (1, 2**64 - 1), (2**70 + 1, 3), (1, 99999999999999999999),
		(1, 2**64), (3, 2**65), (2**70 + 1, 2**70), (10**21 + 1, 10**21), (3**41 - 1, 3**41),
		(3**41 div 2, 3**41), (1, 3**41), (10**400, 9**999), (9999999999999999999999, 10**22),
		(1234567890123456789012345, 10**24), (12345678901234567891, 10**20), (1, 10**21),
		(1, 0), (5, 0), (-5, 0), (0, 0) -> ($n, $d) {
		show-rat($n, $d);
	}
	# Random fractions with denominators below 2^64 and above it.
	for ^150 {
		my $n = random-digits(1 + below(30)).Int * (below(2) == 0 ?? 1 !! -1);
		my $d = random-digits(1 + below(19)).Int;
		show-rat($n, $d);
	}
	for ^30 {
		my $n = random-digits(1 + below(40)).Int * (below(2) == 0 ?? 1 !! -1);
		my $d = random-digits(20 + below(20)).Int;
		show-rat($n, $d);
	}
}
