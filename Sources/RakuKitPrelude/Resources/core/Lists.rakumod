# Routines and methods of the core that walk lists, loaded when the
# interpreter starts.
#
# The named routines below are routines of the library: every unit calls
# them by name. The methods of a class named `RakuKit::Core::<Type>` are
# methods of that type.
#
# The code a list is walked with runs as code of the language, not under a
# routine written in Swift: a `next` or a `last` in it reaches the loop
# here. The sequences `map` and `grep` give are made by `gather`, marked
# with `SEQUENCE-PASSES-TAKE`: they hand their own values over with
# `PRODUCE` (`PRODUCE-RW` for a container), so a `take` in the code of the
# program passes them by and reaches the `gather` around the place where
# the sequence is read. Every sequence made here is marked so, also one
# that calls no code: it may read a sequence whose code does.

# `map { … }, 1, 2, 3` and the other routine forms: the method of the list
# of the values.
#
# The values follow the single-argument rule: a list given alone gives its
# elements, a list among several values is one value.
sub map($code, +@values) {
	@values.map($code)
}

# `nodemap`: the method of the value, which is not taken apart.
sub nodemap($code, \values) {
	values.nodemap($code)
}

sub grep(Mu $matcher, +@values, *%adverbs) {
	if $matcher.defined && $matcher ~~ Bool {
		die X::Match::Bool.new(type => 'grep');
	}
	@values.grep($matcher, |%adverbs)
}

# `skip 2, @a`: the values follow the single-argument rule, as for `map`.
sub skip($count, +@values) {
	@values.skip($count)
}

# The routine form gives the value without its container, as every routine
# does: the values it was given are a list of its own.
sub first(Mu $matcher, +@values, *%adverbs) {
	if $matcher.defined && $matcher ~~ Bool {
		die X::Match::Bool.new(type => 'first');
	}
	@values.first($matcher, |%adverbs)
}

# The form of the answer the adverbs of `grep` and `first` ask for: 'k',
# 'kv', 'p', or 'v' (also for no adverb, and for a negated `:k`, `:kv` or
# `:p`); 'negated' for a negated `:v`. An adverb they do not know, or more
# than one adverb, is a mistake: the answer is then the `X::Adverb` that
# says so, for `$what` called on a value of `type`.
my sub answer-form(%adverbs, $what, Mu \type) {
	my @names = %adverbs.keys.sort;
	return 'v' unless @names.elems;
	if @names.elems > 1 {
		return X::Adverb.new(
			what => $what,
			source => type.raku,
			nogo => @names.grep({ answer-adverb($_) }).List,
			unexpected => @names.grep({ !answer-adverb($_) }).List);
	}
	my $name = @names[0];
	my $known = $name eq 'k' || $name eq 'kv' || $name eq 'p';
	if %adverbs{$name} {
		return $name if $known || $name eq 'v';
	}
	else {
		return 'v' if $known;
		return 'negated' if $name eq 'v';
	}
	X::Adverb.new(what => $what, source => type.raku, unexpected => ($name,))
}

# The values a method walks. A `Seq` is taken when the method is called,
# not when its result is read: it cannot be read again afterwards unless
# its values are kept (`.cache`).
my sub walked-values(Mu \source) is raw {
	return source unless source.defined && source ~~ Seq;
	source.list
}

# Whether a name among several adverbs is one of those that choose the form
# of the answer; any name with one of their letters is taken for one.
my sub answer-adverb($name) {
	$name.contains('k') || $name.contains('v') || $name.contains('p')
}

# What `first` gives for the value it found at `$index`, in the form the
# adverbs ask for: the value itself is given in its container, so that an
# element of an array can be assigned through it.
my sub first-answer(Mu $form, $index, Mu \value) is raw {
	if $form ~~ Exception {
		fail $form;
	}
	return $index if $form eq 'k';
	return Pair.new($index, value) if $form eq 'p';
	return ($index, value) if $form eq 'kv';
	fail 'Specified a negated :v adverb' if $form eq 'negated';
	value
}

# What `pick` and `roll` choose from: the type object of an enumeration
# stands for its values, which its package holds; anything else is a list.
my sub values-to-choose-from(Mu \source) is raw {
	if !source.defined && source ~~ Enumeration {
		my @values = source.WHO.values;
		return @values.List if @values.elems;
	}
	# With several dimensions they are read by number from the leaves.
	HAS-DIMENSIONS(source) ?? SHAPED-LEAVES(source) !! source.list
}

