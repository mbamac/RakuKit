# Routines and methods of the core that walk lists, loaded when the
# interpreter starts.
#
# The named routines below are routines of the library: every unit calls
# them by name. The methods of a class named `RakuKit::Core::<Type>` are
# methods of that type.
#
# The code a list is walked with runs as code of the language, not under a
# routine written in Swift: a `next` or a `last` in it reaches the loop
# here. The sequences `map` and `grep` give are made by `gather`, so a
# `take` in that code hands its value to them.

# `map { … }, 1, 2, 3` and the other routine forms: the method of the list
# of the values.
#
# The values follow the single-argument rule: a list given alone gives its
# elements, a list among several values is one value.
sub map($code, +@values) {
	@values.map($code)
}

sub grep(Mu $matcher, +@values, :$k, :$v, :$kv, :$p) {
	if $matcher.defined && $matcher ~~ Bool {
		die X::Match::Bool.new(type => 'grep');
	}
	@values.grep($matcher, k => $k, v => $v, kv => $kv, p => $p)
}

sub first(Mu $matcher, +@values, :$end, :$k, :$v, :$kv, :$p) {
	if $matcher.defined && $matcher ~~ Bool {
		die X::Match::Bool.new(type => 'first');
	}
	@values.first($matcher, end => $end, k => $k, v => $v, kv => $kv, p => $p)
}

# What a feed puts into a variable (`@source ==> @target`): the values of
# the source are appended to the target, which is not emptied. The list of
# the values goes on to the next stage. A source without an end is an error
# before anything is appended.
sub FEED-APPEND(\target, \source) {
	if source.can('is-lazy') && source.is-lazy {
		die X::Cannot::Lazy.new(action => 'push', what => target.^name);
	}
	my $values = source.list;
	if $values.can('is-lazy') && $values.is-lazy {
		die X::Cannot::Lazy.new(action => 'push', what => target.^name);
	}
	# Out of its container the list gives its elements, each one value.
	target.append($values<>);
	$values.List
}

class RakuKit::Core::Any {
	# The values the code gives for the values of the list, as they are
	# asked for. Code that takes several arguments is given as many values
	# at a time, the last time what is left. What the code gives as a `Slip`
	# is so many values (a sequence takes a `Slip` as its elements); `next`
	# gives none, `last` ends the sequence.
	method map($code) {
		# Code that cannot say how many arguments it takes is given one.
		my $count = 1;
		if $code.can('count') {
			my $declared = $code.count;
			if $declared ~~ Int && $declared > 1 {
				$count = $declared;
			}
		}
		# The sequence is lazy, and refuses to be counted, when the list is.
		SEQUENCE-LAZY-LIKE(gather {
			if $count == 1 {
				for self -> $value {
					take $code($value);
				}
			}
			else {
				# The values are taken as they come, so that a list without a
				# known end is not asked for all of them first. A group is set
				# aside before the code runs: a `next` in it goes on with the
				# next one.
				my $arguments = [];
				for self -> Mu \value {
					$arguments.push(value);
					if $arguments.elems == $count {
						my $group = $arguments;
						$arguments = [];
						take $code(|$group);
					}
				}
				take $code(|$arguments) if $arguments.elems;
			}
		}, self)
	}

	# The values of the list the matcher accepts, as they are asked for:
	# code is called with the value and its answer taken for true or false,
	# anything else is smartmatched against. With `:k` the indices are
	# given, with `:kv` index and value one after the other, with `:p`
	# pairs of them.
	method grep(Mu $matcher, :$k, :$v, :$kv, :$p) {
		if $matcher.defined && $matcher ~~ Bool {
			die X::Match::Bool.new(type => '.grep');
		}
		my $calls = $matcher.defined && $matcher ~~ Callable && !($matcher ~~ Regex);
		# Code that takes several arguments is given that many values at a
		# time, and what it accepts is the group of them.
		my $group = $calls ?? $matcher.count !! 1;
		if $group ~~ Int && $group > 1 {
			# The values are taken as they come, as for `map`; `:k` gives
			# the index of the first value of a group.
			return SEQUENCE-LAZY-LIKE(gather {
				my $taken = [];
				my $at = 0;
				my $next = 0;
				for self -> Mu \value {
					$taken.push(value);
					$next++;
					if $taken.elems == $group {
						my $values = $taken;
						my $first = $at;
						$taken = [];
						$at = $next;
						take $k ?? $first !! $values.List if $matcher(|$values);
					}
				}
				if $taken.elems {
					take $k ?? $at !! $taken.List if $matcher(|$taken);
				}
			}, self);
		}
		SEQUENCE-LAZY-LIKE(gather {
			my $index = -1;
			for self -> $value {
				$index++;
				if ($calls ?? $matcher($value) !! ($value ~~ $matcher)) {
					if $k {
						take $index;
					}
					elsif $kv {
						take $index;
						take $value;
					}
					elsif $p {
						take ($index => $value);
					}
					else {
						take $value;
					}
				}
			}
		}, self)
	}

