# Reproduces Tests/Vectors/bigint-bitwise.txt: the bitwise operations on
# integers of any size and sign, with the two's complement meaning, computed
# by the reference implementation (bc has no bitwise operations on negative
# numbers). Operands are random (up to a few hundred limbs) or boundary
# values around powers of 2^64.
#
# One vector per line: an operation name, the operands and the result,
# separated by single spaces. The first line records the seed.
#
# Usage: RAKU_LANGUAGE_VERSION=v6.d tools/rakudo/bin/raku \
#   scripts/vectors/bigint-bitwise-vectors.raku [SEED] > Tests/Vectors/bigint-bitwise.txt

sub MAIN(Int $seed = 20261110) {
	# A generator of its own (a 64-bit linear congruential one), so that the
	# file does not depend on how the implementation picks random elements.
	my $state = $seed;
	sub below(Int $n) {
		$state = ($state * 6364136223846793005 + 1442695040888963407) % 2**64;
		($state +> 33) % $n;
	}
	sub pick-from(@list) { @list[below(@list.elems)] }
	my @sizes = 1, 1, 2, 2, 3, 4, 5, 8, 9, 16, 17, 31, 32, 33, 40, 41, 64, 65, 129, 130, 200;
	my @edges = 0, 1, -1, 2**63, -(2**63), 2**63 - 1, 2**64, 2**64 - 1, -(2**64), 2**64 + 1,
		-(2**64 + 1), 2**127 - 1, 2**128, 2**128 - 1, -(2**128 - 1), 2**192 + 1, -(2**192),
		2**256 - 1, -(2**256), 2**1024 - 1, -(2**1024) - 1;

	sub random-integer(Int $limbs) {
		my $count = max(1, ($limbs * 19.2).Int - below(19));
		my $text = (1 + below(9)) ~ (^($count - 1)).map({ below(10) }).join;
		my $value = $text.Int;
		below(2) == 0 ?? -$value !! $value;
	}

	say "# seed $seed";
	for ^70 -> $i {
		my $a = random-integer(pick-from(@sizes));
		my $b = random-integer(pick-from(@sizes));
		say "and $a $b {$a +& $b}";
		say "or $a $b {$a +| $b}";
		say "xor $a $b {$a +^ $b}";
	}
	for ^80 -> $i {
		my $a = pick-from(@edges);
		my $b = pick-from(@edges);
		say "and $a $b {$a +& $b}";
		say "or $a $b {$a +| $b}";
		say "xor $a $b {$a +^ $b}";
	}
	# Every sign combination at the same, and at different, sizes.
	for 1, 2, 5, 33, 65 -> $limbs {
		for (1, 1), (1, -1), (-1, 1), (-1, -1) -> ($sa, $sb) {
			my $a = $sa * random-integer($limbs).abs;
			my $b = $sb * random-integer($limbs + 1).abs;
			say "and $a $b {$a +& $b}";
			say "or $a $b {$a +| $b}";
			say "xor $a $b {$a +^ $b}";
		}
	}
	for ^60 -> $i {
		my $a = random-integer(pick-from(@sizes));
		say "not $a {+^$a}";
	}
	for @edges -> $a {
		say "not $a {+^$a}";
	}
}