# How many values `pick` is asked for; `Inf` for all of them.
my sub pick-count($count, $elems) {
	my $wanted = $count ~~ Callable ?? $count($elems) !! $count;
	return Inf if $wanted ~~ Whatever || $wanted == Inf;
	$wanted = $wanted.Int;
	if $wanted < 0 {
		die X::OutOfRange.new(what => 'Coercion to UInt', got => $wanted, range => '0..^Inf');
	}
	$wanted
}

# Up to `$wanted` of the values, each once, in random order: a value that
# was picked gives its place to the last one not picked yet.
my sub picked-values(\values, $wanted) {
	my @left = values;
	my $count = @left.elems;
	my @picked;
	while $count > 0 && @picked.elems < $wanted {
		my $index = (rand * $count).Int;
		$count--;
		@picked.push(@left[$index]);
		@left[$index] = @left[$count];
	}
	@picked.List
}

# The types a value of the type is of, the nearest first: its classes, each
# followed by the roles that come with it and not with the next one.
my sub types-from(Mu \type) {
	# A role has no order of classes of its own.
	my @classes = (try type.^mro) // (type, Any, Mu);
	my @roles = type.^roles(:mro);
	@roles.append(Stringy, Real, Numeric, Positional, Associative, Iterable, Callable);
	my @types;
	for @classes.kv -> $index, Mu \holder {
		@types.push(holder);
		for @roles -> Mu \held {
			next unless holder ~~ held;
			@types.push(held) unless $index + 1 < @classes.elems && @classes[$index + 1] ~~ held;
		}
	}
	@types
}

# `combinations(5, 2)`, and `permutations(3)` below: a number stands for the
# numbers below it, a list for its values.
sub combinations($from, $size?) {
	my \values = $from ~~ Iterable ?? $from<> !! ^($from.Int max 0);
	$size.defined ?? values.combinations($size) !! values.combinations
}

# Every order of the numbers below `count`, the first one ascending, the
# last one descending. How many there are is known without making them, so
# that they can be counted when there are too many to be read.
my class PositionOrders does PredictiveIterator {
	has $!count;
	has $!left;
	has @!order;

	submethod BUILD(:$count) {
		$!count = $count;
		$!left = [*] 1..$count;
	}

	method pull-one() {
		return IterationEnd unless $!left;
		if $!count > 20 {
			die "Cowardly refusing to permutate more than 20 elements, tried $!count";
		}
		$!left--;
		if @!order.elems {
			# The last number with a larger one behind it changes places with
			# the last larger one; what is behind it then goes up again.
			my $pivot = $!count - 2;
			$pivot-- while @!order[$pivot] > @!order[$pivot + 1];
			my $other = $!count - 1;
			$other-- while @!order[$other] < @!order[$pivot];
			my $number = @!order[$pivot];
			@!order[$pivot] = @!order[$other];
			@!order[$other] = $number;
			@!order.append(@!order.splice($pivot + 1).reverse);
		}
		else {
			@!order = ^$!count;
		}
		@!order.List
	}

	method count-only() { $!left }

	method bool-only() { $!left > 0 }
}