	# The indices of the values, from 0; `kv` gives index and value one
	# after the other, `pairs` pairs of them, `antipairs` pairs of value and
	# index. A value that is no list is a list of itself. The values are
	# those of the list, an element of an array in its container, so that
	# `for @a.kv -> $i, $v is rw` writes to the array. Each is a sequence
	# made as it is read, lazy when the list is; a type object gives an
	# empty list.
	method keys() {
		return () unless self.defined;
		SEQUENCE-LAZY-LIKE(gather {
			my $index = 0;
			for self -> Mu \value {
				take $index;
				$index++;
			}
		}, self)
	}

	method kv() {
		return () unless self.defined;
		SEQUENCE-LAZY-LIKE(gather {
			my $index = 0;
			for self -> Mu \value {
				take $index;
				take-rw value;
				$index++;
			}
		}, self)
	}

	method pairs() {
		return () unless self.defined;
		SEQUENCE-LAZY-LIKE(gather {
			my $index = 0;
			for self -> Mu \value {
				take Pair.new($index, value);
				$index++;
			}
		}, self)
	}

	method antipairs() {
		return () unless self.defined;
		SEQUENCE-LAZY-LIKE(gather {
			my $index = 0;
			for self -> Mu \value {
				# The index out of its variable, which goes on counting.
				take Pair.new(value, $index<>);
				$index++;
			}
		}, self)
	}

	# Every pair of the list turned round, as `Pair.invert` turns it: a
	# value that is a list gives one pair per element. Anything but a pair
	# among the values is an error.
	method invert() {
		SEQUENCE-LAZY-LIKE(gather {
			for self -> Mu \pair {
				unless pair ~~ Pair {
					die X::TypeCheck.new(operation => 'invert', got => pair.WHAT, expected => Pair);
				}
				for pair.invert -> Mu \inverted {
					take inverted;
				}
			}
		}, self)
	}

	# The first value of the list the matcher accepts, as `grep` decides,
	# or `Nil`; with `:end` the last one. Without a matcher the first value
	# is the answer. `:k`, `:kv` and `:p` give what they give for `grep`.
	method first(Mu $matcher = Mu, :$end, :$k, :$v, :$kv, :$p) {
		if $matcher.defined && $matcher ~~ Bool {
			die X::Match::Bool.new(type => '.first');
		}
		my $calls = $matcher.defined && $matcher ~~ Callable && !($matcher ~~ Regex);
		# Code that takes several arguments is given that many values at a
		# time; the answer is the first group it accepts.
		my $group = $calls ?? $matcher.count !! 1;
		if $group ~~ Int && $group > 1 && !$end {
			my $taken = [];
			my $at = 0;
			my $next = 0;
			for self -> Mu \value {
				$taken.push(value);
				$next++;
				if $taken.elems == $group {
					my $values = $taken;
					my $first = $at;
					$taken = [];
					$at = $next;
					return $k ?? $first !! $values.List if $matcher(|$values);
				}
			}
			if $taken.elems && $matcher(|$taken) {
				return $k ?? $at !! $taken.List;
			}
			return Nil;
		}
		my $found = False;
		my $index = 0;
		my $hit;
		if $end {
			my $values = self.list;
			$index = $values.elems;
			while $index > 0 {
				$index--;
				my $value = $values[$index];
				if ($calls ?? $matcher($value) !! ($value ~~ $matcher)) {
					$found = True;
					$hit = $value;
					last;
				}
			}
		}
		else {
			for self -> $value {
				if ($calls ?? $matcher($value) !! ($value ~~ $matcher)) {
					$found = True;
					$hit = $value;
					last;
				}
				$index++;
			}
		}
		return Nil unless $found;
		return $index if $k;
		return ($index => $hit) if $p;
		return ($index, $hit) if $kv;
		$hit
	}

