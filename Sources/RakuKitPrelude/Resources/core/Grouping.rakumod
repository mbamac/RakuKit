# Grouping, windows and uniqueness: `classify`, `categorize`, `rotor`,
# `unique`, `repeated`, `squish`, `toggle`, `pairup` and `roundrobin`,
# loaded when the interpreter starts.
#
# The methods take `self.list` when they are called, so that a `Seq` is
# taken then and not when the result is read. A sequence they give is made
# as the ones of `map` are: by a `gather` that hands its values over with
# `PRODUCE`, so that a `take` in code of the program passes it by.
#
# A parameter that may be left out and is passed on is a scalar (`:$as`):
# a `&` parameter does not accept the type object that a missing one holds.
#
# A list the program gets is built by binding (`$list[$list.elems] := value`)
# and given as `$list.Seq.List`: `push` and `.List` of an array would put
# copies in the place of the containers of the source, or make one value of
# a list that is none.

# The mapper of `classify` and `categorize` as code of one item. What `:as`
# gives is checked here too, before anything is grouped.
my sub grouping-mapper(Mu $mapper, $as?) {
	die X::Multi::NoMatch.new if $as.defined && !($as ~~ Callable);
	return $mapper if $mapper ~~ Callable;
	return -> Mu \item { item } if $mapper ~~ Whatever;
	return -> Mu \item { $mapper{item} } if $mapper ~~ Associative;
	return -> Mu \item { $mapper[item] } if $mapper ~~ Positional;
	die X::Multi::NoMatch.new;
}

# What the methods of `Any` group into: the hash given with `:into` (a new
# one of its type for a type object), else a hash whose keys stay what the
# mapper gave.
my sub grouping-target(Mu $into) {
	return $into if $into.defined;
	return $into.new unless $into.WHAT === Any;
	my %made := :{};
	%made
}

# Pushes the value to the array at the end of the path of keys, making the
# hashes on the way, each of the type of the one it is in.
my sub grouping-add(\target, \path, Mu \value) {
	my $level = target;
	my $last = path.elems - 1;
	my $at = 0;
	while $at < $last {
		my \key = path[$at];
		$level{key} = $level.new unless $level{key}:exists;
		$level = $level{key};
		$at++;
	}
	my \leaf = path[$last];
	$level{leaf} = [] unless $level{leaf}:exists;
	$level{leaf}.push(value);
}

# The items given to `classify-list` and `categorize-list`: a single
# argument is the list of them, in a container or not; more are the items.
# A lazy one will be refused, and stays as it is: `.list` would use up a
# sequence the program may still read.
my sub grouping-items(\arguments) is raw {
	return arguments unless arguments.elems == 1;
	my \single = arguments[0];
	single ~~ Iterable && single.is-lazy ?? single !! single.list
}

my sub grouping-mixed($method) {
	die X::Invalid::ComputedValue.new(
		name => 'mapper', method => $method,
		value => 'an item with different number of elements in it than previous items',
		reason => 'all values need to have the same number of elements. Mixed-level classification is not supported.');
}

my sub grouping-nested($method, $value, $kind, $what) {
	die X::Invalid::ComputedValue.new(
		name => 'mapper', method => $method, value => $value,
		reason => "$kind cannot be nested and so does not support multi-level $what");
}

class RakuKit::Core::Hash {
	# A key that is a list is a path through nested hashes. All items must
	# give paths of one length; an empty one puts the item nowhere.
	method classify-list(Mu $mapper, **@items, :$as) {
		my \items = grouping-items(@items);
		if items.is-lazy {
			fail X::Cannot::Lazy.new(action => 'classify', what => self.^name);
		}
		my $key-of = grouping-mapper($mapper, $as);
		my $depth;
		for items -> Mu \item {
			my \key = $key-of(item);
			my $path;
			if key ~~ Iterable && key.defined {
				$path = key.list;
			}
			else {
				$path = (key,);
			}
			next unless $path.elems;
			$depth //= $path.elems;
			grouping-mixed('classify-list') unless $path.elems == $depth;
			grouping-add(self, $path, $as.defined ?? $as(item) !! item);
		}
		self
	}

