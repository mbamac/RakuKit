# Quantity hashes (`Set`, `Bag`, `Mix` and their mutable forms) and the set
# operators, loaded when the interpreter starts.
#
# Every container keeps one entry per distinct element: the key is the
# identity text of the element (`qh-key`), the value is a `Pair` of the
# element and its weight. A weight of zero is never stored; a set keeps
# only the weight 1, a bag only whole positive weights, a mix any non-zero
# real weight. Two containers are `eqv` when their `.raku` texts are the
# same, so `.raku` lists the entries sorted by key.
#
# Only the ASCII spelling of an operator is declared: the Unicode spelling
# names the same routine. The negations `∉ ∌ ⊄ ⊅ ⊈ ⊉ ≢` are operators of
# their own and are declared below.

# The text that stands for an element as a key. Pairs and lists are value
# types: their keys are made of the keys of their parts.
my sub qh-key($value) {
	if $value ~~ Pair {
		return 'Pair|' ~ qh-key($value.key) ~ '=>' ~ qh-key($value.value);
	}
	if $value ~~ List {
		return 'List|' ~ $value.list.map({ qh-key($_) }).join(',');
	}
	$value.WHICH
}

# Throws what a `Failure` carries, so that an operand that is one is not
# silently treated as a value.
my sub qh-check($operand) {
	if $operand ~~ Failure {
		$operand.exception.throw;
	}
	$operand
}

# Throws `X::Cannot::Lazy` for an operand that cannot be walked to its end.
my sub qh-finite($operand, $action) {
	if $operand ~~ Range || $operand ~~ Seq || $operand ~~ List {
		if $operand.is-lazy {
			die X::Cannot::Lazy.new(action => $action);
		}
	}
	$operand
}

# Throws `X::Cannot::Lazy` for the values of a constructor that have no end.
my sub qh-endless(@items, $kind) {
	if @items.is-lazy {
		die X::Cannot::Lazy.new(action => 'coerce', what => $kind);
	}
}

# The roles that tell the kinds of container apart: sets, bags, mixes
# (a mix is a kind of bag).
role Setty {
}

role Baggy {
}

role Mixy does Baggy {
}