	# The last value, or with a count the Seq of that many last values
	# (all of them when there are fewer). A list without a known end has no
	# last values to give.
	method tail($count?) {
		my $values = self.list;
		die X::Cannot::Lazy.new(action => 'tail') if $values.is-lazy;
		my $total = $values.elems;
		if !$count.defined {
			return $total > 0 ?? $values[$total - 1] !! Nil;
		}
		my $wanted = $count ~~ Whatever ?? $total !! ($count < 0 ?? 0 !! $count.Int);
		my $from = $wanted >= $total ?? 0 !! $total - $wanted;
		my @last;
		while $from < $total {
			@last.push($values[$from]);
			$from++;
		}
		@last.List.Seq
	}

	# The values folded from the left with the operator; no values give
	# what the operator gives without arguments, one value what it gives
	# for that value alone.
	method reduce(&op) {
		my $fold = METAOP_REDUCE_LEFT(&op);
		$fold(self.list)
	}

	# One value picked at random, or with a count that many different
	# values (all of them, in random order, for `*` or a count that is too
	# large). A list without a known end cannot be picked from.
	method pick($count?) {
		die X::Cannot::Lazy.new(action => '.pick from', what => 'List') if self.is-lazy;
		my @values = self.list;
		if !$count.defined {
			return @values.elems > 0 ?? @values[(rand * @values.elems).Int] !! Nil;
		}
		my $wanted = $count ~~ Whatever ?? @values.elems !! ($count < 0 ?? 0 !! $count.Int);
		my @chosen;
		my $left = @values.elems;
		while @chosen.elems < $wanted && $left > 0 {
			my $index = (rand * $left).Int;
			@chosen.push(@values[$index]);
			$left--;
			@values[$index] = @values[$left];
		}
		@chosen.List.Seq
	}

	# One value picked at random, or with a count that many values, each
	# picked from all of them again; `*` goes on without end. A list without
	# a known end cannot be rolled from.
	method roll($count?) {
		die X::Cannot::Lazy.new(action => '.roll from', what => 'List') if self.is-lazy;
		my @values = self.list;
		if !$count.defined {
			return @values.elems > 0 ?? @values[(rand * @values.elems).Int] !! Nil;
		}
		if $count ~~ Whatever || $count == Inf {
			return SEQUENCE-LAZY(gather {
				loop {
					take @values[(rand * @values.elems).Int];
				}
			});
		}
		my @chosen;
		my $made = 0;
		while $made < $count && @values.elems > 0 {
			@chosen.push(@values[(rand * @values.elems).Int]);
			$made++;
		}
		@chosen.List.Seq
	}

	# The pairs of the list (or of the single pair) as a map or a hash.
	method Map() { Map.new(self.list) }
	method Hash() { Hash.new(self.list) }
}

# A `Seq` as one value: what its values are together. The values are
# produced as far as the answer needs them.
class RakuKit::Core::Seq {
	method Bool() {
		return False unless self.defined;
		for self {
			return True;
		}
		False
	}

	method Numeric() {
		return 0 unless self.defined;
		self.elems
	}

	method Int() {
		return 0 unless self.defined;
		self.elems
	}

	# A lazy sequence is not produced for its text: it is `...`.
	method Str() {
		return '' unless self.defined;
		return '...' if self.is-lazy;
		self.list.Str
	}

	method gist() {
		return '(Seq)' unless self.defined;
		self.list.gist
	}

	method raku() {
		return 'Seq' unless self.defined;
		self.list.raku ~ '.Seq'
	}

	method join($separator = '') {
		return '' unless self.defined;
		return '...' if self.is-lazy;
		self.list.join($separator)
	}
}

# The values as a `Slip`: they join the list that holds the call.
sub slip(+@values) {
	@values.Slip
}

