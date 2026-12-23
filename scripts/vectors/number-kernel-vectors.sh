#!/bin/sh
# Reproduces the vectors of the integer kernels of the number types, computed
# by bc (no operation of the code under test takes part):
#
#   power    Tests/Vectors/numbers/modular-power.txt: powers and inverses
#            modulo a number, and primality.
#   scaling  Tests/Vectors/numbers/scaling.txt: division with remainder, bit
#            lengths, trailing zeros, the conversion to a significand and an
#            exponent (of a number and of a quotient), and digits in a radix.
#
# Every line of the output is one vector: an operation name, the operands and
# the results, separated by single spaces. The first line records the seed.
# The same seed gives the same file for the same awk.
#
# Results of primality: a composite line carries a divisor that bc checks, a
# prime line is certified by bc where that is affordable (trial division,
# the Lucas-Lehmer test) and otherwise is a published prime that bc checks
# with the Fermat test for two bases.
#
# Usage: scripts/vectors/number-kernel-vectors.sh power|scaling [SEED]

MODE=$1
SEED=${2:-20261223}

case $MODE in
power | scaling)
	;;
*)
	echo "usage: number-kernel-vectors.sh power|scaling [SEED]" >&2
	exit 2
	;;
esac

if ! command -v bc >/dev/null 2>&1
then
	echo "number-kernel-vectors: bc not found" >&2
	exit 1
fi