	# The mapper gives the categories of an item. The first one of an item
	# says whether it is a path: as the first one of all items did.
	method categorize-list(Mu $mapper, **@items, :$as) {
		my \items = grouping-items(@items);
		if items.is-lazy {
			fail X::Cannot::Lazy.new(action => '.categorize', what => self.^name);
		}
		my $key-of = grouping-mapper($mapper, $as);
		my $depth;
		for items -> Mu \item {
			my \key = $key-of(item);
			my $categories;
			if key ~~ Iterable && key.defined {
				$categories = key.list;
			}
			else {
				$categories = (key,);
			}
			next unless $categories.elems;
			my \head = $categories[0];
			# 0 stands for a category that is not a path, which a path of
			# one key is not the same as.
			my $level = head ~~ Iterable && head.defined ?? head.elems !! 0;
			$depth //= $level;
			grouping-mixed('categorize-list') unless $level == $depth;
			my \value = $as.defined ?? $as(item) !! item;
			for $categories.list -> Mu \category {
				my $path;
				if category ~~ Iterable && category.defined {
					$path = category.list;
				}
				else {
					$path = (category,);
				}
				grouping-add(self, $path, value) if $path.elems;
			}
		}
		self
	}
}

# A bag or a mix counts the items of a category. It cannot be nested, and
# `:as` has nothing to change in a count.
my sub count-classified(\counts, Mu $mapper, \items, $kind) {
	if items.is-lazy {
		fail X::Cannot::Lazy.new(action => 'classify', what => counts.^name);
	}
	my $key-of = grouping-mapper($mapper);
	for items -> Mu \item {
		my \key = $key-of(item);
		if key ~~ Iterable && key.defined {
			grouping-nested('classify-list', '<an Iterable item>', $kind, 'classification');
		}
		counts.qh-add(key, 1);
	}
	counts
}

my sub count-categorized(\counts, Mu $mapper, \items, $kind) {
	if items.is-lazy {
		fail X::Cannot::Lazy.new(action => 'categorize', what => counts.^name);
	}
	my $key-of = grouping-mapper($mapper);
	for items -> Mu \item {
		my \key = $key-of(item);
		my $categories;
		if key ~~ Iterable && key.defined {
			$categories = key.list;
		}
		else {
			$categories = (key,);
		}
		for $categories.list -> Mu \category {
			if category ~~ Iterable && category.defined {
				grouping-nested('categorize-list', '<a nested Iterable item>', $kind, 'categorization');
			}
			counts.qh-add(category, 1);
		}
	}
	counts
}

class RakuKit::Core::BagHash {
	method classify-list(Mu $mapper, **@items, :$as) {
		count-classified(self, $mapper, grouping-items(@items), 'BagHash')
	}
	method categorize-list(Mu $mapper, **@items, :$as) {
		count-categorized(self, $mapper, grouping-items(@items), 'BagHash')
	}
}

class RakuKit::Core::MixHash {
	method classify-list(Mu $mapper, **@items, :$as) {
		count-classified(self, $mapper, grouping-items(@items), 'MixHash')
	}
	method categorize-list(Mu $mapper, **@items, :$as) {
		count-categorized(self, $mapper, grouping-items(@items), 'MixHash')
	}
}

my sub refuse-grouping($container, $method) {
	die X::Immutable.new(method => $method, typename => $container.^name);
}

class RakuKit::Core::Bag {
	method classify-list(|) { refuse-grouping(self, 'classify-list') }
	method categorize-list(|) { refuse-grouping(self, 'categorize-list') }
}

class RakuKit::Core::Mix {
	method classify-list(|) { refuse-grouping(self, 'classify-list') }
	method categorize-list(|) { refuse-grouping(self, 'categorize-list') }
}

sub classify(Mu $mapper, +@items, *%named) {
	@items.classify($mapper, |%named)
}

sub categorize(Mu $mapper, +@items, *%named) {
	@items.categorize($mapper, |%named)
}

# The size of one step of `rotor`; `*` and `Inf` take all that is left.
my sub rotor-size(Mu $size) {
	return Inf if $size ~~ Whatever;
	return Inf if $size ~~ Numeric && $size == Inf;
	$size.Int
}