# `** + 1`, `**.abs`: the compiler gives the operation on `**` as code of
# one argument, and this makes of it a routine that applies it to each of
# the values it is called with, flattened. The results come as a `Seq`,
# lazy when the values are.
sub HYPERWHATEVER-CODE(&code) {
	sub (*@_) { @_.map(&code) }
}

# `flat` of a source without a known end: the interpreter hands it here,
# so that its values are taken apart only as they are asked for.
# `FLAT-PIECE` takes one value apart as `flat` does (a value held in a
# container stays one value, which is why it is given as it lies), and
# `take-rw` keeps such a container in the result.
sub FLAT-LAZY(\source) {
	SEQUENCE-LAZY-LIKE(gather {
		for source -> Mu \value {
			for FLAT-PIECE(value) -> Mu \piece {
				take-rw piece;
			}
		}
	}, source)
}

# What a value is taken apart as in a signature written behind a parameter
# or on the right of a smartmatch. An object stands for its public
# attributes, by name; what has no attributes of its own (numbers, text,
# code, `*`) cannot be taken apart.
class RakuKit::Core::Mu {
	method Capture() {
		my %hash;
		if self.defined {
			for self.^attributes -> $attr {
				if $attr.has_accessor {
					my $name = $attr.name.substr(2);
					unless %hash{$name}:exists {
						%hash{$name} = self."$name"();
					}
				}
			}
		}
		Capture.new(hash => %hash)
	}
}

class RakuKit::Core::Int {
	method Capture() { die X::Cannot::Capture.new(what => self) }
}

class RakuKit::Core::Bool {
	method Capture() { die X::Cannot::Capture.new(what => self) }
}

class RakuKit::Core::Num {
	method Capture() { die X::Cannot::Capture.new(what => self) }
}

class RakuKit::Core::Str {
	method Capture() { die X::Cannot::Capture.new(what => self) }
}

class RakuKit::Core::Code {
	method Capture() { die X::Cannot::Capture.new(what => self) }
}

class RakuKit::Core::Whatever {
	method Capture() { die X::Cannot::Capture.new(what => self) }
}

class RakuKit::Core::HyperWhatever {
	method Capture() { die X::Cannot::Capture.new(what => self) }
}

class RakuKit::Core::Signature {
	method Capture() { die X::Cannot::Capture.new(what => self) }
}

class RakuKit::Core::Version {
	method Capture() { die X::Cannot::Capture.new(what => self) }
}

class RakuKit::Core::Rat {
	method Capture() {
		Capture.new(hash => { numerator => self.numerator, denominator => self.denominator })
	}
}

class RakuKit::Core::FatRat {
	method Capture() {
		Capture.new(hash => { numerator => self.numerator, denominator => self.denominator })
	}
}

class RakuKit::Core::Range {
	method Capture() {
		Capture.new(hash => {
			min => self.min, max => self.max,
			excludes-min => self.excludes-min, excludes-max => self.excludes-max,
			infinite => self.infinite, is-int => self.is-int,
		})
	}
}

class RakuKit::Core::Map {
	# What a hash accepts as the right side of a smartmatch: another hash
	# that is equivalent to it whatever the order of its keys, a regex
	# that matches one of its keys, a list (or anything that lists) one of
	# whose elements is a key, a single value that is a key. A type object
	# is accepted as any type object is, by its type.
	method ACCEPTS(Mu $topic) {
		return TYPE-ACCEPTS(self, $topic) unless self.defined;
		return False unless $topic.defined;
		if $topic.isa(Map) {
			return self eqv $topic;
		}
		if $topic.isa(Regex) {
			for self.keys -> $key {
				if $topic.ACCEPTS($key) {
					return True;
				}
			}
			return False;
		}
		my %hash := self;
		if $topic ~~ Positional || $topic.isa(Range) || !($topic ~~ Cool) {
			for $topic.list -> $element {
				if %hash{~$element}:exists {
					return True;
				}
			}
			return False;
		}
		%hash{~$topic}:exists
	}
}

class RakuKit::Core::Pair {
	# The pair turned round, as a sequence of one pair. A type object has
	# no pairs to give.
	method antipairs() {
		return () unless self.defined;
		(Pair.new(self.value, self.key),).Seq
	}