role QuantHash {
	has %!entries;

	# An empty container of the given rank (0 set, 1 bag, 2 mix) and kind
	# of mutability. The classes are declared after the role, so a routine
	# makes them.
	method qh-new($rank, $mutable) { qh-make($rank, $mutable) }

	# Gives the element the weight, in the way the rank of the container
	# allows: a weight that does not qualify removes the element.
	method qh-store($element, $weight) {
		my $key = qh-key($element);
		my $kept = $weight;
		if self.rank == 0 {
			$kept = $weight ?? 1 !! 0;
		}
		elsif self.rank == 1 {
			$kept = $weight.Int;
		}
		if $kept > 0 || (self.rank == 2 && $kept != 0) {
			%!entries{$key} = $element => $kept;
		}
		elsif %!entries{$key}:exists {
			%!entries{$key}:delete;
		}
		self
	}

	method qh-add($element, $weight) {
		my $key = qh-key($element);
		my $held = %!entries{$key}:exists ?? %!entries{$key}.value !! 0;
		self.qh-store($element, $held + $weight)
	}

	# What an assignment to a mutable container stores in place of what it
	# held: the value taken as a set operator takes an operand, so a pair
	# gives its key with its value as the weight; an inner list is one
	# element. The value is read in full before anything is removed, as it
	# may be made of this container.
	method qh-assign(Mu \values) {
		my $coerced = qh-coerce(values, self.rank, False, False);
		%!entries = ();
		for $coerced.qh-entries -> $entry {
			self.qh-store($entry.key, $entry.value);
		}
		self
	}

	method qh-weight($element) {
		my $key = qh-key($element);
		%!entries{$key}:exists ?? %!entries{$key}.value !! 0
	}

	# The entries, as `Pair`s of element and weight, in the order of their keys.
	method qh-entries() {
		%!entries.keys.sort.map({ %!entries{$_} }).list
	}

	# Taken apart in a signature, a container gives its elements as named
	# arguments, each with its weight (`True` for a set).
	method Capture() {
		my %hash;
		for self.pairs -> $pair {
			%hash{$pair.key} = $pair.value;
		}
		Capture.new(hash => %hash)
	}

	method elems() { %!entries.elems }
	method Bool() { self.defined && %!entries.elems > 0 }

	# The type with the same mutability that keeps weights as a bag (or a
	# mix) does. They are asked of a type object as often as of a container.
	method Baggy() { qh-make(1, self.mutable).WHAT }
	method Mixy() { qh-make(2, self.mutable).WHAT }
	method keys() { self.qh-entries.map({ .key }).list }
	method values() {
		self.qh-entries.map({ self.rank == 0 ?? True !! .value }).list
	}
	method pairs() {
		self.qh-entries.map({ .key => (self.rank == 0 ?? True !! .value) }).list
	}
	method kv() {
		self.qh-entries.map({ |(.key, (self.rank == 0 ?? True !! .value)) }).list
	}
	# What a container gives to the methods of lists is its pairs, element
	# to weight (`True` for a set), as for `for`-less iteration.
	method list() { self.pairs }
	method iterator() { self.pairs }
	method map($code) { self.pairs.map($code) }
	method grep(Mu $matcher, :$k, :$v, :$kv, :$p) {
		self.pairs.grep($matcher, k => $k, v => $v, kv => $kv, p => $p)
	}
	method first(Mu $matcher = Mu, :$end, :$k, :$v, :$kv, :$p) {
		self.pairs.first($matcher, end => $end, k => $k, v => $v, kv => $kv, p => $p)
	}
	method sort($code?) {
		$code.defined ?? self.pairs.sort($code) !! self.pairs.sort
	}

	# Each element as many times as its weight (a mix: as many times as
	# the whole part of the weight, which is all `pick` and `roll` use).
	method qh-expanded() {
		my @all;
		for self.qh-entries -> $entry {
			my $copies = self.rank == 0 ?? 1 !! $entry.value.Int;
			my $made = 0;
			while $made < $copies {
				@all.push($entry.key);
				$made++;
			}
		}
		@all
	}
	method pick($count?) { self.qh-expanded.pick($count) }
	method roll($count?) { self.qh-expanded.roll($count) }

	# A container as a number is what it holds: the sum of the weights.
	method Numeric() { self.total }
	method Int() { self.total.Int }

	method total() {
		my $sum = 0;
		for self.qh-entries -> $entry {
			$sum += self.rank == 0 ?? 1 !! $entry.value;
		}
		$sum
	}

	# The subscript forms: `$set<a>`, `$set<a>:exists`.
	method AT-KEY($element) {
		my $weight = self.qh-weight($element);
		self.rank == 0 ?? $weight != 0 !! $weight
	}
	method EXISTS-KEY($element) { self.qh-weight($element) != 0 }

	# A copy of the container with the rank and mutability asked for;
	# weights are carried over as far as the new rank can hold them.
	method qh-convert($rank, $mutable) {
		my $copy = self.qh-new($rank, $mutable);
		for self.qh-entries -> $entry {
			$copy.qh-store($entry.key, $entry.value);
		}
		$copy
	}

	method Set() { self.qh-convert(0, False) }
	method SetHash() { self.qh-convert(0, True) }
	method Bag() { self.qh-convert(1, False) }
	method BagHash() { self.qh-convert(1, True) }
	method Mix() { self.qh-convert(2, False) }
	method MixHash() { self.qh-convert(2, True) }

	method gist() {
		if !self.defined {
			return '(' ~ self.qh-kind ~ ')';
		}
		my $body = self.qh-entries.map({
			self.rank == 0 || .value == 1 ?? .key.gist !! .key.gist ~ '(' ~ .value ~ ')'
		}).join(' ');
		self.qh-kind ~ '(' ~ $body ~ ')'
	}
	method Str() {
		self.qh-entries.map({
			self.rank == 0 || .value == 1 ?? .key.Str !! .key.Str ~ '(' ~ .value ~ ')'
		}).join(' ')
	}
	method raku() {
		if !self.defined {
			return self.qh-kind;
		}
		my @entries = self.qh-entries;
		if self.rank == 0 {
			if @entries.elems == 0 {
				return self.mutable ?? 'SetHash.new' !! 'set()';
			}
			return self.qh-kind ~ '.new(' ~ @entries.map({ .key.raku }).join(',') ~ ')';
		}
		if @entries.elems == 0 {
			return self.mutable ?? self.qh-kind ~ '.new' !! (self.rank == 1 ?? 'bag()' !! 'mix()');
		}
		'(' ~ @entries.map({ .key.raku ~ '=>' ~ .value.raku }).join(',') ~ ').' ~ self.qh-kind
	}
	# What a container accepts as the right side of a smartmatch: whatever
	# has the same elements with the same weights once made a container of
	# its kind — a set for a set, a bag for a bag or a mix; a container of
	# that kind is taken as it is. A type object accepts as any type object
	# does, by its type.
	method ACCEPTS(Mu $topic) {
		return TYPE-ACCEPTS(self, $topic) unless self.defined;
		if self.rank == 0 {
			return qh-equal(self, $topic.defined && $topic ~~ Setty ?? $topic !! $topic.Set);
		}
		qh-equal(self, $topic.defined && $topic ~~ Baggy ?? $topic !! $topic.Bag)
	}
	# The identity of an immutable container: its kind and its entries,
	# whatever order they were given in (`qh-entries` sorts them), so that
	# equal containers are `===`. The mutable kinds keep the identity of an
	# object, by where it lives.
	method qh-which() {
		if !self.defined {
			# A type object is told by its name and its place, as by
			# `Mu.WHICH`, which a method here cannot call.
			return ValueObjAt.new(self.^name ~ '|U' ~ self.WHERE);
		}
		ValueObjAt.new(self.qh-kind ~ '|' ~ self.qh-entries.map({ qh-key(.key) ~ '=>' ~ .value }).join(','))
	}
}