# The groups of `rotor`: the steps of the cycle, each a size or
# `size => gap`, taken in turn. A negative gap starts the next group with
# the last values of this one.
my sub rotor-groups(\source, @cycle, $partial) {
	SEQUENCE-LAZY-LIKE(SEQUENCE-PASSES-TAKE(gather {
		my \iterator = source.iterator;
		my $buffer = [];
		my $at = 0;
		loop {
			# Asked element by element: the cycle may have no end.
			$at = 0 unless @cycle[$at]:exists;
			my $step = @cycle[$at];
			$at++;
			my $gap = 0;
			my $size;
			if $step ~~ Pair {
				$size = rotor-size($step.key);
				$gap = $step.value.Int;
			}
			else {
				$size = rotor-size($step);
			}
			if $size < 0 {
				die X::OutOfRange.new(
					what => 'Rotorizing sublist length is', got => $size, range => '0..^Inf',
					comment => $step ~~ Pair ?? Any !! "\nDid you mean to specify a Pair with => $size?");
			}
			if -$gap > $size {
				die X::OutOfRange.new(
					what => 'Rotorizing gap is', got => $gap, range => "-$size..^Inf",
					comment => "\nEnsure a negative gap is not larger than the length of the sublist");
			}
			while $buffer.elems < $size {
				my \value = iterator.pull-one;
				last if value =:= IterationEnd;
				$buffer[$buffer.elems] := value;
			}
			# `*` takes everything, so no further step has anything to do.
			if $buffer.elems < $size {
				PRODUCE($buffer.Seq.List) if $buffer.elems && ($partial || $size == Inf);
				last;
			}
			# A negative gap before may have left more than this step takes.
			my $group = [];
			my $index = 0;
			while $index < $size {
				$group[$index] := $buffer[$index];
				$index++;
			}
			PRODUCE($group.Seq.List);
			# The next group starts this many values further on.
			my $passed = $size + $gap;
			if $passed > $buffer.elems {
				last unless iterator.skip-at-least($passed - $buffer.elems);
				$buffer = [];
			}
			else {
				my $kept = [];
				$index = $passed;
				while $index < $buffer.elems {
					$kept[$kept.elems] := $buffer[$index];
					$index++;
				}
				$buffer = $kept;
			}
		}
	}), source)
}

# Without `:as` the value is its own key. A `Seq` as a key is kept, as it
# is compared more than once.
my sub grouping-key(Mu \value, $as) is raw {
	return value unless $as.defined;
	my \key = $as(value);
	key ~~ Seq && key.defined ?? key.cache !! key
}

# The values seen for the first time, or with `$repeats` all the others.
# Without `:with` they are told apart as `===` does, by `.WHICH`; `:with`
# is asked about the new key and each one seen, the oldest first.
my sub distinct-values(\source, $as, $with, $repeats) {
	SEQUENCE-LAZY-LIKE(SEQUENCE-PASSES-TAKE(gather {
		my %seen;
		my @kept;
		for source -> Mu \value {
			my \key = grouping-key(value, $as);
			my $found = False;
			if $with.defined {
				for @kept -> Mu \old {
					if $with(key, old) {
						$found = True;
						last;
					}
				}
				@kept.push(key) unless $found;
			}
			else {
				my $which = key.WHICH;
				$found = %seen{$which}:exists;
				%seen{$which} = True unless $found;
			}
			PRODUCE-RW(value) if $found == $repeats;
		}
	}), source, $as.defined || $with.defined)
}

# The first value of every run. A value belongs to the run when it is the
# same as the one before it in the source.
my sub squished-values(\source, $as, $with) {
	SEQUENCE-LAZY-LIKE(SEQUENCE-PASSES-TAKE(gather {
		my $first = True;
		my $previous;
		for source -> Mu \value {
			my \key = grouping-key(value, $as);
			my $same = False;
			unless $first {
				$same = $with.defined ?? ?$with($previous, key) !! $previous === key;
			}
			$first = False;
			# Bound, so that a `Nil` stays one, and out of its container,
			# which the reader of the sequence may assign to.
			$previous := key<>;
			PRODUCE-RW(value) unless $same;
		}
	}), source, $as.defined || $with.defined)
}

# A mapper that was left out (`Mu`) is asked for; no other type object is one.
my sub refuse-mapper(Mu $mapper, $verb) {
	die X::Multi::NoMatch.new unless $mapper.WHAT === Mu;
	die "Must specify something to $verb with, a Callable, Hash or List";
}

class RakuKit::Core::Any {
	method classify(Mu $mapper?, :$into, :$as) {
		refuse-mapper($mapper, 'classify') unless $mapper.defined;
		grouping-target($into).classify-list($mapper, self.list, :$as)
	}

	method categorize(Mu $mapper?, :$into, :$as) {
		refuse-mapper($mapper, 'categorize') unless $mapper.defined;
		grouping-target($into).categorize-list($mapper, self.list, :$as)
	}