	# One pair per value, each with the key as its value: what is
	# `Iterable` (a list, a sequence, a range, a hash, in a container or
	# not) gives one pair per element (an inner list is one element, a
	# hash gives its pairs); anything else (a set too, a type object) one
	# pair.
	method invert() {
		return () unless self.defined;
		my \value = self.value;
		my @inverted;
		if value.defined && value ~~ Iterable {
			for value.list -> \element {
				@inverted.push(Pair.new(element, self.key));
			}
		}
		else {
			@inverted.push(Pair.new(value, self.key));
		}
		@inverted.List.Seq
	}
}

# The sequence operator: `seeds ... endpoint`. The values on the left come
# first; code at the end of them, or a rule deduced from the last of them,
# makes each next value from the values before it. The sequence ends with
# the first value the endpoint accepts (a smartmatch, or a call of code
# with as many of the last values as the code takes), and never when the
# endpoint is `*` or `Inf`; it is lazy then. A list on the right is the
# endpoint and values that follow the sequence. `...^` leaves out the value
# the endpoint accepts, `^...` the first value, `^...^` both.
#
# Several operators in a row (`1 ... 5 ... 1`) make one sequence of pieces:
# an endpoint that is a number or a string begins the next piece and is
# left out of the one before; any other endpoint ends its piece, and the
# next one begins with the values behind it.
#
# The values are made as they are asked for, in a `gather`. The code that
# makes them is called here, not from a routine written in Swift, so a
# `last` in it ends the sequence.

sub infix:<...>(Mu \left, Mu \right, |more) {
	my \rest = more.list;
	rest.elems
		?? sequence-chain(left, right, rest, False)
		!! sequence-pair(left, right, False, False)
}

sub infix:<...^>(Mu \left, Mu \right) {
	sequence-pair(left, right, True, False)
}

sub infix:<^...>(Mu \left, Mu \right, |more) {
	my \rest = more.list;
	rest.elems
		?? sequence-chain(left, right, rest, True)
		!! sequence-pair(left, right, False, True)
}

# Several of these in a row leave out only the first value.
sub infix:<^...^>(Mu \left, Mu \right, |more) {
	my \rest = more.list;
	rest.elems
		?? sequence-chain(left, right, rest, True)
		!! sequence-pair(left, right, True, True)
}

# What a rule deduced for a sequence gives in place of a value past the
# endpoint, and what a deduction answers when the piece has no more values.
my class SequenceStop {
}

# One operator: its piece, then the values behind the endpoint, unless the
# endpoint never comes.
my sub sequence-pair(Mu \left, Mu \right, $exclude, $skip-first) {
	my @ends = sequence-ends(right);
	unless @ends.elems {
		die X::Cannot::Empty.new(
			action => 'get sequence endpoint', what => 'list (use * or :!elems instead?)');
	}
	my $endpoint = @ends[0];
	my $endless = sequence-endless($endpoint);
	my &give = sequence-output($skip-first);
	my \made = gather {
		sequence-piece(left, $endpoint, $exclude, &give);
		unless $endless {
			my $index = 1;
			while $index < @ends.elems {
				give(@ends[$index]);
				$index++;
			}
		}
	};
	$endless ?? SEQUENCE-LAZY(made) !! made
}

# Several operators in a row. Every endpoint is known before the first
# value is made.
my sub sequence-chain(Mu \left, Mu \right, \rest, $skip-first) {
	my @operands;
	@operands.push(left);
	@operands.push(right);
	my $index = 0;
	while $index < rest.elems {
		@operands.push(rest[$index]);
		$index++;
	}
	my $last = @operands.elems - 1;
	my @starts;
	my @ends;
	my @excluded;
	@starts.push(sequence-values(@operands[0]));
	$index = 1;
	while $index <= $last {
		my \operand = sequence-values(@operands[$index]);
		unless operand.is-lazy || operand.elems {
			die X::Cannot::Empty.new(
				action => 'get sequence endpoint', what => 'list (use * or :!elems instead?)');
		}
		my $endpoint = operand[0];
		my $begins = $endpoint.WHAT !=== Junction && ($endpoint ~~ Numeric || $endpoint ~~ Stringy);
		@ends.push($endpoint);
		@excluded.push($begins);
		@starts.push($begins ?? operand !! sequence-rest(operand));
		$index++;
	}
	my &give = sequence-output($skip-first);
	gather {
		my $piece = 0;
		while $piece < $last {
			sequence-piece(@starts[$piece], @ends[$piece], @excluded[$piece], &give);
			$piece++;
		}
		my \behind = @starts[$last];
		my $lazy = behind.is-lazy;
		my $at = 0;
		while $lazy || $at < behind.elems {
			my \value = behind[$at];
			last if $lazy && sequence-ended(behind, $at, value);
			give(value);
			$at++;
		}
	}
}