sub permutations($from) {
	return $from.permutations if $from ~~ Iterable;
	my $count = $from.Int max 0;
	# Few enough to be made at once, or one at a time.
	$count < 10 ?? (^$count).permutations !! Seq.new(PositionOrders.new(count => $count))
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
	# gives none, `last` ends the sequence. Code of one argument is given an
	# element of an array in its container: `$_` in it is the element, and
	# when the code gives that container back (`{ $_ }`, `-> $v is rw { $v }`)
	# the sequence has it too, so that assigning to the value of the
	# sequence assigns to the element.
	method map($code) {
		# Code that cannot say how many arguments it takes is given one. The
		# type is asked first: `.can` makes a list of methods, which costs
		# more than all else a short list needs here.
		my $count = 1;
		if $code ~~ Code || $code.can('count') {
			my $declared = $code.count;
			if $declared ~~ Int && $declared > 1 {
				$count = $declared;
			}
		}
		my \source = walked-values(self);
		# Called code can end the values with `last`, so `.eager` reads such
		# a sequence to its end even over a list without one; `* + 1` cannot,
		# and such a sequence refuses to be read whole.
		my $ends-by-code = $code ~~ Callable && !($code ~~ WhateverCode);
		# The sequence is lazy, and refuses to be counted, when the list is.
		SEQUENCE-LAZY-LIKE(SEQUENCE-PASSES-TAKE(gather {
			if $count == 1 && source ~~ Range {
				# The elements of a range are no containers, so what the code
				# gives is never one of them: it is handed over as a value.
				for source -> $value is raw {
					PRODUCE($code($value));
				}
			}
			elsif $count == 1 {
				# A parameter that is raw and a variable that is bound, not
				# assigned, hold what they are given as it is, container
				# included, and cost no cell of their own in every turn: the
				# variable is declared once, for all the turns.
				my $result;
				for source -> $value is raw {
					$result := $code($value);
					if $result =:= $value {
						PRODUCE-RW($result);
					}
					else {
						PRODUCE($result);
					}
				}
			}
			else {
				# The values are taken as they come, so that a list without a
				# known end is not asked for all of them first. A group is set
				# aside before the code runs: a `next` in it goes on with the
				# next one.
				my $arguments = [];
				for source -> $value is raw {
					$arguments.push($value);
					if $arguments.elems == $count {
						my $group = $arguments;
						$arguments = [];
						PRODUCE($code(|$group));
					}
				}
				PRODUCE($code(|$arguments)) if $arguments.elems;
			}
		}), source, $ends-by-code)
	}

	# The values `map` gives, flattened.
	method flatmap($code) {
		self.map($code).flat
	}

	# The values the code gives for the values of the list, each one value:
	# the code is given every value as it is, without going into the lists
	# among them, and what it gives is not flattened either. All of them are
	# made at once, into a `List`; a list without an end is refused. `next`
	# gives no value, `last` ends the list. A hash or a map gives one of its
	# own type, with the same keys for the values the code gives.
	method nodemap($code) {
		if self.DEFINITE && self ~~ Associative {
			my @keys = self.keys;
			my @values = self.values.nodemap($code);
			return self.new(@keys Z=> @values);
		}
		# An empty `Slip` is not defined, but is a value all the same.
		return Empty if self.DEFINITE && self ~~ Slip && self.elems == 0;
		my \source = walked-values(self);
		if source.is-lazy {
			fail X::Cannot::Lazy.new(action => 'nodemap');
		}
		my $count = $code.count;
		unless $count == 1 || $count == Inf {
			die ".nodemap only supports Callables with a single parameter, got $count";
		}
		my @results;
		for source -> Mu \value {
			my \result = $code(value);
			@results[@results.elems] := result;
		}
		@results.List
	}

	# The values of the list the matcher accepts, as they are asked for:
	# code is called with the value and its answer taken for true or false,
	# anything else is smartmatched against. With `:k` the indices are
	# given, with `:kv` index and value one after the other, with `:p`
	# pairs of them. An element of an array is given in its container, to
	# the matcher and in the answer, so that both can assign to it. An
	# adverb `grep` does not know, a negated `:v` or two adverbs at once are
	# an error before anything is read.
	method grep(Mu $matcher, *%adverbs) {
		if $matcher.defined && $matcher ~~ Bool {
			die X::Match::Bool.new(type => '.grep');
		}
		my $form = answer-form(%adverbs, 'grep', self.WHAT);
		if $form ~~ Exception {
			$form.throw;
		}
		if $form eq 'negated' {
			die X::Adverb.new(what => 'grep', source => self.WHAT.raku, unexpected => ('v',));
		}
		my $k = $form eq 'k';
		my $kv = $form eq 'kv';
		my $p = $form eq 'p';
		my $calls = $matcher.defined && $matcher ~~ Callable && !($matcher ~~ Regex);
		# Only called code can end the values with `last`, as for `map`.
		my $ends-by-code = $calls && !($matcher ~~ WhateverCode);
		# Code that takes several arguments is given that many values at a
		# time, and what it accepts is the group of them.
		my $group = $calls ?? $matcher.count !! 1;
		my \source = walked-values(self);
		if $group ~~ Int && $group > 1 {
			# The values are taken as they come, as for `map`; `:k` gives
			# the index of the first value of a group.
			return SEQUENCE-LAZY-LIKE(SEQUENCE-PASSES-TAKE(gather {
				my $taken = [];
				my $at = 0;
				my $next = 0;
				for source -> $value is raw {
					$taken.push($value);
					$next++;
					if $taken.elems == $group {
						my $values = $taken;
						my $first = $at;
						$taken = [];
						$at = $next;
						PRODUCE($k ?? $first !! $values.List) if $matcher(|$values);
					}
				}
				if $taken.elems {
					PRODUCE($k ?? $at !! $taken.List) if $matcher(|$taken);
				}
			}), source, $ends-by-code);
		}
		SEQUENCE-LAZY-LIKE(SEQUENCE-PASSES-TAKE(gather {
			my $index = -1;
			# Raw, as in `map`: the element in its container, without a cell
			# of its own in every turn.
			for source -> $value is raw {
				$index++;
				if ($calls ?? $matcher($value) !! ($value ~~ $matcher)) {
					if $k {
						PRODUCE($index);
					}
					elsif $kv {
						PRODUCE($index);
						PRODUCE-RW($value);
					}
					elsif $p {
						PRODUCE(Pair.new($index<>, $value));
					}
					else {
						PRODUCE-RW($value);
					}
				}
			}
		}), source, $ends-by-code)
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
		return SHAPED-INDEXED(self, 'keys') if HAS-DIMENSIONS(self);
		SEQUENCE-LAZY-LIKE(SEQUENCE-PASSES-TAKE(gather {
			my $index = 0;
			for self -> Mu \value {
				PRODUCE($index);
				$index++;
			}
		}), self)
	}

	method kv() {
		return () unless self.defined;
		return SHAPED-INDEXED(self, 'kv') if HAS-DIMENSIONS(self);
		SEQUENCE-LAZY-LIKE(SEQUENCE-PASSES-TAKE(gather {
			my $index = 0;
			for self -> Mu \value {
				PRODUCE($index);
				PRODUCE-RW(value);
				$index++;
			}
		}), self)
	}

	method pairs() {
		return () unless self.defined;
		return SHAPED-INDEXED(self, 'pairs') if HAS-DIMENSIONS(self);
		SEQUENCE-LAZY-LIKE(SEQUENCE-PASSES-TAKE(gather {
			my $index = 0;
			for self -> Mu \value {
				PRODUCE(Pair.new($index, value));
				$index++;
			}
		}), self)
	}

	method antipairs() {
		return () unless self.defined;
		return SHAPED-INDEXED(self, 'antipairs') if HAS-DIMENSIONS(self);
		SEQUENCE-LAZY-LIKE(SEQUENCE-PASSES-TAKE(gather {
			my $index = 0;
			for self -> Mu \value {
				# The index out of its variable, which goes on counting.
				PRODUCE(Pair.new(value, $index<>));
				$index++;
			}
		}), self)
	}

	# Every pair of the list turned round, as `Pair.invert` turns it: a
	# value that is a list gives one pair per element. Anything but a pair
	# among the values is an error. Nothing for a type object.
	method invert() {
		return () unless self.defined;
		return SHAPED-INDEXED(self, 'invert') if HAS-DIMENSIONS(self);
		SEQUENCE-LAZY-LIKE(SEQUENCE-PASSES-TAKE(gather {
			for self -> Mu \pair {
				unless pair ~~ Pair {
					die X::TypeCheck.new(operation => 'invert', got => pair.WHAT, expected => Pair);
				}
				for pair.invert -> Mu \inverted {
					PRODUCE(inverted);
				}
			}
		}), self)
	}

	# The first value of the list the matcher accepts, as `grep` decides,
	# or `Nil`; with `:end` the last one. Without a matcher the first value
	# is the answer. `:k`, `:kv` and `:p` give what they give for `grep`.
	# An element of an array is given in its container, so that it can be
	# assigned to (`@a.first(* > 2) = 0`). An adverb `first` does not know,
	# a negated `:v` or two adverbs at once make the answer a failure when
	# a value is found.
	method first(Mu $matcher = Mu, :$end, *%adverbs) is raw {
		if $matcher.defined && $matcher ~~ Bool {
			die X::Match::Bool.new(type => '.first');
		}
		my $form = answer-form(%adverbs, $end ?? 'first :end' !! 'first', self.WHAT);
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
					return first-answer($form, $first, $values.List) if $matcher(|$values);
				}
			}
			if $taken.elems && $matcher(|$taken) {
				return first-answer($form, $at, $taken.List);
			}
			return Nil;
		}
		if $end {
			my $values = HAS-DIMENSIONS(self) ?? SHAPED-LEAVES(self) !! self.list;
			my $index = $values.elems;
			while $index > 0 {
				$index--;
				if ($calls ?? $matcher($values[$index]) !! ($values[$index] ~~ $matcher)) {
					return first-answer($form, $index, $values[$index]);
				}
			}
			return Nil;
		}
		my $index = 0;
		for self -> Mu \value {
			if ($calls ?? $matcher(value) !! (value ~~ $matcher)) {
				return first-answer($form, $index, value);
			}
			$index++;
		}
		Nil
	}

	# The last value, or with a count the Seq of that many last values
	# (all of them when there are fewer). A list without a known end has no
	# last values to give. Code (`*-2`) is given 0 and says how many values
	# to pass over at the start: the rest are given as they are read. A
	# `Seq` has a method of its own in front of this one.
	method tail($count?) {
		if $count ~~ Callable {
			my $passed = -($count(0).Int);
			my \iterator = self.iterator;
			return ().Seq if $passed > 0 && !iterator.skip-at-least($passed);
			return Seq.new(iterator);
		}
		my $values = HAS-DIMENSIONS(self) ?? SHAPED-LEAVES(self) !! self.list;
		die X::Cannot::Lazy.new(action => 'tail') if $values.is-lazy;
		my $total = $values.elems;
		if !$count.defined {
			return $total > 0 ?? $values[$total - 1] !! Nil;
		}
		# Compared before it is made an `Int`: the count may be `Inf`.
		my $wanted = $count ~~ Whatever || $count >= $total ?? $total !! ($count < 0 ?? 0 !! $count.Int);
		my $from = $total - $wanted;
		my @last;
		while $from < $total {
			@last.push($values[$from]);
			$from++;
		}
		@last.List.Seq
	}

	# The values after the first one, or after the first `$count` (none
	# for a count of 0 or less); `*` passes over all of them. Code (`*-3`)
	# is given 0 and says how many values to keep at the end, as `tail`
	# does. The values that are left are given as they are read, and a
	# `Seq` is taken when `skip` is called.
	method skip($count = 1) {
		return ().Seq if $count ~~ Whatever;
		if $count ~~ Callable {
			my $kept = -($count(0).Int);
			return $kept > 0 ?? self.tail($kept) !! ().Seq;
		}
		my \iterator = self.iterator;
		iterator.skip-at-least($count.Int) ?? Seq.new(iterator) !! ().Seq
	}

	# The values at the indices, which go up: an index lower than one after
	# an index before it is an error, and the values end at the first index
	# past the last value. The values are read as they are asked for, and a
	# `Seq` is taken when `slice` is called.
	method slice(*@indices) {
		my \iterator = self.iterator;
		SEQUENCE-LAZY-LIKE(SEQUENCE-PASSES-TAKE(gather {
			my $next = 0;
			for @indices -> $index {
				if $index < $next {
					die "Provided index $index, which is lower than $next";
				}
				my \value = iterator.skip-at-least-pull-one($index - $next);
				last if value =:= IterationEnd;
				PRODUCE-RW(value);
				$next = $index + 1;
			}
		}), @indices)
	}

	# One value picked at random, or with a count that many different
	# values (all of them, in random order, for `*`, `Inf` or a count that
	# is too large; code is given the number of values and says the count).
	# `**` goes on without end: when all have been picked, it begins again.
	# A list without a known end cannot be picked from.
	method pick($count?) {
		my \values = values-to-choose-from(self);
		if values.is-lazy {
			fail X::Cannot::Lazy.new(action => '.pick from', what => values.^name);
		}
		my $elems = values.elems;
		unless $count.defined {
			return $elems ?? values[(rand * $elems).Int] !! Nil;
		}
		return () unless $elems;
		if $count ~~ HyperWhatever {
			return SEQUENCE-LAZY(SEQUENCE-PASSES-TAKE(gather {
				loop {
					for picked-values(values, $elems) -> Mu \value {
						PRODUCE(value);
					}
				}
			}));
		}
		picked-values(values, pick-count($count, $elems)).Seq
	}

	# One value picked at random, or with a count that many values, each
	# picked from all of them again; `*` and `Inf` go on without end. An
	# element of an array is given in its container. A list without a known
	# end cannot be rolled from.
	method roll($count?) {
		my \values = values-to-choose-from(self);
		if values.is-lazy {
			fail X::Cannot::Lazy.new(action => '.roll from', what => values.^name);
		}
		my $elems = values.elems;
		unless $count.defined {
			return $elems ?? values[(rand * $elems).Int] !! Nil;
		}
		return ().Seq unless $elems;
		my $wanted = $count ~~ Whatever || $count == Inf ?? Inf !! $count.Int;
		my \rolled = SEQUENCE-PASSES-TAKE(gather {
			loop (my $made = 0; $made < $wanted; $made++) {
				PRODUCE-RW(values[(rand * $elems).Int]);
			}
		});
		$wanted == Inf ?? SEQUENCE-LAZY(rolled) !! rolled
	}

	# The nearest type all the values are of (`Nil` for none), or with a
	# type whether all of them are of it: a failure names the first one that
	# is not. A type object is asked about itself.
	method are(|expected) {
		if expected.elems {
			my \type = expected[0];
			unless self.DEFINITE {
				return True if TYPE-ACCEPTS(type, self);
				fail "Expected '{type.^name}' but got '{self.^name}'";
			}
			my \values = self.list;
			fail X::Cannot::Lazy.new(action => <infer type on>) if values.is-lazy;
			my $index = 0;
			for values -> Mu \value {
				unless TYPE-ACCEPTS(type, value) {
					fail "Expected '{type.^name}' but got '{value.^name}' in element $index";
				}
				$index++;
			}
			return True;
		}
		return self unless self.DEFINITE;
		my \values = self.list;
		die X::Cannot::Lazy.new(action => <infer type on>) if values.is-lazy;
		my @types;
		my $at = 0;
		for values -> Mu \value {
			@types = types-from(value.WHAT) unless @types.elems;
			$at++ until TYPE-ACCEPTS(@types[$at], value);
		}
		@types.elems ?? @types[$at] !! Nil
	}

	# The values as a sequence; a value that is no list is a sequence of
	# itself.
	method Seq() {
		Seq.new(self.iterator)
	}

	# The values of the list (or the single pair) as a map or a hash, by
	# the rule of initialization. A type object gives an empty hash, but as
	# a map it is one value too few, which the constructor refuses.
	method Map() { Map.new(self.list) }
	method Hash() { self.DEFINITE ?? Hash.new(self.list) !! Hash.new }
}

