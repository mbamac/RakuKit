# Types of the core that are written in the language, loaded when the
# interpreter starts.
#
# A type whose values are decided by code, a subset, cannot be made by the
# interpreter itself: its condition has to be code of the language.

# The integers that are not negative. The type object passes, as an
# undefined value passes the type it was made of.
subset UInt of Int where { !$_.defined || $_ >= 0 };

# Points in time and lengths of time, both counted in nanoseconds. An
# instant counts from 1970-01-01T00:00:00 in atomic time (TAI), which runs
# ahead of the civil time that POSIX counts by ten seconds and one more for
# every leap second since. As numbers both are their seconds, a `Rat`.

# The POSIX times of the starts of the days that follow a leap second.
my sub leap-second-posixes() {
	(78796800, 94694400, 126230400, 157766400, 189302400, 220924800,
		252460800, 283996800, 315532800, 362793600, 394329600, 425865600,
		489024000, 567993600, 631152000, 662688000, 709948800, 741484800,
		773020800, 820454400, 867715200, 915148800, 1136073600, 1230768000,
		1341100800, 1435708800, 1483228800)
}

# Atomic time ran ahead of civil time by this many seconds at the start of
# 1970.
my sub initial-leap-offset() { 10 }

# The atomic seconds of a POSIX time. A POSIX time in the second before
# the start of a day that follows a leap second names two seconds: the
# leap second when `$prefer-leap` is true, else the one after it.
my sub tai-from-posix($posix, $prefer-leap) {
	my $whole = $posix.floor;
	my @posixes = leap-second-posixes();
	my $index = 0;
	while $index < @posixes.elems && $whole > @posixes[$index] {
		$index++;
	}
	my $after = $index < @posixes.elems && !$prefer-leap && $whole == @posixes[$index];
	$posix + initial-leap-offset() + $index + ($after ?? 1 !! 0)
}

# The POSIX time of atomic seconds, and whether they fall in a leap second.
my sub posix-from-tai($tai) {
	my $whole = $tai.floor - initial-leap-offset();
	my @posixes = leap-second-posixes();
	my $index = 0;
	while $index < @posixes.elems && @posixes[$index] < $whole - $index {
		$index++;
	}
	($tai - (initial-leap-offset() + $index), $index < @posixes.elems && @posixes[$index] == $whole - $index)
}

class Instant is Cool {
	has $!nanos;

	submethod BUILD(:$nanos) { $!nanos = $nanos }

	# Instants come from the clock and from POSIX times only.
	method new(*@) { die X::Cannot::New.new(class => self) }

	method from-posix-nanos(Int $nanos) { Instant.bless(nanos => $nanos) }
	method from-posix($posix, $prefer-leap = False) {
		Instant.from-posix-nanos((tai-from-posix($posix, $prefer-leap) * 1000000000).Int)
	}
	method to-posix() { posix-from-tai(self.tai) }
	method to-nanos() { $!nanos }
	method tai() { $!nanos / 1000000000 }

	method Instant() { self }
	method Numeric() { self.tai }
	method Real() { self.tai }
	method Bridge() { self.tai.Num }
	method Rat() { self.tai }
	method Num() { self.tai.Num }
	method Int() { $!nanos div 1000000000 }
	method narrow() { self.tai.narrow }

	# What `+`, `-`, `*`, `%` and unary minus ask when an operand is an
	# instant: the symbol of the operator (`neg` for unary minus), the
	# other operand, and whether the instant stood on the right.
	method ARITHMETIC($operator, Mu \other, $reversed) {
		instant-arithmetic(self, $operator, other, $reversed)
	}

	# Taken apart in a signature, it gives its seconds as `tai`.
	method Capture() { Capture.new(hash => %(tai => self.tai)) }

	method Str() { 'Instant:' ~ self.tai }
	method gist() { self.defined ?? self.Str !! '(Instant)' }
	method raku() {
		return 'Instant' unless self.defined;
		my ($posix, $leap) = self.to-posix;
		'Instant.from-posix(' ~ $posix.raku ~ ($leap ?? ',True)' !! ')')
	}
}

class Duration is Cool {
	has $!nanos;