# Sets, bags and mixes are hashes as far as types tell: they bind to a `%`
# parameter and smartmatch `Associative`. A class of the prelude cannot
# compose that role, so the runtime is told.
DECLARE-BUILTIN-ROLE(QuantHash, Associative);

# The constructors take their arguments as elements, as they are: a list
# among them is one element. A single list argument gives its elements.

class Set does QuantHash does Setty {
	method rank() { 0 }
	method mutable() { False }
	method qh-kind() { 'Set' }
	method WHICH() { self.qh-which }
	method new(+@items) {
		qh-endless(@items, self.qh-kind);
		my $set = self.bless;
		for @items -> $item { $set.qh-store($item, 1) }
		$set
	}
}

class SetHash does QuantHash does Setty {
	method rank() { 0 }
	method mutable() { True }
	method qh-kind() { 'SetHash' }
	method new(+@items) {
		qh-endless(@items, self.qh-kind);
		my $set = self.bless;
		for @items -> $item { $set.qh-store($item, 1) }
		$set
	}
	method STORE(Mu \values) { self.qh-assign(values) }
	method ASSIGN-KEY($element, $value) { self.qh-store($element, $value) }
	method DELETE-KEY($element) {
		my $held = self.qh-weight($element) != 0;
		self.qh-store($element, 0);
		$held
	}
}

class Bag does QuantHash does Baggy {
	method rank() { 1 }
	method mutable() { False }
	method qh-kind() { 'Bag' }
	method WHICH() { self.qh-which }
	method new(+@items) {
		qh-endless(@items, self.qh-kind);
		my $bag = self.bless;
		for @items -> $item { $bag.qh-add($item, 1) }
		$bag
	}
}

class BagHash does QuantHash does Baggy {
	method rank() { 1 }
	method mutable() { True }
	method qh-kind() { 'BagHash' }
	method new(+@items) {
		qh-endless(@items, self.qh-kind);
		my $bag = self.bless;
		for @items -> $item { $bag.qh-add($item, 1) }
		$bag
	}
	method STORE(Mu \values) { self.qh-assign(values) }
	method ASSIGN-KEY($element, $value) { self.qh-store($element, $value) }
	method DELETE-KEY($element) {
		my $held = self.qh-weight($element);
		self.qh-store($element, 0);
		$held
	}
}