# What a turn of a loop under a label (`from-loop`, `labelled-turn`) gives
# in place of a value when the body ends it with `next` or `last` and that
# label.
my class LoopTurnSkipped {
}

my class LoopTurnEnded {
}

# A `Seq` as one value: what its values are together. The values are
# produced as far as the answer needs them, and kept (`.cache`), so that
# the sequence can still be read afterwards. A sequence over an iterator
# that knows how many values it has left (`PredictiveIterator`) is asked
# for its count instead, and nothing is read.
class RakuKit::Core::Seq {
	method Bool() {
		return False unless self.defined;
		my \predictor = SEQUENCE-PREDICTOR(self);
		return predictor.bool-only if predictor ~~ PredictiveIterator;
		self.cache.Bool
	}

	method Numeric() {
		return 0 unless self.defined;
		my \predictor = SEQUENCE-PREDICTOR(self);
		return predictor.count-only if predictor ~~ PredictiveIterator;
		self.elems
	}

	method Int() {
		return 0 unless self.defined;
		my \predictor = SEQUENCE-PREDICTOR(self);
		return predictor.count-only if predictor ~~ PredictiveIterator;
		self.elems
	}

	# The last value of a sequence over an iterator that knows how many
	# values it has left is the only one asked for. The question is asked
	# here and not in the `tail` of any value, so that a list and an array
	# do not pay for it. Without a count the values are read here as well:
	# a call that names a class costs more than a sequence of a few values.
	method tail($count?) {
		return self.Any::tail($count) if $count.defined;
		if SEQUENCE-PREDICTOR(self) ~~ PredictiveIterator {
			my \iterator = self.iterator;
			die X::Cannot::Lazy.new(action => 'tail') if iterator.is-lazy;
			my $left = iterator.count-only;
			return Nil unless $left > 0;
			my \last-value = iterator.skip-at-least-pull-one($left - 1);
			return last-value =:= IterationEnd ?? Nil !! last-value;
		}
		my $values = self.list;
		die X::Cannot::Lazy.new(action => 'tail') if $values.is-lazy;
		my $total = $values.elems;
		$total > 0 ?? $values[$total - 1] !! Nil
	}