	submethod BUILD(:$nanos) { $!nanos = $nanos }

	method new($seconds) { Duration.from-posix-nanos(($seconds * 1000000000).Int) }
	method from-posix-nanos(Int $nanos) { Duration.bless(nanos => $nanos) }
	method to-nanos() { $!nanos }
	method tai() { $!nanos / 1000000000 }

	method Numeric() { self.tai }
	method Real() { self.tai }
	method Bridge() { self.tai.Num }
	method Rat() { self.tai }
	method Num() { self.tai.Num }
	method Int() { self.tai.Int }
	method narrow() { self.tai.narrow }

	# As for an instant.
	method ARITHMETIC($operator, Mu \other, $reversed) {
		duration-arithmetic(self, $operator, other, $reversed)
	}

	method Capture() { Capture.new(hash => %(tai => self.tai)) }

	method Str() { self.tai.Str }
	method gist() { self.defined ?? self.Str !! '(Duration)' }
	method raku() { self.defined ?? 'Duration.new(' ~ self.tai.raku ~ ')' !! 'Duration' }
}

# Arithmetic with instants and durations. The operators ask the method
# `ARITHMETIC` of the operand that is one, the left one first. A point in
# time moved by a length of time or by seconds is a point in time; two
# points in time are a length of time apart and cannot be added; a length
# of time stays one when seconds or another length are added, taken away
# or divided into it. Every other form computes with the seconds as
# floating-point numbers.

# The nanoseconds an operand beside an instant or a duration stands for:
# its own for one of the two, else its seconds.
my sub operand-nanos(Mu \operand) {
	return operand.to-nanos if operand ~~ Instant || operand ~~ Duration;
	(operand.Numeric * 1000000000).Int
}

# `$seconds` and the other operand computed with as floating-point numbers.
my sub seconds-arithmetic($seconds, $operator, Mu \other, $reversed) {
	return -$seconds if $operator eq 'neg';
	my $number = other.Numeric.Num;
	my $left = $reversed ?? $number !! $seconds;
	my $right = $reversed ?? $seconds !! $number;
	return $left - $right if $operator eq '-';
	return $left * $right if $operator eq '*';
	return $left % $right if $operator eq '%';
	$left + $right
}

my sub instant-arithmetic($instant, $operator, Mu \other, $reversed) {
	if $operator eq '+' {
		die 'Adding two Instant values has no meaning.' if other ~~ Instant;
		return Instant.from-posix-nanos($instant.to-nanos + operand-nanos(other));
	}
	if $operator eq '-' && !$reversed {
		return Duration.from-posix-nanos($instant.to-nanos - other.to-nanos) if other ~~ Instant;
		return Instant.from-posix-nanos($instant.to-nanos - operand-nanos(other));
	}
	seconds-arithmetic($instant.tai.Num, $operator, other, $reversed)
}

my sub duration-arithmetic($duration, $operator, Mu \other, $reversed) {
	if $operator eq 'neg' {
		return Duration.from-posix-nanos(0 - $duration.to-nanos);
	}
	if $operator eq '+' {
		my $sum = $duration.to-nanos + operand-nanos(other);
		return Instant.from-posix-nanos($sum) if other ~~ Instant;
		return Duration.from-posix-nanos($sum);
	}
	if $operator eq '-' && !$reversed {
		return Duration.from-posix-nanos($duration.to-nanos - operand-nanos(other));
	}
	if $operator eq '%' && !$reversed {
		return Duration.from-posix-nanos($duration.to-nanos % operand-nanos(other));
	}
	seconds-arithmetic($duration.tai.Num, $operator, other, $reversed)
}

# Both are real numbers as far as types tell.
DECLARE-BUILTIN-ROLE(Instant, Real);
DECLARE-BUILTIN-ROLE(Duration, Real);

# The instant the clock shows when the term `now` is evaluated: a term
# without an instruction of its own is the routine of its name. The clock
# gives nanoseconds; the whole seconds go through the leap seconds.
sub now() {
	my $nanos = POSIX-NANOS();
	Instant.from-posix-nanos(tai-from-posix($nanos div 1000000000, False) * 1000000000 + $nanos mod 1000000000)
}