class Mix does QuantHash does Mixy {
	method rank() { 2 }
	method mutable() { False }
	method qh-kind() { 'Mix' }
	method WHICH() { self.qh-which }
	method new(+@items) {
		qh-endless(@items, self.qh-kind);
		my $mix = self.bless;
		for @items -> $item { $mix.qh-add($item, 1) }
		$mix
	}
}

class MixHash does QuantHash does Mixy {
	method rank() { 2 }
	method mutable() { True }
	method qh-kind() { 'MixHash' }
	method new(+@items) {
		qh-endless(@items, self.qh-kind);
		my $mix = self.bless;
		for @items -> $item { $mix.qh-add($item, 1) }
		$mix
	}
	method STORE(Mu \values) { self.qh-assign(values) }
	method ASSIGN-KEY($element, $value) { self.qh-store($element, $value) }
	method DELETE-KEY($element) {
		my $held = self.qh-weight($element);
		self.qh-store($element, 0);
		$held
	}
}

# An empty container of the rank and mutability asked for.
my sub qh-make($rank, $mutable) {
	if $rank == 0 {
		return $mutable ?? SetHash.new !! Set.new;
	}
	if $rank == 1 {
		return $mutable ?? BagHash.new !! Bag.new;
	}
	$mutable ?? MixHash.new !! Mix.new
}

# Adds an element given with a weight written in a hash or a pair.
my sub qh-weigh($result, $rank, $element, $value) {
	if $rank == 0 {
		if $value {
			$result.qh-store($element, 1);
		}
	}
	elsif $rank == 1 {
		$result.qh-add($element, $value.Int);
	}
	else {
		$result.qh-add($element, $value ~~ Numeric ?? $value !! ($value ?? 1 !! 0));
	}
}

# What an operand of a set operator becomes: a container of the rank and
# mutability asked for. A container keeps its weights as far as the rank
# allows; a hash gives the keys whose value is true (a set) or the values
# as weights; a list gives its elements, and a `Pair` in it gives its key
# with the value as weight; anything else is one element. The elements of
# a list are those of `.flat` (an inner list that is not in a container
# gives its own elements), unless `$flat` is off: then they are taken as
# they are, as an assignment to a mutable container takes them.
my sub qh-coerce($operand, $rank, $mutable, $flat = True) {
	qh-check($operand);
	my $result = qh-make($rank, $mutable);
	if $operand === Nil {
		return $result;
	}
	# A type object is one element, not a container of elements.
	if !$operand.defined {
		$result.qh-add($operand, 1);
		return $result;
	}
	if $operand ~~ QuantHash {
		return $operand.qh-convert($rank, $mutable);
	}
	# A lone pair is a hash of one entry: its key with its value as weight.
	if $operand ~~ Pair {
		qh-weigh($result, $rank, $operand.key, $operand.value);
		return $result;
	}
	if $operand ~~ Associative {
		for $operand.pairs -> $pair {
			qh-weigh($result, $rank, $pair.key, $pair.value);
		}
		return $result;
	}
	if $operand ~~ List || $operand ~~ Seq || $operand ~~ Range {
		qh-finite($operand, 'coerce');
		for ($flat ?? $operand.flat !! $operand.list) -> $item {
			if $item ~~ Pair {
				qh-weigh($result, $rank, $item.key, $item.value);
			}
			else {
				$result.qh-add($item, 1);
			}
		}
		return $result;
	}
	$result.qh-add($operand, 1);
	$result
}

# Whether the value is walked as a whole: a list, a sequence, a range or a
# hash, as opposed to a container of weights or a single element.
my sub qh-iterable($operand) {
	$operand.defined && !($operand ~~ QuantHash) && !($operand ~~ Pair)
		&& ($operand ~~ List || $operand ~~ Seq || $operand ~~ Range || $operand ~~ Associative)
}

# The operands of a list operator as containers all of one rank. The rank
# is the highest among the operands (at least `$least`); the result is
# mutable when the first operand is a mutable container. The first
# `$as-given` operands give their elements without flattening.
my sub qh-operands(@operands, $least, $as-given = 0) {
	my $rank = $least;
	for @operands -> $operand {
		qh-check($operand);
		if $operand.defined && $operand ~~ QuantHash && $operand.rank > $rank {
			$rank = $operand.rank;
		}
	}
	my $mutable = @operands.elems > 0 && @operands[0].defined && @operands[0] ~~ QuantHash && @operands[0].mutable;
	my @coerced;
	my $index = 0;
	for @operands -> $operand {
		@coerced.push(qh-coerce($operand, $rank, False, $index >= $as-given));
		$index++;
	}
	[$rank, $mutable, |@coerced]
}