PROGRAM=$(awk -v SEED="$SEED" -v MODE="$MODE" '
# A random decimal number of the given digit count, without leading zeros.
function digits(n,   s, i) {
	s = sprintf("%d", 1 + int(rand() * 9))
	for (i = 1; i < n; i++)
		s = s sprintf("%d", int(rand() * 10))
	return s
}
# A random integer of about the given number of bits, either sign.
function operand(bits,   s) {
	s = positive(bits)
	if (rand() < 0.5)
		s = "-" s
	return s
}
function positive(bits,   n) {
	n = int(bits * 0.30103)
	if (n < 1)
		n = 1
	return digits(n)
}
function pick(low, high) {
	return low + int(rand() * (high - low + 1))
}
function powmod(b, e, md) {
	printf "b = %s; e = %s; n = %s; r = p(b, e, n); print \"powmod \", b, \" \", e, \" \", n, \" \", r, \"\\n\"\n", b, e, md
}
function inverse(a, md) {
	printf "a = %s; n = %s; r = v(a, n); print \"inverse \", a, \" \", n, \" \"\n", a, md
	print "if (r < 0) { print \"none\\n\" }"
	print "if (r >= 0) { print r, \"\\n\" }"
}
# A composite number with a divisor of it that bc checks.
function composite(n, f) {
	printf "n = %s; f = %s; print \"prime \", n, \" \", c(n, f), \"\\n\"\n", n, f
}
function trial(n) {
	printf "n = %s; print \"prime \", n, \" \", t(n), \"\\n\"\n", n
}
function mersenne(k) {
	printf "n = 2^%d - 1; print \"prime \", n, \" \", l(%d), \"\\n\"\n", k, k
}
function published(n) {
	printf "n = %s; print \"prime \", n, \" \", z(n), \"\\n\"\n", n
}
function divrem(a, b) {
	printf "a = %s; b = %s; x = q(a, b); print \"divrem \", a, \" \", b, \" \", x, \" \", a - x * b, \"\\n\"\n", a, b
}
function bits(a) {
	printf "a = %s; print \"bitlength \", a, \" \", w(a), \"\\n\"\n", a
	printf "r = y(a); print \"trailingzeros \", a, \" \"\n"
	print "if (r < 0) { print \"none\\n\" }"
	print "if (r >= 0) { print r, \"\\n\" }"
}
function scaled(a) {
	printf "a = %s; print \"scaled \", a, \" \"; u = h(a, 1)\n", a
}
function ratio(a, b) {
	printf "a = %s; b = %s; print \"ratio \", a, \" \", b, \" \"; u = h(a, b)\n", a, b
}
function radixdigits(a, radix) {
	printf "a = %s; print \"digits \", a, \" %d \"; if (a < 0) { a = -a }; obase = %d; print a; obase = 10; print \"\\n\"\n", a, radix, radix
}
BEGIN {
	srand(SEED)
	print "scale = 0"
	# Floored remainder, the sign of the divisor.
	print "define m(a, b) { auto r; r = a % b; if (r != 0) { if ((r < 0) != (b < 0)) { r += b } }; return r }"
	print "define q(a, b) { return (a - m(a, b)) / b }"
	print "print \"# seed " SEED "\\n\""

	if (MODE == "power") {
		print "define p(b, e, n) { auto r, x; r = m(1, n); x = m(b, n); while (e > 0) { if (e % 2 == 1) { r = m(r * x, n) }; e /= 2; if (e > 0) { x = m(x * x, n) } }; return r }"
		print "define v(a, n) { auto g, h, x, y, k, t; g = m(a, n); h = n; x = 1; y = 0; while (h != 0) { k = g / h; t = g - k * h; g = h; h = t; t = x - k * y; x = y; y = t }; if (g != 1) { return -1 }; return m(x, n) }"
		print "define c(n, f) { if (f <= 1) { return -1 }; if (f >= n) { return -1 }; if (n % f != 0) { return -1 }; return 0 }"
		print "define t(n) { auto d; if (n < 2) { return 0 }; if (n < 4) { return 1 }; if (n % 2 == 0) { return 0 }; d = 3; while (d * d <= n) { if (n % d == 0) { return 0 }; d += 2 }; return 1 }"
		print "define l(k) { auto s, i, n; n = 2^k - 1; s = 4; for (i = 0; i < k - 2; i++) { s = (s * s - 2) % n }; if (s == 0) { return 1 }; return 0 }"
		print "define z(n) { if (p(2, n - 1, n) != 1) { return -1 }; if (p(3, n - 1, n) != 1) { return -1 }; return 1 }"

		# Large operands: 200 to 600 bits, both signs of base and modulus.
		for (i = 0; i < 40; i++)
			powmod(operand(pick(200, 600)), positive(pick(200, 600)), operand(pick(200, 600)))
		# Exponents on both sides of 64 bits, where a windowed method starts.
		split("2^63 2^64-1 2^64 2^64+1 2^65 2^128-1", EX, " ")
		for (i = 1; i <= 6; i++) {
			powmod(operand(pick(200, 400)), EX[i], operand(pick(100, 400)))
			powmod("3", EX[i], "-(" positive(256) ")")
		}
		# Small exponents, bases longer than the modulus, moduli with many zeros.
		split("0 1 2 3 4 15 16 17", SM, " ")
		for (i = 1; i <= 8; i++) {
			powmod(operand(500), SM[i], operand(120))
			powmod(operand(64), SM[i], "-(" positive(64) ")")
		}
		split("2 2^64 2^64-1 2^64+1 2^128 2^128-1 2^128+1 2^127-1 2^200 10^30", MD, " ")
		for (i = 1; i <= 10; i++) {
			powmod(operand(pick(100, 300)), positive(pick(60, 200)), MD[i])
			powmod(operand(pick(100, 300)), positive(pick(60, 200)), "-(" MD[i] ")")
		}
		# Zero, one and minus one.
		powmod("0", "0", "7"); powmod("0", "0", "-7"); powmod("0", "5", "7"); powmod("0", "2^70", "2^70+1")
		powmod("5", "0", "1"); powmod("5", "0", "-1"); powmod("5", "3", "1"); powmod("5", "3", "-1")
		powmod("1", "2^100", "2^61-1"); powmod("-1", "2^100", "2^61-1"); powmod("-1", "2^100+1", "2^61-1")
		powmod("-7", "3", "10"); powmod("7", "3", "-10"); powmod("-7", "3", "-10")
		powmod("4", "13", "497"); powmod("2^300", "2^300", "2^300"); powmod("2^300+1", "2^300", "2^300")

		# Inverses, positive moduli.
		for (i = 0; i < 30; i++)
			inverse(operand(pick(1, 600)), positive(pick(2, 500)))
		for (i = 0; i < 10; i++)
			inverse(operand(pick(100, 400)), "2^" pick(64, 300))
		for (i = 0; i < 10; i++) {
			f = positive(pick(20, 80))
			inverse("(" f ") * (" operand(100) ")", "(" f ") * (" positive(100) ")")
		}
		inverse("0", "7"); inverse("1", "7"); inverse("7", "7"); inverse("-3", "11"); inverse("6", "9")
		inverse("3", "1"); inverse("2^127 - 1", "2^128"); inverse("2^128", "2^127 - 1")

		# Primality: small numbers, certified by trial division.
		for (i = -3; i <= 100; i++)
			trial(i)
		split("997 1009 7919 65537 1000003 999983 15485863 99999989 1373653 25326001", ND, " ")
		for (i = 1; i <= 10; i++)
			trial(ND[i])
		# Carmichael numbers.
		split("561 3 1105 5 1729 7 2465 5 2821 7 6601 7 8911 7 41041 7 825265 5 321197185 5 5394826801 7 232250619601 7 9746347772161 7", CA, " ")
		for (i = 1; i <= 26; i += 2)
			composite(CA[i], CA[i + 1])
		composite("35000787291460666930729", "18001507")
		# Strong pseudoprimes to base 2, then to longer lists of bases.
		split("2047 23 3277 29 4033 37 4681 31 8321 53 15841 7 29341 13 42799 127 49141 157 52633 7 65281 97 74665 5 80581 61 85489 53 88357 149 90751 151", SP, " ")
		for (i = 1; i <= 32; i += 2)
			composite(SP[i], SP[i + 1])
		composite("1373653", "829"); composite("25326001", "2251"); composite("3215031751", "151")
		composite("3825123056546413051", "149491")
		composite("318665857834031151167461", "399165290221")
		composite("3317044064679887385961981", "1287836182261")
		# Squares and products of large primes, Fermat numbers, a Mersenne composite.
		composite("(2^31 - 1)^2", "2^31 - 1")
		composite("(2^61 - 1)^2", "2^61 - 1")
		composite("(2^61 - 1) * (2^89 - 1)", "2^61 - 1")
		composite("(2^127 - 1) * (2^64 - 59)", "2^64 - 59")
		composite("2^64 + 1", "274177")
		composite("2^128 + 1", "59649589127497217")
		composite("2^67 - 1", "193707721")
		# Around 2^127 - 1 and around the limb boundaries.
		composite("2^127 - 3", "5"); composite("2^127 - 2", "2"); composite("2^127", "2"); composite("2^127 + 1", "3")
		composite("2^64 - 1", "3"); composite("2^64", "2"); composite("2^128 - 1", "3"); composite("2^128", "2")
		mersenne(31); mersenne(61); mersenne(89); mersenne(107); mersenne(127)
		published("4294967291"); published("4294967311")
		published("9223372036854775783"); published("18446744073709551557"); published("18446744073709551629")
		published("340282366920938463463374607431768211297")
		published("2^255 - 19")
		published("1000000000000000009")
	}

	if (MODE == "scaling") {
		print "define w(a) { auto n; if (a < 0) { a = -a }; n = 0; while (a > 0) { a /= 2; n += 1 }; return n }"
		print "define y(a) { auto n; if (a < 0) { a = -a }; if (a == 0) { return -1 }; n = 0; while (a % 2 == 0) { a /= 2; n += 1 }; return n }"
		# |a / b| = s * 2^-53 * 2^e with 2^52 <= s < 2^53, rounded to even once.
		print "define h(a, b) { auto e, s, r, n, d; if (a < 0) { a = -a }; if (b < 0) { b = -b }; if (a == 0) { print \"0 0\\n\"; return 0 }; e = w(a) - w(b); n = a; d = b; if (e >= 0) { d = b * 2^e }; if (e < 0) { n = a * 2^(-e) }; if (n >= d) { e += 1 }; n = a; d = b; if (53 - e >= 0) { n = a * 2^(53 - e) }; if (53 - e < 0) { d = b * 2^(e - 53) }; s = n / d; r = n - s * d; if (2 * r > d) { s += 1 }; if (2 * r == d) { if (s % 2 == 1) { s += 1 } }; if (s == 2^53) { s = 2^52; e += 1 }; print s, \" \", e, \"\\n\"; return 0 }"

		for (i = 0; i < 60; i++) {
			a = operand(pick(1, 700)); b = operand(pick(1, 400))
			divrem(a, b)
		}
		split("0 1 -1 2^63 -(2^63) 2^64-1 2^64 2^64+1 -(2^64) 2^128-1 2^128 -(2^128+1)", ED, " ")
		split("1 -1 3 -3 2^63 2^64-1 2^64 -(2^64+1) 2^128 -(2^128-1)", DV, " ")
		for (i = 1; i <= 12; i++)
			for (j = 1; j <= 10; j++)
				divrem(ED[i], DV[j])

		for (i = 0; i < 40; i++)
			bits(operand(pick(1, 700)))
		for (i = 1; i <= 12; i++)
			bits(ED[i])
		split("1 63 64 65 127 128 129 191 192 1000 4096", SH, " ")
		for (i = 1; i <= 11; i++) {
			bits("2^" SH[i])
			bits("-(2^" SH[i] ")")
			bits("2^" SH[i] " - 1")
			bits("5 * 2^" SH[i])
		}

		for (i = 0; i < 40; i++)
			scaled(operand(pick(1, 700)))
		for (i = 1; i <= 12; i++)
			scaled(ED[i])
		# Ties and near ties of the rounding, and an overflow of the significand.
		split("2^53-1 2^53 2^53+1 2^53+2 2^53+3 2^54-1 2^54+2 2^54+6 2^64-2^10 2^64-2^11 2^90+2^37 2^90+2^37+1 2^90+2^37-1 2^90+2^38+2^37 2^200+2^147 2^200+2^147+1 2^1024-1 2^1024 2^5000 10^400 -(10^400+7)", RO, " ")
		for (i = 1; i <= 21; i++)
			scaled(RO[i])

		for (i = 0; i < 40; i++) {
			a = operand(pick(1, 500)); b = operand(pick(1, 500))
			ratio(a, b)
		}
		ratio("0", "5"); ratio("0", "-7"); ratio("1", "1"); ratio("-1", "1"); ratio("1", "3"); ratio("-1", "3")
		ratio("1", "-3"); ratio("10^1000", "1"); ratio("1", "10^1000"); ratio("10^400", "3")
		ratio("2^53+1", "1"); ratio("2^53+1", "2^60"); ratio("2^53+3", "2^60"); ratio("2^54-1", "2^70")
		ratio("2^2000", "2^1990"); ratio("1", "2^1074"); ratio("3", "2^1076"); ratio("2^64", "2^64-1")
		ratio("2^64-1", "2^64"); ratio("10^30+1", "10^30"); ratio("3^700", "3^699")

		split("2 3 7 8 10 11 16 17 32 35 36", RX, " ")
		for (i = 1; i <= 11; i++) {
			r = RX[i]
			radixdigits("0", r)
			radixdigits("1", r)
			radixdigits(r "^40", r)
			radixdigits(r "^40 - 1", r)
			radixdigits(r "^40 + 1", r)
			radixdigits("-(" r "^25 + " r ")", r)
			radixdigits("2^64 - 1", r)
			radixdigits("-(2^128)", r)
			radixdigits(operand(pick(100, 600)), r)
			radixdigits(operand(pick(600, 1500)), r)
		}
	}
}
')

# bc writes the digits of a radix above 16 as groups of decimal digit values;
# they are turned into the characters 0-9 and A-Z.
printf '%s\n' "$PROGRAM" | BC_LINE_LENGTH=0 bc | awk '
$1 == "digits" && $3 > 16 {
	ALPHABET = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ"
	TEXT = ""
	for (i = 4; i <= NF; i++)
		TEXT = TEXT substr(ALPHABET, $i + 1, 1)
	if (TEXT == "")
		TEXT = "0"
	print $1, $2, $3, TEXT
	next
}
{
	print
}
'