	# A lazy sequence is not produced for its text: it is `...`.
	method Str() {
		return '' unless self.defined;
		return '...' if self.is-lazy;
		self.cache.Str
	}

	method gist() {
		return '(Seq)' unless self.defined;
		self.cache.gist
	}

	# A sequence whose values were taken by another reader is written as
	# one made without them.
	method raku() {
		return 'Seq' unless self.defined;
		my $values;
		try {
			$values = self.cache;
		}
		unless $values.defined {
			my $error = $!;
			return 'Seq.new()' if $error.^name eq 'X::Seq::Consumed';
			$error.throw;
		}
		# The list, not the variable that holds it.
		$values<>.raku ~ '.Seq'
	}

	# Reads the values: the sequence cannot be read again.
	method join($separator = '') {
		return '' unless self.defined;
		return '...' if self.is-lazy;
		self.list.join($separator)
	}

	# The values of a loop, made as they are asked for: what `&body` gives
	# each time it is called. Without a condition the loop has no end but a
	# `last` in the body. With one, the body is called while `&condition`
	# is true; with `:repeat` the condition is asked first after the first
	# call. `&afterwards` is called after each turn, also one the body ends
	# with `next`. With `:label` the loop is the one that label names:
	# `next`, `last` and `redo` with it in the body are meant for it.
	method from-loop(&body, &condition?, &afterwards?, :$repeat, :$label) {
		my &turn = $label.defined ?? -> { labelled-turn(&body, $label) } !! &body;
		unless &condition.defined {
			return SEQUENCE-LAZY(SEQUENCE-PASSES-TAKE(gather {
				loop {
					my \value = turn();
					next if value =:= LoopTurnSkipped;
					last if value =:= LoopTurnEnded;
					PRODUCE(value);
				}
			}));
		}
		if &afterwards.defined {
			return SEQUENCE-PASSES-TAKE(gather {
				loop (; condition(); afterwards()) {
					my \value = turn();
					next if value =:= LoopTurnSkipped;
					last if value =:= LoopTurnEnded;
					PRODUCE(value);
				}
			});
		}
		if $repeat {
			return SEQUENCE-PASSES-TAKE(gather {
				repeat {
					my \value = turn();
					next if value =:= LoopTurnSkipped;
					last if value =:= LoopTurnEnded;
					PRODUCE(value);
				} while condition();
			});
		}
		SEQUENCE-PASSES-TAKE(gather {
			while condition() {
				my \value = turn();
				next if value =:= LoopTurnSkipped;
				last if value =:= LoopTurnEnded;
				PRODUCE(value);
			}
		})
	}
}