# The elements of all the containers, one per key.
my sub qh-universe(@containers) {
	my %elements;
	for @containers -> $container {
		for $container.qh-entries -> $entry {
			%elements{qh-key($entry.key)} = $entry.key;
		}
	}
	%elements
}

# Combines the weights the containers give to every element of the union of
# their elements. `&combine` gets the list of the weights and the rank.
my sub qh-combine(@operands, $least, &combine, $force-immutable = False, $as-given = 0) {
	if @operands.elems == 0 {
		return $least == 0 ?? Set.new !! Bag.new;
	}
	my ($rank, $mutable, @containers) = qh-operands(@operands, $least, $as-given);
	my $result = qh-make($rank, $mutable && !$force-immutable);
	my %elements = qh-universe(@containers);
	for %elements.values -> $element {
		$result.qh-store($element, combine(@containers.map({ .qh-weight($element) }).list, $rank));
	}
	$result
}

# Two operands as containers of one rank, for the comparisons.
my sub qh-pair($left, $right) {
	my ($rank, $mutable, @containers) = qh-operands([$left, $right], 0);
	@containers
}

# Whether the comparison holds for the weights of every element: `&holds`
# gets the weight in the left and the weight in the right operand.
my sub qh-all-weights($left, $right, &holds) {
	my @both = qh-pair($left, $right);
	my %elements = qh-universe(@both);
	for %elements.values -> $element {
		unless holds(@both[0].qh-weight($element), @both[1].qh-weight($element)) {
			return False;
		}
	}
	True
}

my sub qh-subset($left, $right) { qh-all-weights($left, $right, -> $a, $b { $a <= $b }) }
my sub qh-equal($left, $right) { qh-all-weights($left, $right, -> $a, $b { $a == $b }) }

# `$element (elem) $container`.
my sub qh-element($element, $container) {
	qh-check($element);
	qh-check($container);
	if $container === Nil {
		return False;
	}
	if !$container.defined {
		return qh-key($container) eq qh-key($element);
	}
	if $container ~~ QuantHash {
		return $container.qh-weight($element) != 0;
	}
	if $container ~~ Associative {
		# A hash finds only what is of the type of its keys: `Str` for an
		# ordinary hash, whatever it was made with for an object hash.
		my $key-type = $container.can('keyof') ?? $container.keyof !! Str;
		return $element ~~ $key-type && ?$container{$element};
	}
	if $container ~~ Range {
		qh-finite($container, 'test for membership in');
		if $element ~~ Numeric && $container.min ~~ Numeric {
			return $element >= $container.min && $element <= $container.max
				&& ($element - $container.min) % 1 == 0;
		}
		for $container.list -> $item {
			if qh-key($item) eq qh-key($element) {
				return True;
			}
		}
		return False;
	}
	if $container ~~ List || $container ~~ Seq {
		qh-finite($container, 'test for membership in');
		my $wanted = qh-key($element);
		for $container.list -> $item {
			if qh-key($item) eq $wanted {
				return True;
			}
		}
		return False;
	}
	if $container === Nil {
		return False;
	}
	qh-key($container) eq qh-key($element)
}

# The operators. The list operators take any number of operands; a call
# with none gives the empty set (the empty bag for `(+)` and `(.)`).

multi sub infix:<(|)>(**@operands) {
	qh-combine(@operands, 0, -> @w, $rank { @w.max })
}

multi sub infix:<(&)>(**@operands) {
	# Only an element that every operand has is in the result.
	qh-combine(@operands, 0, -> @w, $rank {
		my $least = @w[0];
		my $absent = False;
		for @w -> $weight {
			if $weight == 0 {
				$absent = True;
			}
			if $weight < $least {
				$least = $weight;
			}
		}
		$absent ?? 0 !! $least
	})
}