# The endpoint and what follows it: the elements of a list on the right
# (also of one held in a scalar), or the value alone. Of a list without an
# end, only the first element counts.
my sub sequence-ends(Mu \right) {
	if right.WHAT === Junction || !right.defined {
		return (right,);
	}
	if right ~~ Positional || right ~~ Seq || right ~~ Range {
		return right.is-lazy ?? (right[0],) !! right.list;
	}
	(right,)
}

# The values one side of an operator stands for: the elements of a list,
# the pairs of a hash, or the value itself. A list without a known end is
# given as it is, to be read by position.
my sub sequence-values(Mu \side) {
	if side.WHAT === Junction || !side.defined {
		return (side,);
	}
	if side ~~ Positional || side ~~ Seq || side ~~ Range {
		return side.is-lazy ?? side !! side.list;
	}
	if side ~~ Associative && !(side ~~ Pair) {
		return side.list;
	}
	(side,)
}

# True when `value`, read at `$index` of a list without a known end, is not
# one of its values but lies past them. A list or an array has an end once
# its values have run out (`is-lazy` gives `False` from then on); read past
# it, it gives `Nil` or an element not assigned yet. A `Seq` read past its
# last value gives `Nil`.
my sub sequence-ended(\source, $index, Mu \value) {
	return $index >= source.elems unless source.is-lazy;
	value.WHAT === Nil
}

# The values of a list but the first; of a list without a known end, as
# they are asked for.
my sub sequence-rest(\items) {
	if items.is-lazy {
		return SEQUENCE-LAZY(gather {
			my $index = 1;
			loop {
				my \value = items[$index];
				last if sequence-ended(items, $index, value);
				take value;
				$index++;
			}
		});
	}
	my @rest;
	my $index = 1;
	while $index < items.elems {
		@rest.push(items[$index]);
		$index++;
	}
	@rest.List
}

# True for an endpoint no value reaches: `*` and `Inf`.
my sub sequence-endless(Mu $endpoint) {
	return False if $endpoint.WHAT === Junction;
	$endpoint ~~ Whatever || ($endpoint.defined && $endpoint ~~ Num && $endpoint == Inf)
}

# The routine that hands the values of a sequence to its `gather`: every
# value, but the first one when the sequence leaves it out (of a `Slip`
# given first, its first value).
my sub sequence-output($skip-first) {
	my $skip = $skip-first;
	sub (Mu \value) {
		if $skip {
			if value.WHAT === Slip {
				my @values = value.list;
				if @values.elems {
					$skip = False;
					my $index = 1;
					while $index < @values.elems {
						take @values[$index]<>;
						$index++;
					}
				}
				return;
			}
			$skip = False;
			return;
		}
		# A value, never the variable that held it: a list among the values
		# is flattened by `flat` as any list outside of a container is.
		take value<>;
	}
}