# One turn of a loop whose label is given as a value (`Seq.from-loop`): the
# value the body gives. The loops here name no label, so a `next`, `last`
# or `redo` with this one is caught on its way out of the body and turned
# into `LoopTurnSkipped`, `LoopTurnEnded`, or another call of the body. Any
# other passes on: a handler block that takes none of its `when` lets what
# it caught go. No loop stands here, so that one without a label reaches
# the loop of the caller.
my sub labelled-turn(&body, Mu $label) {
	my $ending = '';
	my \value = do {
		CONTROL {
			$ending = loop-ending($_, $label);
			when so $ending {
				Nil
			}
		}
		body()
	};
	return LoopTurnSkipped if $ending eq 'next';
	return LoopTurnEnded if $ending eq 'last';
	return labelled-turn(&body, $label) if $ending eq 'redo';
	value
}

# 'next', 'last' or 'redo' for such an exception thrown with the label,
# and an empty string for anything else.
my sub loop-ending(Mu \exception, Mu $label) {
	return '' unless CONTROL-LABEL(exception) =:= $label;
	return 'next' if exception ~~ CX::Next;
	return 'last' if exception ~~ CX::Last;
	return 'redo' if exception ~~ CX::Redo;
	''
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
# `PRODUCE-RW` keeps such a container in the result.
sub FLAT-LAZY(\source) {
	SEQUENCE-LAZY-LIKE(SEQUENCE-PASSES-TAKE(gather {
		for source -> Mu \value {
			for FLAT-PIECE(value) -> Mu \piece {
				PRODUCE-RW(piece);
			}
		}
	}), source)
}

# What a value is taken apart as in a signature written behind a parameter
# or on the right of a smartmatch. An object stands for its public
# attributes, by name; what has no attributes of its own (numbers, text,
# code, `*`) cannot be taken apart.
# What `WALK` gives: the methods of one name the types of an object declare,
# to be called one after another on that object.
class WalkList is List {
	has Mu $.invocant;
	has Bool $.is-quiet = False;

	# Fills in a new list and gives it back; no part of the language.
	method BIND-WALK(Mu \object, Bool $quiet) {
		$!invocant := object;
		$!is-quiet = $quiet;
		self
	}

	# A capture given alone is taken apart here, and passed on as it is
	# when the list itself is called.
	method invoke(|args) {
		args.elems == 1 && !args.hash && args[0] ~~ Capture
			?? self!call-each(args[0])
			!! self!call-each(args)
	}
	method CALL-ME(|args) { self!call-each(args) }

	method quiet($on = True) {
		$!is-quiet = ?$on;
		self
	}

	method reverse() {
		my @methods = (^self.elems).map({ self.AT-POS($_) });
		WalkList.new(|@methods.reverse).BIND-WALK($!invocant, $!is-quiet)
	}

	# One method is called for every value taken. Each sequence has the
	# arguments it was made with, and each result is one value of it, a
	# `Slip` included.
	method !call-each(\arguments) {
		my @methods = (^self.elems).map({ self.AT-POS($_) });
		my Mu \object = $!invocant;
		my $quiet = $!is-quiet;
		SEQUENCE-PASSES-TAKE(gather {
			for @methods -> &code {
				my $failed = False;
				my $error;
				my \result = do {
					CATCH {
						default {
							$quiet or .rethrow;
							$failed = True;
							$error = $_;
						}
					}
					code(object, |arguments)
				};
				if $failed {
					PRODUCE(Failure.new($error));
				}
				elsif result.VAR ~~ List && result !~~ Slip {
					# A list is one value as it is; kept in a scalar it
					# would be handed out as an item.
					PRODUCE(result);
				}
				else {
					my $kept = result;
					PRODUCE-RW($kept);
				}
			}
		})
	}
}

# The classes of an object level by level, each once within its level.
my sub walk-breadth(Mu \first) {
	my @order;
	my @level;
	@level.push(first);
	while @level {
		my @next;
		for @level -> Mu \type {
			@order.push(type);
			for type.^parents(:local) -> Mu \parent {
				@next.push(parent) unless @next.grep(-> Mu \held { held === parent });
			}
		}
		@level = @next;
	}
	@order
}

# The classes of an object in depth, each once: a class in front of its
# parents, or behind them.
my sub walk-depth(Mu \type, Bool $before, @order, @seen) {
	return if @seen.grep(-> Mu \held { held === type });
	@seen.push(type);
	@order.push(type) if $before;
	for type.^parents(:local) -> Mu \parent {
		walk-depth(parent, $before, @order, @seen);
	}
	@order.push(type) unless $before;
}

class RakuKit::Core::Mu {
	method WALK($word?, :$name, :$ascendant, :$descendant, :$preorder, :$breadth, :$super,
			:$omit, :$include, :$roles, :$methods = True, :$submethods = True) {
		my $wanted = $name // $word;
		die X::Multi::NoMatch.new unless $wanted.defined;
		my @classes;
		if $super {
			@classes = self.^parents(:local);
		}
		elsif $breadth {
			@classes = walk-breadth(self.WHAT);
		}
		elsif $ascendant || $preorder || $descendant {
			my @seen;
			walk-depth(self.WHAT, so($ascendant || $preorder), @classes, @seen);
		}
		else {
			# A role has no order of classes, so there is nothing to walk.
			@classes = (try self.^mro) // ();
		}
		if $include.defined {
			@classes = @classes.grep(-> Mu \type { ?$include.ACCEPTS(type) });
		}
		if $omit.defined {
			@classes = @classes.grep(-> Mu \type { !$omit.ACCEPTS(type) });
		}
		my @found;
		for @classes -> Mu \type {
			for RAKUKIT-OWN-METHODS(type, $wanted, ?$submethods, ?$methods) -> \found {
				@found.push(found);
			}
			# The methods of a role are in the class already; its submethods
			# are asked of the class that stands in for the role.
			next unless $roles && $submethods;
			for type.^roles(:local, :mro) -> Mu \composed {
				for RAKUKIT-OWN-METHODS(composed.^pun, $wanted, True, False) -> \found {
					@found.push(found);
				}
			}
		}
		WalkList.new(|@found).BIND-WALK(self, False)
	}

	# Each attribute is asked of its accessor once, and what the accessor
	# hands out is kept as it is: an attribute that can be assigned to from
	# outside stays that variable. A type object is asked the same way: an
	# accessor written in the class answers, one that reads the attribute
	# fails as it does anywhere. `Nil` has no attributes.
	method Capture() {
		my %hash;
		unless !self.defined && self.^name eq 'Nil' {
			for self.^attributes -> $attr {
				if $attr.has_accessor {
					my $name = $attr.name.substr(2);
					unless %hash{$name}:exists {
						%hash{$name} := self."$name"();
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

# Of a text that is also a number, the number decides: a fraction and a
# complex number have parts, which the methods of `Str` would hide.
class RakuKit::Core::RatStr {
	method Capture() {
		Capture.new(hash => { numerator => self.numerator, denominator => self.denominator })
	}
}

class RakuKit::Core::ComplexStr {
	method Capture() { Capture.new(hash => { re => self.re, im => self.im }) }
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
	my \made = SEQUENCE-PASSES-TAKE(gather {
		sequence-piece(left, $endpoint, $exclude, &give);
		unless $endless {
			my $index = 1;
			while $index < @ends.elems {
				give(@ends[$index]);
				$index++;
			}
		}
	});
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
	SEQUENCE-PASSES-TAKE(gather {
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
	})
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
		return SEQUENCE-LAZY(SEQUENCE-PASSES-TAKE(gather {
			my $index = 1;
			loop {
				my \value = items[$index];
				last if sequence-ended(items, $index, value);
				PRODUCE(value);
				$index++;
			}
		}));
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

# The routine that hands the values of a sequence to its `gather`
# (`PRODUCE`, which is meant for the producer that calls it): every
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
						PRODUCE(@values[$index]<>);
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
		PRODUCE(value<>);
		# Not the value: the call is a statement, and a `Seq` given back
		# would be sunk, which reads it.
		Nil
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
