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
	# A type object is told by its identity, even a type of list.
	if !$value.defined {
		return $value.WHICH;
	}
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
# A coercion names the kind of container it makes.
my sub qh-finite($operand, $action, $what?) {
	if $operand ~~ Range || $operand ~~ Seq || $operand ~~ List {
		if $operand.is-lazy {
			die $what.defined
				?? X::Cannot::Lazy.new(action => $action, what => $what)
				!! X::Cannot::Lazy.new(action => $action);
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

# The empty immutable containers that `set()`, `bag()`, `mix()` and the
# coercions of an empty list give: one of each, made when first asked for.
my $qh-empty-set;
my $qh-empty-bag;
my $qh-empty-mix;

# The places of the containers whose text is being made, so that one that
# holds itself is not written for ever.
my %qh-rendering;

# What a view of a mutable container hands out for the weight of one
# element: it reads as the weight the element had when the view was made or
# last written to, and an assignment gives the element the new weight (which
# removes it when the weight is zero).
my sub qh-alias($container, $element, $weight) is raw {
	my $held = $weight;
	Proxy.new(
		FETCH => -> $ { $held },
		STORE => -> $, $value {
			my $new = $value // 0;
			# A mix keeps a number whatever it is given.
			$new = +$new if $container.rank == 2 && !($new ~~ Real);
			$container.qh-store($element, $new);
			my $now = $container.qh-weight($element);
			$held = $container.rank == 0 ?? $now != 0 !! $now;
		});
}

# Every kind of container does this role, through `Setty`, `Baggy` or
# `Mixy` below, which say its rank: 0 a set, 1 a bag, 2 a mix. A class
# that does one of those without saying whether it can be changed cannot.
role QuantHash {
	has %!entries;
	# Set once an immutable container has its elements: from then on an
	# assignment to it is an error. A container made empty by `new` takes
	# one assignment, which is how `my %h is Bag = …` fills it.
	has $!qh-sealed;

	method mutable() { False }

	# An empty container of the given rank and kind of mutability. The
	# classes are declared after the role, so a routine makes them.
	method qh-new($rank, $mutable) { qh-make($rank, $mutable) }

	method qh-seal() { $!qh-sealed = True; self }

	# The constructor takes its arguments as elements, as they are: a list
	# among them is one element. A single list argument gives its elements.
	method new(+@items) {
		qh-endless(@items, self.^name);
		my $made = self.bless;
		for @items -> $item { $made.qh-add($item, 1) }
		@items.elems ?? $made.qh-seal !! $made
	}

	# Pairs give their keys with their values as weights; anything else is
	# an element with the weight 1.
	method new-from-pairs(*@pairs) {
		qh-endless(@pairs, self.^name);
		my $made = self.bless;
		for @pairs -> $pair {
			if $pair ~~ Pair {
				qh-weigh($made, $made.rank, $pair.key, $pair.value, True);
			}
			else {
				$made.qh-add($pair, 1);
			}
		}
		$made.qh-seal
	}

	# What an assignment to the container means: a mutable container takes
	# the new elements in place of what it held; an immutable one only
	# once, when it was made empty (`my %h is Bag = …`). Two lists give
	# the elements and their weights side by side.
	method STORE(|arguments) {
		if !self.mutable && $!qh-sealed {
			die X::Assignment::RO.new(value => self);
		}
		if arguments.elems == 2 {
			self.qh-assign(arguments[0].list Z=> arguments[1].list);
		}
		else {
			self.qh-assign(arguments[0]);
		}
		self.mutable ?? self !! self.qh-seal
	}

	# The subscript assignments. An immutable container refuses them. The
	# assignment gives what the element is afterwards, which need not be
	# what was assigned: a set holds an element or not, and a bag no
	# negative weight.
	method ASSIGN-KEY($element, $value) {
		die X::Assignment::RO.new(value => self) unless self.mutable;
		self.qh-store($element, $value);
		self.AT-KEY($element)
	}
	method DELETE-KEY($element) {
		die X::Assignment::RO.new(value => self) unless self.mutable;
		my $held = self.AT-KEY($element);
		self.qh-store($element, 0);
		$held
	}

	# An element has no container another one could be put in place of.
	method BIND-KEY($element, Mu \value) {
		die X::Bind.new(target => self.^name);
	}

	# A copy with storage of its own, of the same class.
	method clone() {
		my $copy = self.WHAT.bless;
		for self.qh-entries -> $entry {
			$copy.qh-store($entry.key, $entry.value);
		}
		$copy.qh-seal
	}

	# Gives the element the weight, in the way the rank of the container
	# allows: a weight that does not qualify removes the element.
	#
	# A container of a class made with a type of keys (`Bag[Str]`) takes
	# only keys of that type; a type that coerces makes the key
	# (`Bag[Int()]`). Every other method here takes a key as it is: the
	# class with a type of keys has methods of its own that check a key
	# from outside first (`RakuKit::KeyTyped` below).
	method qh-store($element, $weight) {
		my \taken = CHECK-KEY-TYPE(self, $element);
		my $key = qh-key(taken);
		my $kept = $weight;
		if self.rank == 0 {
			$kept = $weight ?? 1 !! 0;
		}
		elsif self.rank == 1 {
			$kept = $weight.Int;
		}
		if $kept > 0 || (self.rank == 2 && $kept != 0) {
			# Neither part keeps a container: what the methods hand out
			# cannot be assigned to.
			%!entries{$key} = taken<> => $kept<>;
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
		for self.qh-plain-pairs -> $pair {
			%hash{$pair.key} = $pair.value;
		}
		Capture.new(hash => %hash)
	}

	# A type object counts as one thing, as any value does.
	method elems() { self.defined ?? %!entries.elems !! 1 }
	method Bool() { self.defined && %!entries.elems > 0 }

	# What a missing element weighs.
	method default() { self.rank == 0 ?? False !! 0 }

	# The type the keys have to be of: the one the class was made with
	# (`Bag[Str]`), `Mu` for a class made with none. And the type of the
	# weights, by the rank. Both are asked of a type object as often as of
	# a container.
	method keyof() { KEY-TYPE-OF(self) }
	method of() { self.rank == 0 ?? Bool !! (self.rank == 1 ?? UInt !! Real) }

	# The container of the same mutability that keeps weights as a set (a
	# bag, a mix) does: of a type object its type, of a container the
	# container itself or a copy made so.
	method Setty() { self.qh-kind-of(0) }
	method Baggy() { self.qh-kind-of(1) }
	method Mixy() { self.qh-kind-of(2) }
	method qh-kind-of($rank) {
		return qh-type($rank, self.mutable) unless self.defined;
		self.rank == $rank ?? self !! self.qh-convert($rank, self.mutable)
	}

	# The views of the entries are sequences, made afresh on every call.
	# A set gives `True` as the weight of each element.
	method keys() { self.qh-entries.map({ .key }) }
	# The weights of an immutable set are all `True` and known in number,
	# so the iterator over them tells how many are left (`count-only`).
	# The views of a container that can change do not tell.
	# The values, pairs and keys with values of a mutable container can be
	# written to (`qh-alias`); those of an immutable one are plain values.
	method values() {
		if self.defined && self.rank == 0 && !self.mutable {
			return (True xx %!entries.elems).List.Seq;
		}
		if self.defined && self.mutable {
			# `map` would give the values without their containers.
			return gather for self.qh-entries -> $entry {
				take-rw qh-alias(self, $entry.key, self.rank == 0 ?? True !! $entry.value);
			}
		}
		self.qh-entries.map({ self.rank == 0 ?? True !! .value })
	}
	method pairs() {
		if self.defined && self.mutable {
			return self.qh-entries.map({
				.key => qh-alias(self, .key, self.rank == 0 ?? True !! .value)
			});
		}
		self.qh-plain-pairs
	}
	method kv() {
		if self.defined && self.mutable {
			return gather for self.qh-entries -> $entry {
				take $entry.key;
				take-rw qh-alias(self, $entry.key, self.rank == 0 ?? True !! $entry.value);
			}
		}
		self.qh-entries.map({ |(.key, (self.rank == 0 ?? True !! .value)) })
	}
	# The pairs for reading only, which the methods that hand out no alias
	# use.
	method qh-plain-pairs() {
		self.qh-entries.map({ .key => (self.rank == 0 ?? True !! .value) })
	}
	method antipairs() { self.qh-plain-pairs.map({ .antipair }) }
	method invert() { self.qh-plain-pairs.map({ .antipair }) }
	# Each element as many times as its weight.
	method kxxv() {
		fail ".kxxv is not supported on a {self.^name}" if self.rank == 2;
		self.qh-entries.map({ |(.key xx (self.rank == 0 ?? 1 !! .value)) })
	}
	# What a container gives to the methods of lists is its pairs, element
	# to weight (`True` for a set), as for `for`-less iteration; those of a
	# mutable one can be written to as `pairs` can.
	method list() { self.pairs.list }
	method Seq() { self.pairs }
	method iterator() { self.pairs.iterator }
	method map($code) { self.pairs.map($code) }

	# As hashes: the keys stay the objects they are. `.hash` keeps the
	# type of the weights, `.Hash` does not.
	method hash() {
		return Hash.new unless self.defined;
		my %result := (self.rank == 0 ?? Hash[Bool, Mu] !! (self.rank == 1 ?? Hash[UInt, Mu] !! Hash[Real, Mu])).new;
		for self.qh-plain-pairs -> $pair {
			%result{$pair.key} = $pair.value;
		}
		%result
	}
	method Hash() {
		my %result{Mu};
		if self.defined {
			for self.qh-plain-pairs -> $pair {
				%result{$pair.key} = $pair.value;
			}
		}
		%result
	}

	# The pairs with the smallest (the largest) weight. The elements of a
	# set all weigh the same, so it gives what `.pairs` gives, whatever a
	# class of its own makes that.
	method minpairs() { self.rank == 0 ?? self.pairs !! self.qh-extreme-pairs(-1) }
	method maxpairs() { self.rank == 0 ?? self.pairs !! self.qh-extreme-pairs(1) }
	method qh-extreme-pairs($sign) {
		my @pairs = self.pairs;
		return () unless @pairs;
		my $best = @pairs[0].value;
		for @pairs -> $pair {
			$best = $pair.value if ($pair.value <=> $best) == ($sign < 0 ?? Less !! More);
		}
		@pairs.grep({ .value == $best }).List
	}

	# A format with one directive formats the elements, one with two the
	# element and its weight.
	method fmt($format = "%s\t%s", $separator = "\n") {
		my @starts = qh-directives($format);
		if @starts.elems < 2 {
			return self.keys.list.fmt($format, $separator);
		}
		my $first = $format.substr(0, @starts[1]);
		my $second = $format.substr(@starts[1]);
		self.qh-plain-pairs.map({ (.key,).fmt($first) ~ (.value,).fmt($second) }).join($separator)
	}
	# The adverbs go on as they were given: one that was not given is not
	# passed as an undefined one.
	method grep(Mu $matcher, *%adverbs) {
		self.pairs.grep($matcher, |%adverbs)
	}
	method first(Mu $matcher = Mu, *%adverbs) {
		self.pairs.first($matcher, |%adverbs)
	}
	# Only a set sorts its pairs with their aliases.
	method sort($code?) {
		my \pairs = self.rank == 0 ?? self.pairs !! self.qh-plain-pairs;
		$code.defined ?? pairs.sort($code) !! pairs.sort
	}

	# The entries chance works with, each with its weight as a number: only
	# the positive weights of a mix count.
	method qh-chances() {
		my @chances;
		for self.qh-entries -> $entry {
			my $weight = self.rank == 0 ?? 1 !! $entry.value;
			@chances.push($entry.key => $weight) if $weight > 0;
		}
		@chances
	}

	# `roll`: elements chosen by their weights, each time from all of them.
	# Without a count one element (`Nil` from an empty container); a count
	# that is `*` or `Inf` gives a sequence without an end.
	method roll($count?) {
		my @chances = self.qh-chances;
		my $total = qh-sum(@chances);
		if !$count.defined {
			return @chances ?? qh-choose(@chances, $total).key !! Nil;
		}
		my $todo = qh-count($count, $total);
		return ().Seq if $todo < 1 || !@chances;
		if $todo == Inf {
			return SEQUENCE-PASSES-TAKE(gather { loop { PRODUCE(qh-choose(@chances, $total).key) } });
		}
		(^$todo).map({ qh-choose(@chances, $total).key }).list.Seq
	}

	# `pick`: elements chosen by their weights, each one taken away from
	# what is left to choose from (a bag gives each of its elements at most
	# as many times as it holds it).
	method pick($count?) {
		fail ".pick is not supported on a {self.^name}, maybe use .roll instead?" if self.rank == 2;
		return self.roll if !$count.defined;
		self.qh-draw($count, False)
	}

	# `grab`: as `pick`, but what is chosen leaves the container.
	method grab($count?) {
		die X::Immutable.new(method => 'grab', typename => self.^name) unless self.mutable;
		fail ".grab is not supported on a {self.^name}" if self.rank == 2;
		if !$count.defined {
			my @one = self.qh-draw(1, True);
			return @one ?? @one[0] !! Nil;
		}
		self.qh-draw($count, True)
	}

	method qh-draw($count, $grab) {
		my @chances = self.qh-chances;
		my $total = qh-sum(@chances);
		my $todo = qh-count($count, $total);
		$todo = $total if $todo > $total;
		my @drawn;
		while $todo >= 1 {
			my $index = qh-choose-index(@chances, $total);
			@drawn.push(@chances[$index].key);
			my $left = @chances[$index].value - 1;
			$total -= 1;
			if $left > 0 {
				@chances[$index] = @chances[$index].key => $left;
			}
			else {
				@chances.splice($index, 1);
			}
			$todo -= 1;
		}
		if $grab {
			for @drawn -> $element {
				self.qh-store($element, self.qh-weight($element) - 1);
			}
		}
		@drawn.List.Seq
	}

	# `pickpairs`: whole entries, each with the same chance. Without a
	# count one `Pair`.
	method pickpairs($count?) {
		my @pairs = self.qh-plain-pairs;
		if !$count.defined {
			return @pairs ?? @pairs.pick !! Nil;
		}
		my $todo = qh-count($count, @pairs.elems);
		return ().Seq if $todo < 1;
		@pairs.pick($todo == Inf ?? * !! $todo).List.Seq
	}

	# `grabpairs`: as `pickpairs`, but the entries leave the container.
	method grabpairs($count?) {
		die X::Immutable.new(method => 'grabpairs', typename => self.^name) unless self.mutable;
		my @chosen = $count.defined ?? self.pickpairs($count) !! (self.pickpairs,).grep(Pair);
		for @chosen -> $pair {
			self.qh-store($pair.key, 0);
		}
		$count.defined ?? @chosen.List.Seq !! (@chosen ?? @chosen[0] !! Nil)
	}

	# A container as a number is what it holds: the sum of the weights.
	method Numeric() { self.total }
	method Int() { self.total.Int }
	method Num() { self.total.Num }
	method Real() { self.total }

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

	# An immutable container is already what it would be coerced to.
	method Set() { self.qh-coerced(0, False) }
	method SetHash() { self.qh-coerced(0, True) }
	method Bag() { self.qh-coerced(1, False) }
	method BagHash() { self.qh-coerced(1, True) }
	method Mix() { self.qh-coerced(2, False) }
	method MixHash() { self.qh-coerced(2, True) }
	method qh-coerced($rank, $mutable) {
		return self if !$mutable && !self.mutable && self.rank == $rank;
		qh-done(self.qh-convert($rank, $mutable))
	}

	method gist() {
		return '(' ~ self.^name ~ ')' unless self.defined;
		self.qh-render({
			my $body = self.qh-entries.map({
				self.rank == 0 || .value == 1 ?? .key.gist !! .key.gist ~ '(' ~ .value ~ ')'
			}).join(' ');
			self.^name ~ '(' ~ $body ~ ')'
		})
	}
	method Str() {
		# The type object warns and gives an empty string, as any other.
		return self.Mu::Str unless self.defined;
		self.qh-render({
			self.qh-entries.map({
				self.rank == 0 || .value == 1 ?? .key.Str !! .key.Str ~ '(' ~ .value ~ ')'
			}).join(' ')
		})
	}
	method raku() {
		return self.^name unless self.defined;
		self.qh-render({ self.qh-raku })
	}

	# A container that holds itself, at any depth, is written by its name
	# and its place inside its own text.
	method qh-render(&render) {
		my $place = self.WHERE;
		return self.^name ~ '_' ~ $place if %qh-rendering{$place}:exists;
		%qh-rendering{$place} = True;
		LEAVE { %qh-rendering{$place}:delete }
		render()
	}

	# A set lists its elements as arguments of `new`; a bag or a mix its
	# pairs, coerced, or given to `new-from-pairs` when the class has a
	# type of keys. The empty immutable containers of the core write as the
	# routine that makes them.
	method qh-raku() {
		my $name = self.^name;
		my @entries = self.qh-entries;
		if self.rank == 0 {
			if @entries.elems == 0 && !self.mutable && (self.WHAT =:= qh-type(0, False)) {
				return 'set()';
			}
			return $name ~ '.new(' ~ @entries.map({ .key.raku }).join(',') ~ ')';
		}
		if @entries.elems == 0 {
			# The classes are declared below the role.
			if !self.mutable && (self.WHAT =:= qh-type(self.rank, False)) {
				return self.rank == 1 ?? 'bag()' !! 'mix()';
			}
			return '().' ~ $name;
		}
		my $pairs = @entries.map({ .key.raku ~ '=>' ~ .value.raku }).join(',');
		self.keyof =:= Mu ?? '(' ~ $pairs ~ ').' ~ $name !! $name ~ '.new-from-pairs(' ~ $pairs ~ ')'
	}
	# What a container accepts as the right side of a smartmatch: whatever
	# has the same elements with the same weights once made a container of
	# its kind — a set for a set, a bag for a bag or a mix; a container of
	# that kind is taken as it is. A type object accepts as any type object
	# does, by its type.
	method ACCEPTS(Mu $topic) {
		return TYPE-ACCEPTS(self, $topic) unless self.defined;
		# The kinds are told by rank: `Setty` and `Baggy` are declared below.
		my $kind = $topic.defined && $topic ~~ QuantHash;
		if self.rank == 0 {
			return qh-equal(self, $kind && $topic.rank == 0 ?? $topic !! $topic.Set);
		}
		qh-equal(self, $kind && $topic.rank > 0 ?? $topic !! $topic.Bag)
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
		ValueObjAt.new(self.^name ~ '|' ~ self.qh-entries.map({ qh-key(.key) ~ '=>' ~ .value }).join(','))
	}
}

# The roles that tell the kinds of container apart: sets, bags, mixes
# (a mix is a kind of bag). Each says the rank of what does it.
role Setty does QuantHash {
	method rank() { 0 }
}

role Baggy does QuantHash {
	method rank() { 1 }
}

role Mixy does Baggy {
	method rank() { 2 }
}

# Sets, bags and mixes are hashes as far as types tell: they bind to a `%`
# parameter and smartmatch `Associative`. A class of the prelude cannot
# compose that role, so the runtime is told.
DECLARE-BUILTIN-ROLE(QuantHash, Associative);

# The immutable kinds are values: equal containers have the same identity.

class Set does Setty {
	method WHICH() { self.qh-which }
}

class SetHash does Setty {
	method mutable() { True }

	# Puts in (takes out) the value, or each value of a list.
	method set(\values) {
		for qh-each(values) -> $element { self.qh-store($element, 1) }
		Nil
	}
	method unset(\values) {
		for qh-each(values) -> $element { self.qh-store($element, 0) }
		Nil
	}
}

class Bag does Baggy {
	method WHICH() { self.qh-which }
}

class BagHash does Baggy {
	method mutable() { True }

	# Adds one of the value, or of each value of a list; `remove` takes
	# one away, down to none.
	method add(\values) {
		for qh-each(values) -> $element { self.qh-add($element, 1) }
		Nil
	}
	method remove(\values) {
		for qh-each(values) -> $element {
			self.qh-store($element, self.qh-weight($element) - 1) if self.qh-weight($element) > 0;
		}
		Nil
	}
}

# What a class made with a type of keys (`Bag[Str]`, `SetHash[Int()]`) does
# in its own way: a key that comes from outside is checked against the
# type first, and made by the type when the type coerces. The runtime gives
# such a class each method below that the class it was made from has, so a
# class made with no type runs none of this.
#
# No method here names an attribute: the methods run on objects of other
# classes than this one.
class RakuKit::KeyTyped {
	method AT-KEY($element) {
		my $weight = self.qh-weight(CHECK-KEY-TYPE(self, $element));
		self.rank == 0 ?? $weight != 0 !! $weight
	}
	method EXISTS-KEY($element) { self.qh-weight(CHECK-KEY-TYPE(self, $element)) != 0 }
	method qh-add($element, $weight) {
		my \taken = CHECK-KEY-TYPE(self, $element);
		self.qh-store(taken, self.qh-weight(taken) + $weight)
	}
	method remove(\values) {
		for qh-each(values) -> $element {
			my \taken = CHECK-KEY-TYPE(self, $element);
			my $held = self.qh-weight(taken);
			self.qh-store(taken, $held - 1) if $held > 0;
		}
		Nil
	}
}

# The values a method that changes a container is given: the elements of a
# list, or the one value.
my sub qh-each(\values) {
	values ~~ List || values ~~ Seq || values ~~ Range ?? values.list !! (values,)
}

class Mix does Mixy {
	method WHICH() { self.qh-which }
}

class MixHash does Mixy {
	method mutable() { True }
}

# The class of the rank and mutability asked for.
my sub qh-type($rank, $mutable) {
	if $rank == 0 {
		return $mutable ?? SetHash !! Set;
	}
	if $rank == 1 {
		return $mutable ?? BagHash !! Bag;
	}
	$mutable ?? MixHash !! Mix
}

# An empty container of the rank and mutability asked for, still open to
# the routines here that fill it.
my sub qh-make($rank, $mutable) {
	qh-type($rank, $mutable).bless
}

# A container made by a coercion or an operator, filled: an empty immutable
# one of the core classes is the one that `set()`, `bag()` or `mix()` give.
my sub qh-done($made) {
	if !$made.mutable && $made.elems == 0 {
		return qh-empty($made.rank) if $made.WHAT =:= qh-type($made.rank, False);
	}
	$made.qh-seal
}

my sub qh-empty($rank) {
	if $rank == 0 {
		return $qh-empty-set //= Set.bless.qh-seal;
	}
	if $rank == 1 {
		return $qh-empty-bag //= Bag.bless.qh-seal;
	}
	$qh-empty-mix //= Mix.bless.qh-seal
}

# The number of elements a `pick`, `roll` or `grab` asks for: code is given
# how many there are to choose from, `*` is all of them (`Inf`), a negative
# count none. A count that is not a number at all cannot be used.
my sub qh-count($count, $available) {
	my $wanted = $count;
	if $wanted ~~ Whatever {
		return Inf;
	}
	if $wanted ~~ Callable {
		$wanted = $wanted($available);
	}
	return Inf if $wanted == Inf;
	return 0 if $wanted < 0;
	$wanted.Int
}

# The sum of the weights of the pairs.
my sub qh-sum(@chances) {
	my $sum = 0;
	for @chances -> $pair { $sum += $pair.value }
	$sum
}

# The index of a pair chosen at random, each with the chance its weight
# gives it among all of them.
my sub qh-choose-index(@chances, $total) {
	my $point = rand * $total;
	my $index = 0;
	for @chances -> $pair {
		$point -= $pair.value;
		return $index if $point < 0;
		$index++;
	}
	@chances.elems - 1
}

my sub qh-choose(@chances, $total) {
	@chances[qh-choose-index(@chances, $total)]
}

# Where the directives of a format start (a `%%` is none).
my sub qh-directives($format) {
	my @starts;
	my $position = 0;
	my $length = $format.chars;
	while $position < $length {
		if $format.substr($position, 1) eq '%' {
			if $position + 1 < $length && $format.substr($position + 1, 1) eq '%' {
				$position += 2;
				next;
			}
			@starts.push($position);
		}
		$position++;
	}
	@starts
}

# Adds an element given with a weight written in a hash or a pair. A
# weight of a mix made by a coercion or `new-from-pairs` (`$strict`) has
# to be a finite real number; an operand of a set operator gives a value
# that is not a number as true (1) or false (0).
my sub qh-weigh($result, $rank, $element, $value, $strict = False) {
	if $rank == 0 {
		if $value {
			$result.qh-store($element, 1);
		}
	}
	elsif $rank == 1 {
		$result.qh-add($element, $value.Int);
	}
	elsif $strict {
		if $value ~~ Num && ($value != $value || $value == Inf || $value == -Inf) {
			die X::OutOfRange.new(what => 'Value', got => $value, range => '-Inf^..^Inf');
		}
		$result.qh-add($element, $value.Real);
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
my sub qh-coerce($operand, $rank, $mutable, $flat = True, :$strict) {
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
		qh-weigh($result, $rank, $operand.key, $operand.value, $strict);
		return $result;
	}
	if $operand ~~ Associative {
		for $operand.pairs -> $pair {
			qh-weigh($result, $rank, $pair.key, $pair.value, $strict);
		}
		return $result;
	}
	if $operand ~~ List || $operand ~~ Seq || $operand ~~ Range {
		qh-finite($operand, 'coerce', qh-type($rank, $mutable).^name);
		for ($flat ?? $operand.flat !! $operand.list) -> $item {
			if $item ~~ Pair {
				qh-weigh($result, $rank, $item.key, $item.value, $strict);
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
		return qh-empty($least == 0 ?? 0 !! 1);
	}
	my ($rank, $mutable, @containers) = qh-operands(@operands, $least, $as-given);
	# A first operand of a class of the kind of the result (a subclass of
	# `Bag`) gives its class to the result.
	my $type = qh-type($rank, $mutable && !$force-immutable);
	my $first = @operands[0];
	if $first.defined && $first ~~ $type {
		$type = $first.WHAT;
	}
	my $result = $type.bless;
	my %elements = qh-universe(@containers);
	for %elements.values -> $element {
		$result.qh-store($element, combine(@containers.map({ .qh-weight($element) }).list, $rank));
	}
	qh-done($result)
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

# A subset that is not equal. The operands are made containers once: a
# sequence among them can be read only once.
my sub qh-proper-subset($left, $right) {
	my @both = qh-pair($left, $right);
	qh-subset(@both[0], @both[1]) && !qh-equal(@both[0], @both[1])
}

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
		# ordinary hash (which says that it converts its keys, but no element
		# is converted here), whatever it was made with for an object hash.
		my $key-type = $container.can('keyof') ?? $container.keyof !! Str;
		$key-type = Str if $key-type === Str(Any);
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

# The largest weight among the operands that hold the element: a negative
# weight of a mix stays when no other operand has the element.
multi sub infix:<(|)>(**@operands) {
	qh-combine(@operands, 0, -> @w, $rank { @w.grep({ $_ != 0 }).max })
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
multi sub infix:<<(<)>>($left, $right) { qh-proper-subset($left, $right) }
multi sub infix:<<(>)>>($left, $right) { qh-proper-subset($right, $left) }
multi sub infix:<<(==)>>($left, $right) { qh-equal($left, $right) }
multi sub infix:<(elem)>($element, $container) { qh-element($element, $container) }
multi sub infix:<(cont)>($container, $element) { qh-element($element, $container) }

multi sub infix:<∉>($element, $container) { !qh-element($element, $container) }
multi sub infix:<∌>($container, $element) { !qh-element($element, $container) }
multi sub infix:<⊄>($left, $right) { !qh-proper-subset($left, $right) }
multi sub infix:<⊅>($left, $right) { !qh-proper-subset($right, $left) }
multi sub infix:<⊈>($left, $right) { !qh-subset($left, $right) }
multi sub infix:<⊉>($left, $right) { !qh-subset($right, $left) }
multi sub infix:<≢>($left, $right) { !qh-equal($left, $right) }

# The coercions of every value. A pair in a list or a hash gives an element
# with its value as the weight; the containers have their own methods.
class RakuKit::Core::Any {
	method Set() { qh-done(qh-coerce(self, 0, False)) }
	method SetHash() { qh-done(qh-coerce(self, 0, True)) }
	method Bag() { qh-done(qh-coerce(self, 1, False)) }
	method BagHash() { qh-done(qh-coerce(self, 1, True)) }
	method Mix() { qh-done(qh-coerce(self, 2, False, :strict)) }
	method MixHash() { qh-done(qh-coerce(self, 2, True, :strict)) }
}

# Unlike the constructors, these flatten their arguments. Without any they
# give the one empty container of their kind.
sub set(*@items) { qh-listed(Set, @items) }
sub bag(*@items) { qh-listed(Bag, @items) }
sub mix(*@items) { qh-listed(Mix, @items) }

my sub qh-listed($type, @items) {
	qh-endless(@items, $type.^name);
	@items ?? $type.new(@items) !! qh-empty($type.rank)
}
