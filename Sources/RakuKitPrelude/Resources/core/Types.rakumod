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

	method from-posix-nanos(Int $nanos) { self.bless(nanos => $nanos) }
	method from-posix($posix, $prefer-leap = False) {
		self.from-posix-nanos((tai-from-posix($posix, $prefer-leap) * 1000000000).Int)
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
	# Nanoseconds are counted, and a count is a number.
	method isNaN() { False }
	# The digits are those of a floating-point number, not of the fraction.
	method base(|c) { self.Num.base(|c) }
	method polymod(|c) { self.Num.polymod(|c) }
	method succ() { self + 1 }
	method pred() { self - 1 }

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

	method new($seconds) { self.from-posix-nanos(($seconds * 1000000000).Int) }
	method from-posix-nanos(Int $nanos) { self.bless(nanos => $nanos) }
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
	method isNaN() { False }
	method base(|c) { self.Num.base(|c) }
	method polymod(|c) { self.Num.polymod(|c) }
	method succ() { self + 1 }
	method pred() { self - 1 }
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

# The iterator protocol.
#
# `Iterator` is the role of everything that gives values one at a time
# through `pull-one`, which answers `IterationEnd` when there are no more;
# `PredictiveIterator` is the role of an iterator that also tells how many
# values it has left without producing one (`count-only`).
#
# A class that does `Iterator` writes `pull-one`; every other method of the
# role works through it and may be written again when the class can do
# better. None of them asks for a value after `IterationEnd`. The role has
# no method `iterator` and does not make its objects `Iterable`: an
# iterator is one value, and `Seq.new` is what reads its values.
role Iterator {
	# The next value, or `IterationEnd` when there are no more.
	method pull-one() { ... }

	# Passes over one value: 1 when there was one, 0 at the end.
	method skip-one() {
		self.pull-one =:= IterationEnd ?? 0 !! 1
	}

	# Pushes the next `$count` values to `target`: the count when there were
	# that many, `IterationEnd` when the values ran out first.
	method push-exactly(\target, Int() $count) {
		my $left = $count;
		while $left != 0 {
			my \value = self.pull-one;
			return IterationEnd if value =:= IterationEnd;
			target.push(value);
			$left--;
		}
		$count
	}

	# As `push-exactly`: an iterator that may work ahead pushes more.
	method push-at-least(\target, Int() $count) {
		self.push-exactly(target, $count)
	}

	# Pushes every value that is left to `target`.
	method push-all(\target) {
		loop {
			my \value = self.pull-one;
			last if value =:= IterationEnd;
			target.push(value);
		}
		IterationEnd
	}

	# Pushes every value that is left, unless the iterator is lazy: then
	# nothing is pushed and the answer is `True`.
	method push-until-lazy(\target) {
		self.is-lazy || self.push-all(target)
	}

	# Passes over `$count` values: 1 when there were that many, else 0.
	method skip-at-least(Int() $count) {
		my $left = $count;
		while $left > 0 {
			return 0 unless self.skip-one;
			$left--;
		}
		1
	}

	# Passes over `$count` values and gives the one after them.
	method skip-at-least-pull-one(Int() $count) {
		self.skip-at-least($count) ?? self.pull-one !! IterationEnd
	}

	# Reads every value that is left, for what reading it does.
	method sink-all() {
		Nil while self.skip-one;
		IterationEnd
	}

	method is-lazy() { False }

	method is-deterministic() { True }

	method is-monotonically-increasing() { False }
}

role PredictiveIterator does Iterator {
	# How many values are left, without producing them.
	method count-only() { ... }

	# Whether a value is left, without producing it.
	method bool-only() { self.count-only.Bool }

	# An iterator that knows its count has an end.
	method push-until-lazy(\target) { self.push-all(target) }
}

# The instant the clock shows when the term `now` is evaluated: a term
# without an instruction of its own is the routine of its name. The clock
# gives nanoseconds; the whole seconds go through the leap seconds.
sub now() {
	my $nanos = POSIX-NANOS();
	Instant.from-posix-nanos(tai-from-posix($nanos div 1000000000, False) * 1000000000 + $nanos mod 1000000000)
}

# A hash and an array in one object, a helper of the documentation tree: what
# is asked by key goes to the hash, what is asked by position or walked goes
# to the array. It is neither `Associative` nor `Positional`.
class Hashray does Iterable {
	has %.Hash;
	has @.Array;

	method AT-KEY(|c) is raw { %!Hash.AT-KEY(|c) }
	method ASSIGN-KEY(|c) is raw { %!Hash.ASSIGN-KEY(|c) }
	method BIND-KEY(|c) is raw { %!Hash.BIND-KEY(|c) }
	method EXISTS-KEY(|c) { %!Hash.EXISTS-KEY(|c) }
	method DELETE-KEY(|c) { %!Hash.DELETE-KEY(|c) }
	method Map(|c) { %!Hash.Map(|c) }
	method keys(|c) { %!Hash.keys(|c) }
	method kv(|c) { %!Hash.kv(|c) }
	method pairs(|c) { %!Hash.pairs(|c) }

	method AT-POS(|c) is raw { @!Array.AT-POS(|c) }
	method ASSIGN-POS(|c) is raw { @!Array.ASSIGN-POS(|c) }
	method BIND-POS(|c) is raw { @!Array.BIND-POS(|c) }
	method EXISTS-POS(|c) { @!Array.EXISTS-POS(|c) }
	method DELETE-POS(|c) { @!Array.DELETE-POS(|c) }
	method List(|c) { @!Array.List(|c) }
	method values(|c) { @!Array.values(|c) }
	method push(|c) { @!Array.push(|c) }
	method pop(|c) { @!Array.pop(|c) }
	method shift(|c) { @!Array.shift(|c) }
	method unshift(|c) { @!Array.unshift(|c) }
	method splice(|c) { @!Array.splice(|c) }
	method slice(|c) { @!Array.slice(|c) }
	method iterator(|c) { @!Array.iterator(|c) }
}

# A part of the language as a value, what `$~MAIN` gives.
class Slang {
	has $.grammar;
	has $.actions;
}

# Calendar days, and points in time written as a day and a time of it. What
# is here is what making them from their fields and from the clock needs;
# the clock is read in UTC.

# A field of a date or a time, which has to lie within its bounds.
my sub temporal-field($what, $value, $low, $high) {
	die X::OutOfRange.new(:$what, got => $value, range => "$low..$high")
		unless $low <= $value < $high + 1;
}

my sub days-in-month($year, $month) {
	if $month == 2 {
		return $year %% 4 && (!($year %% 100) || $year %% 400) ?? 29 !! 28;
	}
	$month == 4 || $month == 6 || $month == 9 || $month == 11 ?? 30 !! 31
}

# The year, month and day that stand so many days after 1970-01-01, and the
# days back from them, in the Gregorian calendar. Both count in years that
# begin with March, so that the leap day comes last.
my sub civil-from-days($days) {
	my $shifted = $days + 719468;
	my $era = $shifted div 146097;
	my $day-of-era = $shifted - $era * 146097;
	my $year-of-era = ($day-of-era - $day-of-era div 1460 + $day-of-era div 36524
		- $day-of-era div 146096) div 365;
	my $day-of-year = $day-of-era - (365 * $year-of-era + $year-of-era div 4 - $year-of-era div 100);
	my $march-month = (5 * $day-of-year + 2) div 153;
	my $day = $day-of-year - (153 * $march-month + 2) div 5 + 1;
	my $month = $march-month < 10 ?? $march-month + 3 !! $march-month - 9;
	my $year = $year-of-era + $era * 400 + ($month <= 2 ?? 1 !! 0);
	($year, $month, $day)
}

my sub days-from-civil($year, $month, $day) {
	my $march-year = $month <= 2 ?? $year - 1 !! $year;
	my $era = $march-year div 400;
	my $year-of-era = $march-year - $era * 400;
	my $day-of-year = (153 * (($month + 9) % 12) + 2) div 5 + $day - 1;
	my $day-of-era = $year-of-era * 365 + $year-of-era div 4 - $year-of-era div 100 + $day-of-year;
	$era * 146097 + $day-of-era - 719468
}

role Dateish {
	has $.year;
	has $.month;
	has $.day;

	# The days since 1858-11-17, the modified Julian day.
	method daycount() { days-from-civil($!year, $!month, $!day) + 40587 }

	method yyyy-mm-dd() {
		my $year = $!year < 0
			?? '-' ~ sprintf('%04d', -$!year)
			!! ($!year > 9999 ?? '+' ~ $!year !! sprintf('%04d', $!year));
		$year ~ sprintf('-%02d-%02d', $!month, $!day)
	}
}

class Date does Dateish {
	proto method new(|) {*}
	multi method new($year, $month, $day) {
		self.qh-from-fields($year.Int, $month.Int, $day.Int)
	}
	multi method new(:$year!, :$month = 1, :$day = 1) {
		self.qh-from-fields($year.Int, $month.Int, $day.Int)
	}
	method qh-from-fields($year, $month, $day) {
		temporal-field('Month', $month, 1, 12);
		temporal-field('Day', $day, 1, days-in-month($year, $month));
		self.bless(:$year, :$month, :$day)
	}

	# The day it is now.
	method today() {
		my ($posix) = now.to-posix;
		my ($year, $month, $day) = civil-from-days(($posix / 86400).floor);
		self.bless(:$year, :$month, :$day)
	}

	method Str() { self.defined ?? self.yyyy-mm-dd !! self.Mu::Str }
	method gist() { self.defined ?? self.yyyy-mm-dd !! '(' ~ self.^name ~ ')' }
	method raku() {
		self.defined
			?? "{self.^name}.new({self.year},{self.month},{self.day})"
			!! self.^name
	}
	method WHICH() {
		self.defined ?? ValueObjAt.new(self.^name ~ '|' ~ self.daycount) !! self.Mu::WHICH
	}
}

class DateTime does Dateish {
	has $.hour;
	has $.minute;
	has $.second;
	# Seconds ahead of UTC.
	has $.timezone;

	proto method new(|) {*}
	multi method new($year, $month, $day, $hour, $minute, $second, :$timezone = 0) {
		self.qh-from-fields($year.Int, $month.Int, $day.Int, $hour.Int, $minute.Int, $second, $timezone.Int)
	}
	multi method new(:$year!, :$month = 1, :$day = 1, :$hour = 0, :$minute = 0, :$second = 0, :$timezone = 0) {
		self.qh-from-fields($year.Int, $month.Int, $day.Int, $hour.Int, $minute.Int, $second, $timezone.Int)
	}
	method qh-from-fields($year, $month, $day, $hour, $minute, $second, $timezone) {
		temporal-field('Month', $month, 1, 12);
		temporal-field('Day', $day, 1, days-in-month($year, $month));
		temporal-field('Hour', $hour, 0, 23);
		temporal-field('Minute', $minute, 0, 59);
		temporal-field('Second', $second, 0, 60);
		self.bless(:$year, :$month, :$day, :$hour, :$minute, :$second, :$timezone)
	}

	# The moment it is now.
	method now() {
		my ($posix) = now.to-posix;
		my $days = ($posix / 86400).floor;
		my $rest = $posix - $days * 86400;
		my $whole = $rest.floor;
		my ($year, $month, $day) = civil-from-days($days);
		self.bless(:$year, :$month, :$day, hour => $whole div 3600, minute => $whole div 60 % 60,
			second => $whole % 60 + ($rest - $whole), timezone => 0)
	}

	method qh-text() {
		my $second = $!second == $!second.floor
			?? sprintf('%02d', $!second.floor)
			!! sprintf('%09.6f', $!second);
		my $zone = 'Z';
		if $!timezone != 0 {
			my $offset = $!timezone.abs;
			$zone = ($!timezone < 0 ?? '-' !! '+')
				~ sprintf('%02d:%02d', $offset div 3600, $offset div 60 % 60);
		}
		self.yyyy-mm-dd ~ 'T' ~ sprintf('%02d:%02d:', $!hour, $!minute) ~ $second ~ $zone
	}
	method Str() { self.defined ?? self.qh-text !! self.Mu::Str }
	method gist() { self.defined ?? self.qh-text !! '(' ~ self.^name ~ ')' }
	method raku() {
		return self.^name unless self.defined;
		my $second = $!second == $!second.floor ?? $!second.floor !! $!second;
		my $zone = $!timezone != 0 ?? ",:timezone($!timezone)" !! '';
		"{self.^name}.new({self.year},{self.month},{self.day},$!hour,$!minute,$second$zone)"
	}
	method WHICH() {
		self.defined ?? ValueObjAt.new(self.^name ~ '|' ~ self.qh-text) !! self.Mu::WHICH
	}
}