# One piece of a sequence, handed to `&give`: the values on the left up to
# the first one the endpoint accepts; then values made from the last of
# them, by the code that ends the left side or by a rule deduced from them,
# up to the first one the endpoint accepts. With `$exclude` that value is
# left out.
my sub sequence-piece(Mu \seeds, Mu $endpoint, $exclude, &give) {
	my $endless = sequence-endless($endpoint);
	# Code as the endpoint is given as many of the last values as it takes,
	# all of them when it is slurpy; a regex is matched as any endpoint.
	my $arity = 0;
	if !$endless && $endpoint.WHAT !=== Junction && $endpoint.defined
		&& $endpoint ~~ Code && !($endpoint ~~ Regex) {
		$arity = $endpoint.arity || $endpoint.count;
		$arity = -1 if $arity == Inf;
	}
	my @recent;
	my sub reached(Mu \value) {
		return False if $endless;
		return so $endpoint.ACCEPTS(value) if $arity == 0;
		@recent.push(value);
		if $arity > 0 {
			@recent.shift while @recent.elems > $arity;
			return False if @recent.elems < $arity;
		}
		so $endpoint(|@recent)
	}

	my @tail;
	my $generator;
	my $stopped = False;
	my $seen = False;
	my \source = sequence-values(seeds);
	my $lazy = source.is-lazy;
	my $total = $lazy ?? Inf !! source.elems;
	my $index = 0;
	while $index < $total {
		my \value = source[$index];
		last if $lazy && sequence-ended(source, $index, value);
		$index++;
		$seen = True;
		if value.WHAT !=== Junction && value ~~ Code {
			$generator = value;
			last;
		}
		if reached(value) {
			$stopped = True;
			@tail.push(value) unless $exclude;
			last;
		}
		@tail.push(value);
	}
	unless $seen {
		die X::Cannot::Empty.new(action => 'get sequence start value', what => 'list');
	}
	if $stopped {
		give($_) for @tail;
		return;
	}
	unless $generator.defined {
		give(@tail.shift) while @tail.elems > 3;
		my $rule = sequence-rule(@tail, $endpoint, $endless, &give);
		return if $rule.WHAT === SequenceStop;
		$generator = $rule;
	}
	give($_) for @tail;
	my $count = $generator.count;
	loop {
		@tail.shift while @tail.elems > $count;
		my \value = $generator(|@tail);
		last if value.WHAT === SequenceStop;
		if reached(value) {
			give(value) unless $exclude;
			last;
		}
		@tail.push(value);
		give(value);
	}
}

# The rule that makes the next value of a piece whose left side ends
# without code, from its last values (at most three, in `@tail`): for
# numbers the same difference or the same ratio, for other values the next
# one or the one before (`.succ`, `.pred`). Values the rule makes again are
# taken off `@tail`. `SequenceStop` when the piece has no more values: the
# rule leads away from the endpoint, or the values were handed out here.
my sub sequence-rule(@tail, Mu $endpoint, $endless, &give) {
	my $definite = !$endless && $endpoint.WHAT !=== Junction && $endpoint.defined;
	# A number the values of a numeric rule can pass: they stop there.
	my $bound = $definite && $endpoint ~~ Real && !($endpoint ~~ Bool);
	my $numbers = True;
	for @tail -> Mu $value {
		$numbers = False unless $value.WHAT !=== Junction && $value ~~ Real;
	}
	my $first = @tail[0];
	unless $numbers {
		# Without an endpoint, the values go on as they began.
		my $target = $endless ?? False !! $endpoint;
		if @tail.elems > 1 {
			return @tail[*-1].WHAT === $target.WHAT
				?? sequence-order(@tail[*-1], $target, $target)
				!! sequence-order(@tail[*-2], @tail[*-1], $target);
		}
		if $definite && $endpoint ~~ Stringy && $first ~~ Stringy {
			if $first.chars == 1 && $endpoint.chars == 1 {
				my $order = $first.ord cmp $endpoint.ord;
				return $order < 0
					?? -> Mu \value { value.ord.succ.chr }
					!! $order > 0
						?? -> Mu \value { value.ord.pred.chr }
						!! -> Mu \value { value };
			}
			if $first.chars == $endpoint.chars {
				# Every string of the characters between the two at the same
				# place, the first place changing slowest.
				my @places;
				my $place = 0;
				while $place < $first.chars {
					@places.push(sequence-characters($first.substr($place, 1), $endpoint.substr($place, 1)));
					$place++;
				}
				sequence-strings(@places, 0, '', &give);
				return SequenceStop;
			}
			if $first lt $endpoint {
				return -> Mu \value {
					my \following = value.succ;
					following gt $endpoint || following.chars > $endpoint.chars ?? SequenceStop !! following
				};
			}
			return -> Mu \value {
				my \following = value.pred;
				following lt $endpoint ?? SequenceStop !! following
			};
		}
		if $endless || ($definite && $endpoint ~~ Code) {
			return -> Mu \value { value.succ };
		}
		return sequence-order($first, $endpoint, $endpoint);
	}
	if @tail.elems == 3 {
		my $second = @tail[1];
		my $third = @tail[2];
		my $difference = $second - $first;
		if $difference == $third - $second {
			@tail.pop;
			@tail.pop;
			return sequence-arithmetic($first, $difference, $endpoint, $bound);
		}
		if $first != 0 && $second != 0 && $third != 0 {
			my $ratio = $second / $first;
			if $ratio == $third / $second {
				$ratio = $ratio.Int if $ratio ~~ Rat && $ratio.denominator == 1;
				@tail.pop;
				@tail.pop;
				return sequence-geometric($first, $ratio, $endpoint, $bound);
			}
		}
		die X::Sequence::Deduction.new(from => "$first,$second,$third");
	}
	if @tail.elems == 2 {
		my $difference = @tail[1] - $first;
		@tail.pop;
		return sequence-arithmetic($first, $difference, $endpoint, $bound);
	}
	if $bound {
		return $first < $endpoint
			?? -> Mu \value { my \following = value.succ; following > $endpoint ?? SequenceStop !! following }
			!! -> Mu \value { my \following = value.pred; following < $endpoint ?? SequenceStop !! following };
	}
	-> Mu \value { value.succ }
}