	# A single size that cannot make a group is refused at once; in a
	# longer cycle a step is checked when it is reached. A single list is the
	# cycle; one among other sizes counts as a number, its length.
	method rotor(+@cycle, :$partial) {
		die X::Multi::NoMatch.new unless self.DEFINITE;
		unless @cycle.is-lazy {
			die 'rotor needs a size of at least one group' unless @cycle.elems;
			if @cycle.elems == 1 && !(@cycle[0] ~~ Pair) {
				my $size = rotor-size(@cycle[0]);
				if $size < 1 {
					die X::OutOfRange.new(
						what => 'Batching sublist length is', got => $size, range => '1..^Inf');
				}
			}
		}
		rotor-groups(self.list, @cycle, $partial)
	}

	method unique(:$as, :$with) { distinct-values(self.list, $as, $with, False) }
	method repeated(:$as, :$with) { distinct-values(self.list, $as, $with, True) }
	method squish(:$as, :$with) { squished-values(self.list, $as, $with) }

	# The values while switched on. Each value is shown to the current
	# condition; an answer against the state switches it and goes on to the
	# next condition, and the value is already in the new state.
	method toggle(*@conditions, :$off) {
		my \source = self.list;
		SEQUENCE-PASSES-TAKE(gather {
			my $on = !$off;
			my $at = 0;
			for source -> Mu \value {
				if $at < @conditions.elems {
					my $answer = ?@conditions[$at](value);
					if $answer != $on {
						$on = $answer;
						$at++;
					}
				}
				if $on {
					PRODUCE-RW(value);
				}
				elsif $at >= @conditions.elems {
					# Nothing can switch it on again.
					last;
				}
			}
		})
	}

	# A pair stands as it is and a hash out of a container gives its pairs;
	# of the other values two make a pair. That pair holds the container of
	# its value, while a pair that was there is copied out of its own.
	method pairup() {
		return ().Seq unless self.defined;
		my \source = self.list;
		SEQUENCE-PASSES-TAKE(gather {
			my $pending = False;
			my $key;
			for source -> Mu \value {
				if $pending {
					$pending = False;
					PRODUCE(Pair.new($key, value));
				}
				elsif value ~~ Pair {
					PRODUCE(Pair.new(value.key, value.value<>));
				}
				elsif value.VAR.^name ne 'Scalar' && value ~~ Map {
					for value.list -> \pair {
						PRODUCE(pair);
					}
				}
				else {
					$key := value<>;
					$pending = True;
				}
			}
			die X::Pairup::OddNumber.new if $pending;
		})
	}
}

# A list that is not held in a container as one value.
my sub taken-apart(Mu \value) {
	value.VAR.^name ne 'Scalar' && value ~~ Iterable && value.defined
}

# The values of a call that follows the single-argument rule, taken as a
# capture: a `+@` parameter would put each of them in a container.
my sub values-given(\arguments) is raw {
	my \passed = arguments.list;
	passed.elems == 1 && taken-apart(passed[0]) ?? passed[0].list !! passed
}

sub unique(|arguments) { values-given(arguments).unique(|arguments.hash) }
sub repeated(|arguments) { values-given(arguments).repeated(|arguments.hash) }
sub squish(|arguments) { values-given(arguments).squish(|arguments.hash) }

# One value from each list in turn, as long as any has one.
sub roundrobin(|arguments) {
	my $iterators = [];
	my $lazy = False;
	for values-given(arguments) -> Mu \list {
		if taken-apart(list) {
			$lazy = True if list.is-lazy;
			$iterators.push(list.iterator);
		}
		else {
			$iterators.push((list,).iterator);
		}
	}
	my $slip = ?arguments.hash<slip>;
	my \made = SEQUENCE-PASSES-TAKE(gather {
		my $live = $iterators;
		loop {
			my $round = [];
			my $next = [];
			for $live.list -> \iterator {
				my \value = iterator.pull-one;
				unless value =:= IterationEnd {
					$round[$round.elems] := value;
					$next.push(iterator);
				}
			}
			last unless $round.elems;
			$live = $next;
			if $slip {
				for $round.list -> Mu \value {
					PRODUCE-RW(value);
				}
			}
			else {
				PRODUCE($round.Seq.List);
			}
		}
	});
	$lazy ?? SEQUENCE-LAZY(made) !! made
}