multi sub infix:<(-)>(**@operands) {
	qh-combine(@operands, 0, -> @w, $rank {
		my $weight = @w[0];
		my $index = 1;
		while $index < @w.elems {
			$weight -= @w[$index];
			if $rank < 2 && $weight < 0 {
				$weight = 0;
			}
			$index++;
		}
		$weight
	}, @operands.elems == 1)
}

# The weight of an element is the largest weight any operand gives it less
# the second largest, which for sets is "in exactly one of them".
multi sub infix:<(^)>(**@operands) {
	if @operands.elems == 1 {
		return qh-combine(@operands, 0, -> @w, $rank { @w[0] });
	}
	my $result = qh-combine(@operands, 0, -> @w, $rank {
		my @sorted = @w.sort({ $^b <=> $^a });
		@sorted[0] - @sorted[1]
	});
	# A mutable set whose partner is a plain list or hash gives a set that
	# cannot be changed; the other kinds keep their mutability.
	if $result.rank == 0 && $result.mutable && !(@operands[1].defined && @operands[1] ~~ QuantHash) {
		return $result.qh-convert(0, False);
	}
	$result
}

multi sub infix:<(+)>(**@operands) {
	# Type objects of a kind of mix, added, give a mix (one of the ways the
	# kinds are told apart by their types).
	my $least = 1;
	if @operands.elems > 0 {
		$least = 2;
		for @operands -> $operand {
			if $operand.defined || !($operand ~~ Mixy) {
				$least = 1;
			}
		}
	}
	# Two lists (or hashes) added first are counted element by element, as
	# they are: an inner list is one element. Any other operand is
	# flattened as a coercion to a bag flattens it.
	my $as-given = @operands.elems >= 2 && qh-iterable(@operands[0]) && qh-iterable(@operands[1]) ?? 2 !! 0;
	qh-combine(@operands, $least, -> @w, $rank {
		my $sum = 0;
		for @w -> $weight { $sum += $weight }
		$sum
	}, @operands.elems == 1, $as-given)
}

multi sub infix:<(.)>(**@operands) {
	qh-combine(@operands, 1, -> @w, $rank {
		my $product = 1;
		for @w -> $weight { $product *= $weight }
		$product
	})
}

multi sub infix:<<(<=)>>($left, $right) { qh-subset($left, $right) }
multi sub infix:<<(>=)>>($left, $right) { qh-subset($right, $left) }
multi sub infix:<<(<)>>($left, $right) { qh-subset($left, $right) && !qh-equal($left, $right) }
multi sub infix:<<(>)>>($left, $right) { qh-subset($right, $left) && !qh-equal($left, $right) }
multi sub infix:<<(==)>>($left, $right) { qh-equal($left, $right) }
multi sub infix:<(elem)>($element, $container) { qh-element($element, $container) }
multi sub infix:<(cont)>($container, $element) { qh-element($element, $container) }

multi sub infix:<∉>($element, $container) { !qh-element($element, $container) }
multi sub infix:<∌>($container, $element) { !qh-element($element, $container) }
multi sub infix:<⊄>($left, $right) { !(qh-subset($left, $right) && !qh-equal($left, $right)) }
multi sub infix:<⊅>($left, $right) { !(qh-subset($right, $left) && !qh-equal($left, $right)) }
multi sub infix:<⊈>($left, $right) { !qh-subset($left, $right) }
multi sub infix:<⊉>($left, $right) { !qh-subset($right, $left) }
multi sub infix:<≢>($left, $right) { !qh-equal($left, $right) }

# The coercions of every value. A pair in a list or a hash gives an element
# with its value as the weight; the containers have their own methods.
class RakuKit::Core::Any {
	method Set() { qh-coerce(self, 0, False) }
	method SetHash() { qh-coerce(self, 0, True) }
	method Bag() { qh-coerce(self, 1, False) }
	method BagHash() { qh-coerce(self, 1, True) }
	method Mix() { qh-coerce(self, 2, False) }
	method MixHash() { qh-coerce(self, 2, True) }
}

# Unlike the constructors, these flatten their arguments.
sub set(*@items) { Set.new(@items) }
sub bag(*@items) { Bag.new(@items) }
sub mix(*@items) { Mix.new(@items) }
