#!/bin/sh
# Reproduces Tests/Vectors/bigint-arithmetic.txt: random and boundary
# operands (up to a few hundred limbs, both signs) with the results of
# addition and subtraction (one line, two results), multiplication, floored
# division, greatest common divisor, power and shifts, computed by bc.
#
# bc truncates a quotient toward zero; the language rounds it down and gives
# the remainder the sign of the divisor, so the bc program below defines
# floored division itself. The bitwise operations are not here: bc has none
# on negative numbers; see bigint-bitwise-vectors.raku.
#
# Every line of the output is one vector: an operation name, the operands
# and the results, separated by single spaces. The first line records the
# seed. The same seed gives the same file for the same awk.
#
# Usage: scripts/vectors/bigint-vectors.sh [SEED] > Tests/Vectors/bigint-arithmetic.txt

SEED=${1:-20261110}

if ! command -v bc >/dev/null 2>&1
then
	echo "bigint-vectors: bc not found" >&2
	exit 1
fi

PROGRAM=$(awk -v SEED="$SEED" '
# A random decimal number of the given digit count, without leading zeros.
function digits(n,   s, i) {
	s = sprintf("%d", 1 + int(rand() * 9))
	for (i = 1; i < n; i++)
		s = s sprintf("%d", int(rand() * 10))
	return s
}
# A random integer of about the given number of 64-bit limbs; the digit
# count is jittered so that the top limb takes every size.
function operand(limbs,   n, s) {
	n = int(limbs * 19.2) - int(rand() * 19)
	if (n < 1)
		n = 1
	s = digits(n)
	if (rand() < 0.5)
		s = "-" s
	return s
}
function positive(limbs,   s) {
	s = operand(limbs)
	sub(/^-/, "", s)
	return s
}
function size(   i) {
	i = 1 + int(rand() * NS)
	return SIZES[i]
}
function edge(   i) {
	i = 1 + int(rand() * NE)
	return EDGES[i]
}
function emit(op, a, b, expression) {
	printf "a=%s; b=%s; print \"%s \", a, \" \", b, \" \", %s, \"\\n\"\n", a, b, op, expression
}
BEGIN {
	srand(SEED)
	NS = split("1 1 2 2 3 4 5 8 9 16 17 31 32 33 39 40 41 42 63 64 65 80 81 127 128 129 130 200 257 300", SIZES, " ")
	NE = split("0 1 -1 (2^63) -(2^63) (2^63-1) (2^64) (2^64-1) -(2^64) (2^64+1) (2^127-1) (2^128) (2^128-1) -(2^128-1) (2^192+1) (2^192-1) (2^256) (2^1024-1) -(2^1024) (2^4096-1)", EDGES, " ")
	print "define q(a, b) { auto x, r; x = a / b; r = a - x * b; if (r != 0) { if ((r < 0) != (b < 0)) { x -= 1 } }; return x }"
	print "define g(a, b) { auto t; if (a < 0) { a = -a }; if (b < 0) { b = -b }; while (b != 0) { t = a % b; a = b; b = t }; return a }"
	print "scale = 0"
	print "print \"# seed " SEED "\\n\""

	# Addition and subtraction: random sizes, then boundary operands.
	for (i = 0; i < 90; i++) {
		a = operand(size()); b = operand(size())
		emit("addsub", a, b, "a + b, \" \", a - b")
	}
	for (i = 0; i < 60; i++) {
		a = edge(); b = edge()
		emit("addsub", a, b, "a + b, \" \", a - b")
	}

	# Multiplication: balanced, unbalanced and boundary operands.
	for (i = 0; i < 70; i++) {
		a = operand(size()); b = operand(size())
		emit("mul", a, b, "a * b")
	}
	split("300 129 257 200 130 81", BIG, " ")
	for (i = 1; i <= 6; i++) {
		emit("mul", operand(BIG[i]), operand(BIG[i]), "a * b")
		emit("mul", operand(BIG[i]), operand(1 + int(rand() * 41)), "a * b")
	}
	for (i = 0; i < 30; i++) {
		a = edge(); b = edge()
		emit("mul", a, b, "a * b")
	}

	# Floored division and remainder: a quotient of every length, divisors
	# of one limb (top bit set or not), and operands that force corrections.
	for (i = 0; i < 70; i++) {
		a = operand(size()); b = operand(size())
		if (b == "0")
			continue
		emit("divmod", a, b, "q(a, b), \" \", a - q(a, b) * b")
	}
	for (i = 0; i < 30; i++) {
		a = operand(1 + int(rand() * 130)); b = operand(1 + int(rand() * 3))
		emit("divmod", a, b, "q(a, b), \" \", a - q(a, b) * b")
	}
	for (i = 0; i < 40; i++) {
		a = edge(); b = edge()
		if (b == "0")
			continue
		emit("divmod", a, b, "q(a, b), \" \", a - q(a, b) * b")
	}
	# Divisors of 0xFFFF... limbs and dividends of the form B^n - 1 make the
	# estimate of a quotient limb too large by one and by two.
	split("2 3 4 5 8 17 33", ND, " ")
	for (i = 1; i <= 7; i++) {
		for (j = 1; j <= 7; j++) {
			if (ND[j] >= ND[i]) {
				a = "(2^(64*" ND[j] ")-1)"
				b = "(2^(64*" ND[i] ")-1)"
				emit("divmod", a, b, "q(a, b), \" \", a - q(a, b) * b")
				b = "(2^(64*" ND[i] ")-2^(64*" ND[i] "-1)+1)"
				emit("divmod", a, b, "q(a, b), \" \", a - q(a, b) * b")
				b = "-(2^(64*" ND[i] ")-2^64)"
				emit("divmod", a, b, "q(a, b), \" \", a - q(a, b) * b")
			}
		}
	}

	# Greatest common divisor: coprime-looking and with a large common
	# factor; the Euclid loop of bc keeps the sizes moderate.
	for (i = 0; i < 25; i++) {
		a = operand(1 + int(rand() * 20)); b = operand(1 + int(rand() * 20))
		emit("gcd", a, b, "g(a, b)")
	}
	for (i = 0; i < 20; i++) {
		f = positive(1 + int(rand() * 10))
		x = operand(1 + int(rand() * 12)); y = operand(1 + int(rand() * 12))
		emit("gcd", "(" f ")*(" x ")", "(" f ")*(" y ")", "g(a, b)")
	}
	emit("gcd", "0", "0", "g(a, b)")
	emit("gcd", "0", "-5", "g(a, b)")
	emit("gcd", "(2^70)", "(2^35)", "g(a, b)")
	emit("gcd", "-4", "6", "g(a, b)")

	# Power: small and large bases, negative bases, exponents of every kind.
	for (i = 0; i < 30; i++) {
		a = operand(1 + int(rand() * 12)); e = int(rand() * 40)
		emit("pow", a, e, "a ^ b")
	}
	for (i = 0; i < 12; i++) {
		a = operand(1); e = int(rand() * 1000)
		emit("pow", a, e, "a ^ b")
	}
	split("0 1 2 3 64 100 1000 5000", EX, " ")
	for (i = 1; i <= 8; i++) {
		emit("pow", "2", EX[i], "a ^ b")
		emit("pow", "-2", EX[i], "a ^ b")
		emit("pow", "-1", EX[i], "a ^ b")
		emit("pow", "10", EX[i], "a ^ b")
	}
	emit("pow", "0", "0", "a ^ b")
	emit("pow", "0", "7", "a ^ b")

	# Shifts: left is a multiplication by a power of two, right a floored
	# division by it, so negative numbers round down.
	split("0 1 2 31 32 63 64 65 127 128 129 191 192 1000 4096 5000", SH, " ")
	for (i = 0; i < 60; i++) {
		a = operand(size()); n = SH[1 + int(rand() * 16)]
		emit("shl", a, n, "a * 2 ^ b")
		emit("shr", a, n, "q(a, 2 ^ b)")
	}
	for (i = 0; i < 40; i++) {
		a = edge(); n = SH[1 + int(rand() * 16)]
		emit("shl", a, n, "a * 2 ^ b")
		emit("shr", a, n, "q(a, 2 ^ b)")
	}
}
')

printf '%s\n' "$PROGRAM" | BC_LINE_LENGTH=0 bc