# The same difference between neighbours; with a bound, up to it.
my sub sequence-arithmetic($first, $difference, Mu $endpoint, $bound) {
	unless $bound {
		return -> Mu \value { value + $difference };
	}
	if $difference > 0 {
		return SequenceStop if $first > $endpoint;
		return -> Mu \value { my \following = value + $difference; following > $endpoint ?? SequenceStop !! following };
	}
	return SequenceStop if $first < $endpoint;
	-> Mu \value { my \following = value + $difference; following < $endpoint ?? SequenceStop !! following }
}

# The same ratio between neighbours; with a bound, up to it. A negative
# ratio changes the sign at every step: the values stop when their size
# jumps over the size of the bound.
my sub sequence-geometric($first, $ratio, Mu $endpoint, $bound) {
	unless $bound {
		return -> Mu \value { value * $ratio };
	}
	if $ratio > 0 {
		if $ratio > 1 {
			return SequenceStop if $first > $endpoint;
			return -> Mu \value { my \following = value * $ratio; following > $endpoint ?? SequenceStop !! following };
		}
		return SequenceStop if $first < $endpoint;
		return -> Mu \value { my \following = value * $ratio; following < $endpoint ?? SequenceStop !! following };
	}
	my $size = $endpoint.abs;
	-> Mu \value {
		my \following = value * $ratio;
		sign(value.abs - $size) == -sign(following.abs - $size) ?? SequenceStop !! following
	}
}

# The rule for values that are not numbers, from two of them in order: the
# next value when the second comes after the first, the one before when it
# comes before, the same value when they are equal. When both and the
# endpoint are of one type, the values stop past the endpoint (a string
# also when it grows longer than the endpoint).
my sub sequence-order(Mu \from, Mu \to, Mu $endpoint) {
	my $order = from cmp to;
	if from.WHAT === to.WHAT && to.WHAT === $endpoint.WHAT {
		if $order < 0 {
			return from ~~ Stringy
				?? -> Mu \value {
					my \following = value.succ;
					following after $endpoint || following.chars > $endpoint.chars ?? SequenceStop !! following
				}
				!! -> Mu \value { my \following = value.succ; following after $endpoint ?? SequenceStop !! following };
		}
		if $order > 0 {
			return -> Mu \value { value before $endpoint ?? SequenceStop !! value.pred };
		}
		return -> Mu \value { value };
	}
	$order < 0
		?? -> Mu \value { value.succ }
		!! $order > 0
			?? -> Mu \value { value.pred }
			!! -> Mu \value { value }
}

# The characters from one to another, by their code points, both included.
my sub sequence-characters($from, $to) {
	my @characters;
	my $code = $from.ord;
	my $last = $to.ord;
	my $step = $code <= $last ?? 1 !! -1;
	loop {
		@characters.push($code.chr);
		last if $code == $last;
		$code += $step;
	}
	@characters
}

# Every string made of one character of each place, in order.
my sub sequence-strings(@places, $depth, $prefix, &give) {
	if $depth == @places.elems {
		give($prefix);
		return;
	}
	for @places[$depth].list -> $character {
		sequence-strings(@places, $depth + 1, $prefix ~ $character, &give);
	}
}
