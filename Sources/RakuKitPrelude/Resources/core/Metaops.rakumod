# Routines behind the reduction operators and the other metaoperators, the
# definedness chains and the repetition operator, loaded when the
# interpreter starts.
#
# The parser turns `[op] list` into a call of the routine the associativity
# of `op` picks, with the operator as a value, and calls what it returns
# with the list. What the operator gives for no values and for one value
# is the operator's own business: it is called with no arguments, or with
# the one value, so that `[+] ()` is what `infix:<+>()` is. A comparison
# (a chain) with fewer than two values is true without calling it.
#
# These routines return from helper routines, never from the blocks they
# hand out: a `return` in such a block would leave the routine that made
# it.
#
# The code a metaoperator hands out takes its operands as `Mu`, so that a
# junction among them is one value and is not taken apart before the
# operator underneath sees it, and binds them without copying, so that an
# assignment operator underneath (`X=`, `»+=«`) writes to the variables
# and elements it was given.

# Stands for an operand that was not passed: the code of a metaoperator may
# be called with fewer operands than it takes, as a reduction of fewer than
# two values does.
my class Absent {
}

# Reduction of an operator that groups to the left: `[-] 10, 3, 2` is
# `(10 - 3) - 2`. The triangle form (`[\-]`) gives every partial result.
# The answer is a value: a container a fold may give is for `reduce` alone.
sub METAOP_REDUCE_LEFT(&op, $triangle = False) {
	-> +@values { reduce-left(&op, $triangle, @values)<> }
}

# Reduction of an operator that groups to the right: `[**] 2, 3, 2` is
# `2 ** (3 ** 2)`. The triangle form gives the partial results in the order
# they are worked out, from the right.
sub METAOP_REDUCE_RIGHT(&op, $triangle = False) {
	-> +@values { reduce-right(&op, $triangle, @values)<> }
}

# Reduction of a comparison: `[<] 1, 2, 3` is true when every neighbouring
# pair is. The result is the first false answer, else `True`. Two or more
# operands are compared as they came, in their variables, so that
# `[=:=] $x, $y` asks about the variables; one operand is a list of values,
# as the slurpy `+@` makes it.
sub METAOP_REDUCE_CHAIN(&op, $triangle = False) {
	-> Mu \first = Absent, Mu \second = Absent, |more {
		reduce-chain(&op, $triangle, reduced-operands(first, second, more))
	}
}

my sub reduced-operands(Mu \first, Mu \second, \more) {
	return (first, second, |more) unless absent(second);
	return () if absent(first);
	operand-values(first)
}

my sub operand-values(+@values) {
	@values.is-lazy ?? @values !! @values.List
}

# Reduction of an operator that takes any number of operands at once:
# `[(|)] <a b>, <c>` is `(|)(<a b>, <c>)`. The triangle form applies the
# operator to every prefix of the values.
sub METAOP_REDUCE_LIST(&op, $triangle = False) {
	-> +@values { reduce-list(&op, $triangle, @values, False) }
}

# The same for the operators of the list infix level (`Z`, `X`, `...`).
# They get the values themselves, not the elements that hold them: a list
# held in an element is a list for them to combine, not one value.
sub METAOP_REDUCE_LISTINFIX(&op, $triangle = False) {
	-> +@values { reduce-list(&op, $triangle, @values, True) }
}

# The negation of a comparison, as in `[!==]` and `!eqv`: a comparison of
# fewer than two values is true. The operands reach the comparison in the
# variables they came in, so that `$x !=:= $x` is false.
sub METAOP_NEGATE(&op) {
	-> Mu \left = Absent, Mu \right = Absent, |more {
		negated-call(&op, left, right, more)
	}
}

my sub negated-call(&op, Mu \left, Mu \right, \more) {
	return True if absent(right);
	return negated(op(left, right)) if more.elems == 0;
	negated(op(left, right, |more))
}

# The opposite of what a comparison answered. A `Failure` is no answer: it
# is passed on as it is, so that `9 !%% 0` fails as `9 %% 0` does, instead
# of being taken as false and turned into `True`.
my sub negated(Mu \answer) {
	answer ~~ Failure ?? answer !! !answer
}

# `Rop`: the operator with its operands the other way round, the last one
# first, for any number of them. Two operands reach the operator in the
# variables they came in (`$x R=:= $y`).
sub METAOP_REVERSE(&op) {
	-> Mu \left = Absent, Mu \right = Absent, |more {
		reversed-call(&op, left, right, more)
	}
}

my sub reversed-call(&op, Mu \left, Mu \right, \more) {
	return op() if absent(left);
	return op(left) if absent(right);
	return op(right, left) if more.elems == 0;
	op(|(left, right, |more).reverse)
}

# Reduction of an operator that does not group (`cmp`, `..`), as `Xcmp`
# with three lists needs it: two values at most.
sub METAOP_REDUCE_NONASSOC(&op, $triangle = False) {
	-> +@values {
		if @values.elems > 2 {
			die "Incorrect number of elements for non-associative operator: expected 2, got {@values.elems}";
		}
		reduce-left(&op, $triangle, @values)<>
	}
}

# A short-circuiting operator (`&&`, `and`, `||`, `or`, `//`, `xor`, `^^`)
# or `xx` under `X`, `Z` or `!`, where an operand on a position the
# operator may leave unread came as code without parameters (a thunk). The
# operator runs such code when it needs the value, and only then: `xx`
# runs its left side once for every copy. Any other operand is a value.
sub METAOP_THUNKED(Str $symbol) {
	if $symbol eq '&&' || $symbol eq 'and' {
		return -> |operands { thunked-and(operands.list) };
	}
	if $symbol eq '||' || $symbol eq 'or' {
		return -> |operands { thunked-or(operands.list) };
	}
	if $symbol eq '//' {
		return -> |operands { thunked-defined(operands.list) };
	}
	if $symbol eq 'xor' || $symbol eq '^^' {
		return -> |operands { thunked-xor(operands.list) };
	}
	if $symbol eq 'xx' {
		return -> |operands { thunked-repeat(operands.list) };
	}
	die "No delayed form of the operator $symbol";
}

# `a op= b` for an operator made by a metaoperator (`[R-]=`, `»+=«`,
# `X*=`): the result of the operator is assigned to the left operand, which
# comes in as the variable or the element itself, and that is the answer.
# A left operand that is not defined counts as the value of the operator
# with no operands, so that `$x [R~]= "a"` starts from the empty string.
sub METAOP_ASSIGN(&op) {
	-> Mu \target, Mu \value { target = assigned-value(&op, target, value) }
}

my sub assigned-value(&op, Mu \target, Mu \value) {
	if target.defined {
		return op(target, value);
	}
	op(op(), value)
}

# A chain of comparisons with a metaoperator among them, as in
# `a !before b !before c`: operands and operators alternate. Every operand
# is worked out once, before the chain; the answer is the first comparison
# that is not true, else the last one.
sub METAOP_CHAIN(|parts) {
	my $count = parts.elems;
	my $answer = True;
	my $index = 1;
	while $index < $count {
		my &compare = parts[$index];
		$answer = compare(parts[$index - 1], parts[$index + 1]);
		if !$answer {
			return $answer;
		}
		$index += 2;
	}
	$answer
}

# `Xop`: the operator applied to every combination of one value from each
# list, the first list varying slowest. `&reduce` is the reduction of the
# operator: it combines the values when there are not exactly two lists.
# The answer is a sequence, lazy when one of the lists is; a list with no
# end may stand anywhere, though only the first one ever moves on from its
# first value then.
sub METAOP_CROSS(&op, &reduce) {
	-> Mu \first = Absent, Mu \second = Absent, |more {
		cross-call(&op, &reduce, first, second, more)
	}
}

# `Zop`: the operator applied to the first values of all the lists, then
# to the second ones, and so on, until the shortest list ends. A `*` in a
# list stands for the value before it: at its end, for as long as needed.
# The answer is lazy when every list is.
sub METAOP_ZIP(&op, &reduce) {
	-> Mu \first = Absent, Mu \second = Absent, |more {
		zip-call(&op, &reduce, first, second, more)
	}
}

# `X` and `Z` alone: the combinations are lists. With `:with` the given
# operator combines the values instead, as `Xop` and `Zop` do. `cross` and
# `zip` are the same operators under a name.
sub infix:<X>(Mu \first = Absent, Mu \second = Absent, |more) {
	combination(True, first, second, more)
}

sub infix:<Z>(Mu \first = Absent, Mu \second = Absent, |more) {
	combination(False, first, second, more)
}

sub cross(Mu \first = Absent, Mu \second = Absent, |more) {
	combination(True, first, second, more)
}

sub zip(Mu \first = Absent, Mu \second = Absent, |more) {
	combination(False, first, second, more)
}

# `X` (`$cross`) or `Z` with the operator `:with` names, the comma without
# one.
my sub combination($cross, Mu \first, Mu \second, \more) {
	my \rest = more.list;
	unless more.hash<with>:exists {
		return $cross
			?? cross-call(&infix:<,>, &METAOP_REDUCE_LISTINFIX, first, second, rest)
			!! zip-call(&infix:<,>, &METAOP_REDUCE_LISTINFIX, first, second, rest);
	}
	my &op = with-operator(more<with>);
	my &reduce = named-reduction(&op);
	$cross
		?? cross-call(&op, &reduce, first, second, rest)
		!! zip-call(&op, &reduce, first, second, rest)
}

# The value of `:with`, which has to be code.
my sub with-operator(&with) {
	&with
}

# How an operator given as a value combines more than two values, by the
# way it groups: from the right as `**`, as a chain of comparisons, all at
# once as the comma, from the left as any other code.
my sub named-reduction(&op) {
	my $grouping = ROUTINE-ASSOCIATIVITY(&op);
	return &METAOP_REDUCE_RIGHT if $grouping eq 'right';
	return &METAOP_REDUCE_CHAIN if $grouping eq 'chain';
	return &METAOP_REDUCE_LEFT unless $grouping eq 'list';
	combines-lists(&op) ?? &METAOP_REDUCE_LISTINFIX !! &METAOP_REDUCE_LIST
}

# True for the operators that are given the values without the elements
# that hold them (see `METAOP_REDUCE_LISTINFIX`).
my sub combines-lists(&op) {
	my $name = &op.name;
	$name eq 'infix:<,>' || $name eq 'infix:<Z>' || $name eq 'infix:<X>'
}

# `»op«` and its variants: the operator applied element by element, walking
# into lists and hashes at any depth. A side whose marks point at the
# operator (`dwim-left` for `«` on the left, `dwim-right` for `»` on the
# right) is repeated or cut to the length of the other side. With fewer
# than two operands the operator is applied to what there is.
sub METAOP_HYPER(&op, :$dwim-left, :$dwim-right) {
	my $left-dwim = ?$dwim-left;
	my $right-dwim = ?$dwim-right;
	-> Mu \left = Absent, Mu \right = Absent, |more {
		hyper-call(&op, $left-dwim, $right-dwim, left, right, more)
	}
}

# `-« x`: the prefix operator applied to every value inside the operand.
sub METAOP_HYPER_PREFIX(&op, Mu \value) {
	quanthash(value) ?? hyper-unary-weights(&op, value) !! hyper-unary(&op, value)
}

# `x»++`, and the calls `x».&f(…)` and `x».(…)`, which come as code of one
# parameter: the code applied to every value inside the operand, at any
# depth. An array gives an array, a hash a hash of its own type, by its
# values. Code among the values (`x».()`) is a value, not walked into. A
# set, a bag or a mix is walked by its weights only as the operand itself.
sub METAOP_HYPER_POSTFIX(&op, Mu \value) {
	quanthash(value) ?? hyper-unary-weights(&op, value) !! hyper-unary(&op, value)
}

# `x»[i]`, `x»<k>`, `x»{k}` and `x».&elems`: the code applied to every
# element of the operand, a hash by its values. Like a method that asks
# about a list as a whole, it does not walk into the elements (a subscript
# of a list of lists subscripts the inner lists), and a list of any kind, an
# array too, gives a list; a hash gives a hash of its own type.
sub METAOP_HYPER_APPLY(Mu \value, &code) {
	if hashy(value) && !(value ~~ Pair) {
		my @keys = value.keys;
		my @values;
		for @keys -> $key {
			@values.push(code(value{$key}));
		}
		return hash-result(value, @keys, @values);
	}
	if listy(value) {
		my \items = as-list(value);
		my @values;
		my $index = 0;
		while $index < items.elems {
			# Bound, not pushed: a `Slip` the code gives is one result and
			# is not spread among the others, and `Nil` stays `Nil`.
			@values[$index] := code(items[$index]);
			$index++;
		}
		return @values.List;
	}
	code(value)
}

# The calls on every element that name what they call in any other way than
# `x».name`: `x».$code(…)`, `x».&f(…)`, `x»."name"(…)`, `x».Type::name(…)`,
# and all of them with a mark (`x».?name`, `x».+$code`, `x».*"name"()`).
# `callee` is the name of the method as a string, or the code itself; it
# says whether the call asks about a list as a whole and stops at the
# elements of the operand, or reaches the elements of nested lists too.
# `code` makes the call for one element, its first argument. When it takes
# a second one it is given `callee`, so that a name or code that has to be
# worked out (`x»."{ … }"()`) is worked out once for all the elements.
sub METAOP_HYPER_CALLED(Mu \value, Mu \callee, &code) {
	my &call = &code.count > 1 ?? -> Mu \element { code(element, callee) } !! &code;
	# The weights of a set, a bag or a mix are no lists.
	!quanthash(value) && asks-whole-list(callee)
		?? METAOP_HYPER_APPLY(value, &call)
		!! METAOP_HYPER_POSTFIX(&call, value)
}

# True for what a hyper call does not hand down into nested lists: the name
# of a method that asks about a list as a whole, that method itself as the
# language has it, and any code declared `is nodal`. A routine of the
# program that only has such a name is not one of them.
my sub asks-whole-list(Mu \callee) {
	if callee ~~ Str {
		return callee.defined && nodal-method(callee);
	}
	unless callee ~~ Routine && callee.defined {
		return False;
	}
	if callee.can('nodal') || callee === &elems {
		return True;
	}
	my $name = callee.name;
	unless nodal-method($name) {
		return False;
	}
	for List, Array, Hash, Seq, Range, Any -> Mu \type {
		return True if type.^lookup($name) === callee;
	}
	False
}

# `x».[i; j; …]`: the element of `value` at `i`, then the element of that at
# `j`, and so on; a value that is no list is a list of itself. An index that
# is a list, a range, `*` or code (`*-1`, given the number of elements)
# picks several, and the result is then the list of every element picked,
# in order; with single indices only it is the one element. The elements
# are given in their containers, so that the result can be assigned to
# (`@a[0;*;1] = …`, `@a[f();0] = …`): a list of several is a `List` that
# holds the containers themselves. An adverb written after the brackets
# comes as a named argument.
sub ELEMENT-AT-DIMENSIONS(Mu \value, |dimensions) is raw {
	my \indices = dimensions.list;
	my \adverbs = dimensions.hash;
	if adverbs.elems {
		return dimensions-adverb(value, indices, adverbs);
	}
	my $level = 0;
	while $level < indices.elems {
		if picks-several(indices[$level]) {
			my @picked;
			elements-at-dimensions(value, indices, 0, @picked);
			# `.List` would copy the values out of the containers.
			return List.new(|@picked);
		}
		$level++;
	}
	element-at-dimensions(value, indices, 0)
}

# `@a[i;j]:exists` and the other adverbs, for single indices only. `:k`
# answers the indices, `:kv` and `:p` them with the element, and an element
# that is not there gives nothing. An adverb turned off reads the element,
# but `:!exists`, which answers that it is not there.
my sub dimensions-adverb(Mu \value, \indices, \adverbs) {
	my $name = adverbs.keys[0];
	unless adverbs.elems == 1 && ($name eq 'exists' || $name eq 'delete' || $name eq 'k'
			|| $name eq 'v' || $name eq 'kv' || $name eq 'p') {
		die X::Multi::NoMatch.new;
	}
	for indices -> \index {
		unless index ~~ Int {
			fail X::NYI.new(feature => ":$name on multi-dimensional slices");
		}
	}
	my $on = so adverbs{$name};
	if $name eq 'exists' {
		return dimensions-exist(value, indices, 0, indices.elems) == $on;
	}
	if !$on {
		return element-at-dimensions(value, indices, 0);
	}
	if $name eq 'delete' {
		# `Nil` where there is not even the row of the element.
		if !dimensions-exist(value, indices, 0, indices.elems - 1) {
			return Nil;
		}
		return delete-at-dimensions(value, indices, 0);
	}
	# Asked of the value with all the indices at once, which an array with
	# a shape and a class that writes the two methods answer themselves.
	if !value.EXISTS-POS(|indices) {
		return ();
	}
	my @key;
	for indices -> $index {
		@key.push($index);
	}
	if $name eq 'k' {
		return @key.List;
	}
	# Bound, so that the answer can be assigned to.
	my \element = value.AT-POS(|indices);
	if $name eq 'v' {
		return element;
	}
	if $name eq 'kv' {
		return (@key.List, element);
	}
	Pair.new(@key.List, element)
}

# True when the first `count` indices lead to an element.
my sub dimensions-exist(Mu \value, \indices, $level, $count) {
	if $level >= $count {
		return True;
	}
	if !(value[indices[$level]]:exists) {
		return False;
	}
	dimensions-exist(value[indices[$level]], indices, $level + 1, $count)
}

my sub delete-at-dimensions(Mu \value, \indices, $level) {
	if $level + 1 >= indices.elems {
		return value[indices[$level]]:delete;
	}
	delete-at-dimensions(value[indices[$level]], indices, $level + 1)
}

# `%h{a;b;…}`: one argument for each dimension. A list, a range or a
# sequence that is in no container gives each of its keys, `*` every key
# there is; anything else is one key, a list in a container and code too.
# The result is always a list of the elements in their containers, so that
# it can be assigned to; reading makes no hashes on the way. Of the adverbs
# only `:exists` is taken.
sub ELEMENT-AT-KEYS(Mu \value, |dimensions) is raw {
	my \keys = dimensions.list;
	my \adverbs = dimensions.hash;
	if adverbs.elems {
		return keys-adverb(value, keys, adverbs);
	}
	my @picked;
	elements-at-keys(value, keys, 0, @picked);
	# `.List` would copy the values out of the containers.
	List.new(|@picked)
}

# One key in every dimension asks about one place and is answered by a
# `Bool`; otherwise the answer is a flat list of them.
my sub keys-adverb(Mu \value, \keys, \adverbs) {
	unless adverbs.elems == 1 && (adverbs<exists>:exists) {
		die X::Multi::NoMatch.new;
	}
	my $on = so adverbs<exists>;
	# Lazy keys in the last dimension are answered as they are asked for,
	# so keys without an end do no harm here.
	my \final = keys[keys.elems - 1];
	if picks-several-keys(final) && final.WHAT !=== Whatever && final.is-lazy {
		return lazy gather take-existing(value, keys, 0, $on);
	}
	my @found;
	keys-existing(value, keys, 0, @found);
	my $level = 0;
	while $level < keys.elems {
		if picks-several-keys(keys[$level]) {
			my @answers;
			for @found -> $present {
				@answers.push($present == $on);
			}
			return @answers.List;
		}
		$level++;
	}
	@found[0] == $on
}

my sub keys-existing(Mu \value, \keys, $level, @found) {
	for keys-of-dimension(value, keys[$level]) -> $key {
		if $level + 1 >= keys.elems {
			@found.push(so value{$key}:exists);
		}
		else {
			keys-existing(value{$key}, keys, $level + 1, @found);
		}
	}
}

my sub take-existing(Mu \value, \keys, $level, $on) {
	if $level + 1 >= keys.elems {
		for keys[$level].list -> \key {
			take (so value{key}:exists) == $on;
		}
		return;
	}
	for keys-of-dimension(value, keys[$level]) -> $key {
		take-existing(value{$key}, keys, $level + 1, $on);
	}
}

my sub elements-at-keys(Mu \value, \keys, $level, @picked) {
	if $level >= keys.elems {
		# Bound, not pushed: the list keeps the container of the element.
		@picked[@picked.elems] := value;
		return;
	}
	my \dimension = keys[$level];
	if !picks-several-keys(dimension) && !(dimension ~~ Callable) {
		elements-at-keys(value{dimension}, keys, $level + 1, @picked);
		return;
	}
	for keys-of-dimension(value, dimension) -> $key {
		elements-at-keys(value{$key}, keys, $level + 1, @picked);
	}
}

# The keys one dimension stands for in `value`.
my sub keys-of-dimension(Mu \value, Mu \dimension) {
	my @keys;
	if picks-several-keys(dimension) {
		gather-keys(value, dimension, @keys);
	}
	elsif dimension ~~ Callable {
		# Code is a key like any other here: it is not called.
		@keys.push(~dimension);
	}
	else {
		@keys.push(dimension);
	}
	@keys
}

my sub gather-keys(Mu \value, Mu \dimension, @keys) {
	if dimension.WHAT === Whatever {
		if value.defined && value ~~ Associative {
			for value.keys -> $key {
				@keys.push($key);
			}
		}
		return;
	}
	# The keys are read whole, which keys without an end never are. Nothing
	# tells those from other lazy ones, so every lazy list is refused.
	if dimension.is-lazy {
		die X::Cannot::Lazy.new(action => 'subscript');
	}
	for dimension.list -> \key {
		if picks-several-keys(key) {
			gather-keys(value, key, @keys);
		}
		else {
			@keys.push(key);
		}
	}
}

# `*` picks several wherever it is kept; a list in a container is one key.
my sub picks-several-keys(Mu \dimension) {
	dimension.WHAT === Whatever || (dimension.VAR.^name ne 'Scalar'
		&& (dimension ~~ Positional || dimension ~~ Seq || dimension ~~ Range))
}

my sub picks-several(Mu \index) {
	index.WHAT === Whatever || index ~~ Callable || index ~~ Positional || index ~~ Seq || index ~~ Range
}

my sub element-at-dimensions(Mu \value, \indices, $level) is raw {
	if $level >= indices.elems {
		return value;
	}
	element-at-dimensions(value[indices[$level]], indices, $level + 1)
}

my sub elements-at-dimensions(Mu \value, \indices, $level, @picked) {
	if $level >= indices.elems {
		# Bound, not pushed: the list keeps the container of the element.
		@picked[@picked.elems] := value;
		return;
	}
	my \index = indices[$level];
	if !picks-several(index) {
		elements-at-dimensions(value[index], indices, $level + 1, @picked);
		return;
	}
	for dimension-positions(value, index) -> $position {
		elements-at-dimensions(value[$position], indices, $level + 1, @picked);
	}
}

# The positions an index that picks several stands for in `value`. Code is
# called with the number of elements, and a list it answers is taken as a
# list written there.
my sub dimension-positions(Mu \value, Mu \index) {
	if index.WHAT === Whatever {
		return ^value.elems;
	}
	my @positions;
	if index ~~ Callable {
		my \answer = index.(value.elems);
		if !(answer ~~ Positional || answer ~~ Seq || answer ~~ Range) {
			return (answer,);
		}
		add-positions(value, answer, @positions);
	}
	else {
		add-positions(value, index, @positions);
	}
	@positions
}

# The positions of a list. One without an end is cut where `value` ends,
# decided before it is walked: a range that goes to infinity is closed at the
# last element, any other lazy list stops at the first element that is not
# there.
my sub add-positions(Mu \value, Mu \index, @positions) {
	if index ~~ Range && index.max === Inf {
		my $from = index.excludes-min ?? index.min + 1 !! index.min;
		if $from === -Inf {
			$from = 0;
		}
		for $from ..^ value.elems -> $position {
			@positions.push($position);
		}
		return;
	}
	my $lazy = index.is-lazy;
	# A sequence is walked once for every element of the dimension before.
	my \items = index ~~ Seq ?? index.cache !! index.list;
	for items -> \item {
		my $position = item ~~ Callable ?? item.(value.elems) !! item;
		if item.VAR.^name ne 'Scalar' && ($position ~~ Positional || $position ~~ Seq || $position ~~ Range) {
			add-positions(value, $position, @positions);
			next;
		}
		if $lazy && !(value[$position]:exists) {
			last;
		}
		@positions.push($position);
	}
}

# True for an operand a metaoperator was not given.
my sub absent(Mu \value) {
	value.WHAT === Absent
}

# A list a metaoperator walks into: a defined list, array, range or
# sequence. A junction is one value.
my sub listy(Mu \value) {
	if value.WHAT === Junction {
		return False;
	}
	value.defined && (value ~~ Positional || value ~~ Seq || value ~~ Range)
}

# A hash, a map or a pair a hyper operator walks into.
my sub hashy(Mu \value) {
	if value.WHAT === Junction {
		return False;
	}
	value.defined && (value ~~ Associative || value ~~ Pair)
}

# A set, a bag or a mix (or a mutable one): a hyper operator walks into it
# as into a hash, by its elements and their weights. The types are declared
# after this unit, so they are known by a method of theirs.
my sub quanthash(Mu \value) {
	if value.WHAT === Junction || !value.defined || value ~~ Cool {
		return False;
	}
	so value.can('qh-entries')
}

# What a hyper operator walks into as into a hash.
my sub hyper-hashy(Mu \value) {
	hashy(value) || quanthash(value)
}

# True for a list or an array held in a scalar, which `X` and `Z` take as
# one value. A sequence never is. The container is asked, not the
# elements: flattening the list to look would read a sequence among them.
my sub itemized(Mu \value) {
	if !listy(value) || value ~~ Seq || value.is-lazy {
		return False;
	}
	value.VAR ~~ Scalar
}

# The values of a list that has an end, read by position: a list or an
# array is that itself, so that its elements can be assigned to. An array
# with several dimensions gives the list of its leaves, to be assigned to
# as well.
my sub as-list(Mu \value) {
	return value.list unless value ~~ List;
	HAS-DIMENSIONS(value) ?? SHAPED-LEAVES(value) !! value
}

# True when `value`, read at `$index` of a list, is not one of its values
# but lies past them. A lazy list or array has an end once its values have
# run out (`is-lazy` gives `False` from then on); read past it, it gives
# `Nil` or an element not assigned yet. A lazy `Seq` read past its last
# value gives `Nil`.
my sub list-ended(\source, $index, Mu \value) {
	return $index >= source.elems unless source.is-lazy;
	value.WHAT === Nil
}

# The values of one operand of `X` or `Z`, read one at a time: `value-at`
# for `X`, which comes back to them, `next-value` for `Z`, which does not.
# A list with an end (`list`) is read by position, so that the elements of
# an array come in their containers (`@a X*= 10`); so is a list without one
# (`open`), until its values run out. A sequence (`seq`) is read through
# its iterator, taken at the first read, so that the code behind it runs
# for one value at a time, in step with the code behind the other
# operands; `X` keeps the values it gave, to combine them again.
my class ListOperand {
	has Mu $!source;
	has $!kind;
	has $!size;
	has Mu $!iterator;
	has $!started;
	has $!done;
	has @!kept;
	has $!position;
	has $!repeating;
	has Mu $!last;

	submethod BUILD(Mu :$source, :$kind) {
		$!source := $source;
		$!kind = $kind;
		$!size = $kind eq 'list' ?? $source.elems !! Inf;
		$!started = False;
		$!done = False;
		$!position = 0;
		$!repeating = 0;
		$!last := Any;
	}

	# What the laziness of the answer is learned from.
	method model() is raw { $!source }

	method is-lazy() { $!kind ne 'list' && $!source.is-lazy }

	# The value at `$index`, `IterationEnd` past the last one.
	method value-at($index) is raw {
		if $!kind eq 'list' {
			return $index < $!size ?? $!source[$index] !! IterationEnd;
		}
		if $!kind eq 'open' {
			my \value = $!source[$index];
			return list-ended($!source, $index, value) ?? IterationEnd !! value;
		}
		while !$!done && $index >= @!kept.elems {
			my \value = self.pulled-value;
			if value =:= IterationEnd {
				$!done = True;
			}
			else {
				@!kept[@!kept.elems] := value;
			}
		}
		$index < @!kept.elems ?? @!kept[$index] !! IterationEnd
	}

	# The value after the one given last, `IterationEnd` when there are no
	# more. A `*` among the values stands for the value before it (`Any`
	# at the start) until another value comes, and for ever when none does.
	method next-value() is raw {
		return $!last if $!repeating == 2;
		my \value = $!kind eq 'seq' ?? self.pulled-value !! self.value-at($!position);
		$!position++;
		if value =:= IterationEnd {
			return IterationEnd unless $!repeating;
			$!repeating = 2;
			return $!last;
		}
		if value.WHAT === Whatever {
			$!repeating = 1;
			return $!last;
		}
		$!repeating = 0;
		$!last := value;
		value
	}

	method pulled-value() is raw {
		unless $!started {
			$!iterator := $!source.iterator;
			$!started = True;
		}
		$!iterator.pull-one
	}
}

# One operand of `X` or `Z` as the values it stands for: a list gives its
# elements, a hash its pairs, anything else is one value, and so is a list
# held in a scalar when `$whole` says to look for one. A set, a bag or a mix
# gives its pairs when `$sets` says so (`Z`) and is one value otherwise
# (`X`).
my sub list-operand(Mu \operand, $whole, $sets) {
	if listy(operand) && !($whole && itemized(operand)) {
		if operand ~~ Seq {
			return ListOperand.new(source => operand, kind => 'seq');
		}
		if operand.is-lazy {
			return ListOperand.new(source => operand, kind => 'open');
		}
		return ListOperand.new(source => as-list(operand), kind => 'list');
	}
	if hashy(operand) && !(operand ~~ Pair) && ($sets || !quanthash(operand)) {
		return ListOperand.new(source => operand.list, kind => 'list');
	}
	ListOperand.new(source => (operand,), kind => 'list')
}

# The operands of `X` or `Z` as they came: none gives an empty sequence;
# one is the list of the lists to combine, unless it is not a list.
my sub cross-call(&op, &reduce, Mu \first, Mu \second, \more) {
	if absent(first) {
		return ().Seq;
	}
	if absent(second) {
		if listy(first) && !first.is-lazy {
			return cross-lists(&op, &reduce, as-list(first), False);
		}
		return cross-lists(&op, &reduce, (first,), False);
	}
	if more.elems == 0 {
		return cross-lists(&op, &reduce, (first, second), True);
	}
	cross-lists(&op, &reduce, (first, second, |more), True)
}

my sub cross-lists(&op, &reduce, \operands, $whole) {
	my @sources;
	my $index = 0;
	while $index < operands.elems {
		@sources.push(list-operand(operands[$index], $whole, False));
		$index++;
	}
	my $pairwise = @sources.elems == 2;
	my &combine = $pairwise ?? &op !! reduce(&op);
	# Bound, not held in a scalar: the sequence given back is run when the
	# call is sunk, so that `@a X*= 10;` assigns. It is lazy when one of
	# the lists is, and without an end when one of them is.
	my \values = SEQUENCE-PASSES-TAKE(gather {
		cross-take(&op, &combine, $pairwise, @sources, 0, ());
	});
	# Marked once for each list; the sequence is bound, so that marking it
	# is not sinking it.
	for @sources -> $source {
		my \marked = SEQUENCE-LAZY-LIKE(values, $source.model);
	}
	values
}

# Takes the combinations that start with the values in `prefix`, one from
# each list before the list at `$depth`. False when the list at `$depth`
# has no values: then there are no combinations at all, and the lists
# before it are not read on.
my sub cross-take(&op, &combine, $pairwise, @sources, $depth, \prefix) {
	my $source = @sources[$depth];
	my $last = $depth == @sources.elems - 1;
	my $index = 0;
	while True {
		my \value = $source.value-at($index);
		return $index > 0 if value =:= IterationEnd;
		if !$last {
			return False unless cross-take(&op, &combine, $pairwise, @sources, $depth + 1, (|prefix, value));
		}
		elsif $pairwise {
			PRODUCE(op(prefix[0], value));
		}
		else {
			PRODUCE(combine((|prefix, value)));
		}
		$index++;
	}
}

my sub zip-call(&op, &reduce, Mu \first, Mu \second, \more) {
	if absent(first) {
		return ().Seq;
	}
	if absent(second) {
		if listy(first) && !first.is-lazy {
			return zip-lists(&op, &reduce, as-list(first), False);
		}
		return zip-lists(&op, &reduce, (first,), False);
	}
	if more.elems == 0 {
		return zip-lists(&op, &reduce, (first, second), True);
	}
	zip-lists(&op, &reduce, (first, second, |more), True)
}

my sub zip-lists(&op, &reduce, \operands, $whole) {
	my @sources;
	my $lazy = True;
	my $index = 0;
	while $index < operands.elems {
		my $source = list-operand(operands[$index], $whole, True);
		$lazy = False unless $source.is-lazy;
		@sources.push($source);
		$index++;
	}
	if @sources.elems == 0 {
		return ().Seq;
	}
	my $pairwise = @sources.elems == 2;
	my &combine = $pairwise ?? &op !! reduce(&op);
	# Bound, not held in a scalar, as for `X`.
	my \values = SEQUENCE-PASSES-TAKE(gather {
		zip-take(&op, &combine, $pairwise, @sources);
	});
	$lazy ?? values.lazy !! values
}

# Every step reads one value of each list, all of them, and the zip ends at
# the first step where one of the lists has none left.
my sub zip-take(&op, &combine, $pairwise, @sources) {
	while True {
		if $pairwise {
			my \left = @sources[0].next-value;
			my \right = @sources[1].next-value;
			return if left =:= IterationEnd || right =:= IterationEnd;
			PRODUCE(op(left, right));
		}
		else {
			my $tuple = ();
			my $ended = False;
			my $which = 0;
			while $which < @sources.elems {
				my \value = @sources[$which].next-value;
				if value =:= IterationEnd {
					$ended = True;
				}
				else {
					$tuple = (|$tuple, value);
				}
				$which++;
			}
			return if $ended;
			PRODUCE(combine($tuple<>));
		}
	}
}

my sub hyper-call(&op, $dl, $dr, Mu \left, Mu \right, \more) {
	if more.elems > 0 {
		die "Got " ~ (more.elems + 2) ~ " to hyper, expected 0,1,2";
	}
	if absent(left) {
		return op();
	}
	if absent(right) {
		return op(left);
	}
	hyper-pair(&op, left, right, $dl, $dr)
}

# One step of a hyper operator: hashes and pairs first, then lists, and two
# values that are neither go to the operator.
my sub hyper-pair(&op, Mu \left, Mu \right, $dl, $dr) {
	my $left-hash = hyper-hashy(left);
	my $right-hash = hyper-hashy(right);
	if $left-hash || $right-hash {
		return hyper-associative(&op, left, right, $left-hash, $right-hash, $dl, $dr);
	}
	my $left-list = listy(left);
	my $right-list = listy(right);
	if $left-list && $right-list {
		return hyper-lists(&op, left, right, $dl, $dr);
	}
	if $left-list {
		return hyper-list-item(&op, left, right, $dl, $dr);
	}
	if $right-list {
		return hyper-item-list(&op, left, right, $dl, $dr);
	}
	op(left, right)
}

# A hyper step with a hash or a pair on at least one side. A pair keeps its
# key and has the operator applied to its value; two pairs with different
# keys give `Nil`. A hash against a list cannot be: the keys of a hash
# have no order.
my sub hyper-associative(&op, Mu \left, Mu \right, $left-hash, $right-hash, $dl, $dr) {
	if $left-hash && $right-hash {
		if left ~~ Pair {
			if right ~~ Pair {
				if left.key === right.key {
					return Pair.new(left.key, hyper-pair(&op, left.value, right.value, $dl, $dr));
				}
				return Nil;
			}
			return Pair.new(left.key, hyper-pair(&op, left.value, right, $dl, $dr));
		}
		if right ~~ Pair {
			return Pair.new(right.key, hyper-pair(&op, left, right.value, $dl, $dr));
		}
		return hyper-hashes(&op, left, right, $dl, $dr);
	}
	if $left-hash {
		if listy(right) && right ~~ List {
			hyper-unordered(&op, left, right, left, $dl, $dr);
		}
		if left ~~ Pair {
			return Pair.new(left.key, hyper-pair(&op, left.value, right, $dl, $dr));
		}
		return hyper-hash-item(&op, left, right, $dl, $dr);
	}
	if listy(left) && left ~~ List {
		hyper-unordered(&op, left, right, right, $dl, $dr);
	}
	if right ~~ Pair {
		return Pair.new(right.key, hyper-pair(&op, left, right.value, $dl, $dr));
	}
	hyper-item-hash(&op, left, right, $dl, $dr)
}

# Two hashes: the keys of the left one (only those the right one has too,
# when the left side may be cut), then the keys only the right one has
# (unless the right side may be cut). A key one side lacks reads as an
# undefined value there.
my sub hyper-hashes(&op, Mu \left, Mu \right, $dl, $dr) {
	my @keys;
	my %taken;
	for left.keys -> $key {
		if !$dl || (right{$key}:exists) {
			@keys.push($key);
			%taken{$key} = True;
		}
	}
	if !$dr {
		for right.keys -> $key {
			if !(%taken{$key}:exists) {
				@keys.push($key);
				%taken{$key} = True;
			}
		}
	}
	my @values;
	quietly {
		for @keys -> $key {
			@values.push(hyper-pair(&op, left{$key}, right{$key}, $dl, $dr));
		}
	}
	hash-result(left, @keys, @values)
}

# A hash against one value: the values of the hash are a list against it.
my sub hyper-hash-item(&op, Mu \left, Mu \right, $dl, $dr) {
	my $count = left.elems;
	if !($count == 1 || ($count > 1 && $dr) || ($count == 0 && ($dl || $dr))) {
		hyper-uneven(&op, $count, 1);
	}
	my @keys = left.keys;
	my @values;
	for @keys -> $key {
		@values.push(hyper-pair(&op, left{$key}, right, $dl, $dr));
	}
	hash-result(left, @keys, @values)
}

my sub hyper-item-hash(&op, Mu \left, Mu \right, $dl, $dr) {
	my $count = right.elems;
	if !($count == 1 || ($count > 1 && $dl) || ($count == 0 && ($dl || $dr))) {
		hyper-uneven(&op, 1, $count);
	}
	my @keys = right.keys;
	my @values;
	for @keys -> $key {
		@values.push(hyper-pair(&op, left, right{$key}, $dl, $dr));
	}
	hash-result(right, @keys, @values)
}

# Two lists. A side that may not be repeated or cut must have no end that
# would have to be reached; without either, both sides must be as long.
my sub hyper-lists(&op, Mu \left, Mu \right, $dl, $dr) {
	my $left-lazy = left.is-lazy;
	my $right-lazy = right.is-lazy;
	if $left-lazy {
		if $right-lazy {
			hyper-infinite(&op, 'both');
		}
		if !$dl || $dr {
			hyper-infinite(&op, 'left');
		}
	}
	if $right-lazy && (!$dr || $dl) {
		hyper-infinite(&op, 'right');
	}
	my \lefts = $left-lazy ?? left !! as-list(left);
	my \rights = $right-lazy ?? right !! as-list(right);
	my $left-size = $left-lazy ?? Inf !! lefts.elems;
	my $right-size = $right-lazy ?? Inf !! rights.elems;
	my $left-end = dwim-end(lefts, $left-size, $dl);
	my $right-end = dwim-end(rights, $right-size, $dr);
	my $count;
	if $dl && $dr {
		$count = $left-end == 0 || $right-end == 0 ?? 0 !! ($left-end max $right-end);
	}
	elsif $dl {
		$count = $left-end == 0 ?? 0 !! $right-size;
	}
	elsif $dr {
		$count = $right-end == 0 ?? 0 !! $left-size;
	}
	else {
		if $left-size != $right-size {
			hyper-uneven(&op, $left-size, $right-size);
		}
		$count = $left-size;
	}
	my @values;
	my $index = 0;
	while $index < $count {
		@values.push(hyper-pair(&op,
			lefts[dwim-position($index, $left-end, $left-size, $dl)],
			rights[dwim-position($index, $right-end, $right-size, $dr)],
			$dl, $dr));
		$index++;
	}
	hyper-result(left, @values)
}

# How many values of a side are repeated: all of them, or, when the side
# ends with `*`, those before it.
my sub dwim-end(\values, $size, $dwim) {
	if $dwim && $size != Inf && $size > 1 && values[$size - 1].WHAT === Whatever {
		return $size - 1;
	}
	$size
}

# The position of the value a side gives for the `$index`th result: a side
# that is repeated starts again after its end, or, when it ended with `*`,
# keeps giving its last value.
my sub dwim-position($index, $end, $size, $dwim) {
	if !$dwim || $index < $end {
		return $index;
	}
	if $end < $size {
		return $end - 1;
	}
	$index % $end
}

# A list against one value: the value goes with every element, which needs
# the list side to be repeatable unless the list has exactly one element.
# A sequence keeps its values: it can be read again afterwards.
my sub hyper-list-item(&op, Mu \left, Mu \right, $dl, $dr) {
	if left.is-lazy {
		hyper-infinite(&op, 'left');
	}
	my \lefts = left ~~ Seq ?? left.cache !! as-list(left);
	my $count = lefts.elems;
	if !($count == 1 || ($count > 1 && $dr) || ($count == 0 && ($dl || $dr))) {
		hyper-uneven(&op, $count, 1);
	}
	my @values;
	my $index = 0;
	while $index < $count {
		@values.push(hyper-pair(&op, lefts[$index], right, $dl, $dr));
		$index++;
	}
	hyper-result(left, @values)
}

my sub hyper-item-list(&op, Mu \left, Mu \right, $dl, $dr) {
	if right.is-lazy {
		hyper-infinite(&op, 'right');
	}
	my \rights = right ~~ Seq ?? right.cache !! as-list(right);
	my $count = rights.elems;
	if !($count == 1 || ($count > 1 && $dl) || ($count == 0 && ($dl || $dr))) {
		hyper-uneven(&op, 1, $count);
	}
	my @values;
	my $index = 0;
	while $index < $count {
		@values.push(hyper-pair(&op, left, rights[$index], $dl, $dr));
		$index++;
	}
	hyper-result(right, @values)
}

# A prefix or postfix operator, or the code of a call, applied to every
# value inside, at any depth. A set, a bag or a mix inside is one value.
my sub hyper-unary(&op, Mu \value) {
	if hashy(value) && !(value ~~ Pair) && !quanthash(value) {
		my @keys = value.keys;
		my @values;
		for @keys -> $key {
			@values.push(hyper-unary(&op, value{$key}));
		}
		return hash-result(value, @keys, @values);
	}
	if listy(value) {
		my \items = as-list(value);
		my @values;
		my $index = 0;
		while $index < items.elems {
			@values.push(hyper-unary(&op, items[$index]));
			$index++;
		}
		return hyper-result(value, @values);
	}
	op(value)
}

# A set, a bag or a mix as the operand of a prefix or postfix operator or of
# code: applied to the weight of every element, which gives a container of
# the same kind. The code gets the weight in a variable of its own: what it
# leaves there is the new weight of a container that can be changed
# (`$baghash»--`); one that cannot keeps its weights.
my sub hyper-unary-weights(&op, Mu \value) {
	my @keys;
	my @values;
	for value.qh-plain-pairs -> $pair {
		my $weight = $pair.value;
		@keys.push($pair.key);
		@values.push(op($weight));
		if value.mutable && !($weight eqv $pair.value) {
			value{$pair.key} = $weight;
		}
	}
	hash-result(value, @keys, @values)
}

# The list a hyper operator gives for a list it walked: an array gives an
# array of the same type and with the same type of elements when the values
# fit it (`my Int @a; @a »*» 2`), else a list (`@a »/» 4`); a slip gives a
# slip, anything else a list.
my sub hyper-result(Mu \model, @values) {
	if model ~~ Slip {
		return @values.Slip;
	}
	# What is made of an array with a shape is a list.
	if model ~~ Array && !IS-SHAPED(model) {
		my $made;
		try {
			$made = model.WHAT === Array ?? array-like(model, @values) !! model.WHAT.new(@values);
		}
		# Without its container: an itemized array would be one element
		# of the list it is assigned to (`my @r = @a »~» @b`).
		return $made.defined ?? $made<> !! @values.List;
	}
	@values.List
}

# The values in an array that takes elements as `model` does: a typed
# array is still `Array`, its type of elements is in its descriptor. Dies
# when a value does not fit.
my sub array-like(Mu \model, @values) {
	my \made = ARRAY-LIKE(model);
	made = @values;
	made
}

# The hash a hyper operator gives for a hash it walked: of the same type,
# with the keys given and the values worked out for them. A set, a bag or a
# mix gives one of its kind, which keeps a value as its kind keeps weights:
# a set the keys whose value is true, a bag and a mix those whose weight
# it can hold.
my sub hash-result(Mu \model, @keys, @values) {
	if quanthash(model) {
		my $made = model.qh-new(model.rank, model.mutable);
		my $index = 0;
		while $index < @keys.elems {
			$made.qh-store(@keys[$index], @values[$index]);
			$index++;
		}
		# Without its container, as below: an item would be one value of
		# the list or hash it is assigned to.
		return $made<>;
	}
	if model ~~ Map && !(model ~~ Hash) {
		my @pairs;
		my $index = 0;
		while $index < @keys.elems {
			# The bare value: a map keeps the container a pair brings, and
			# would then let its element be changed.
			@pairs.push(Pair.new(@keys[$index], @values[$index]<>));
			$index++;
		}
		return Map.new(@pairs);
	}
	my $made = empty-hash-like(model);
	my $index = 0;
	while $index < @keys.elems {
		$made{@keys[$index]} = @values[$index];
		$index++;
	}
	$made<>
}

# An empty hash of the kind of `model`: a hash that keeps its keys as
# objects (`my %{Any}`) gives one of its type, with its type of keys; a
# hash of a class derived from `Hash` one of that class, made with `new`;
# any other a plain `Hash`. A plain hash does not take over the type and
# default of the values of the model: what the operator gives need not be
# of that type.
my sub empty-hash-like(Mu \model) {
	unless model.WHAT === Hash {
		my \made = HASH-LIKE(model);
		return made if made.WHAT === model.WHAT;
		my $own;
		try {
			$own = model.WHAT.new;
		}
		return $own if $own.defined && $own ~~ Hash;
	}
	my %plain;
	%plain
}

my sub hyper-uneven(&op, $left-elems, $right-elems) {
	die X::HyperOp::NonDWIM.new(operator => &op, left-elems => $left-elems, right-elems => $right-elems,
		recursing => True);
}

my sub hyper-infinite(&op, $side) {
	die X::HyperOp::Infinite.new(operator => &op, side => $side);
}

my sub hyper-unordered(&op, Mu \left, Mu \right, Mu \keyed, $dl, $dr) {
	die left.^name ~ ' ' ~ hyper-name(&op, $dl, $dr) ~ ' ' ~ right.^name
		~ ' can never work reliably: order of keys in ' ~ keyed.^name ~ ' is indeterminate';
}

# The hyper operator as it is written in ASCII, for messages.
my sub hyper-name(&op, $dl, $dr) {
	my $name = '';
	try {
		$name = &op.name // '';
	}
	my $symbol = $name;
	if $name.chars > 8 && ($name.starts-with('infix:<') || $name.starts-with('infix:«')) {
		$symbol = $name.substr(7, $name.chars - 8);
	}
	if $symbol eq '' {
		$symbol = 'op';
	}
	($dl ?? '<<' !! '>>') ~ $symbol ~ ($dr ?? '>>' !! '<<')
}

# The operator applied to two values. The values come in as parameters, so
# a result that keeps them (a pair, a list) holds the values and not the
# variables of the fold.
my sub apply-pair(&op, Mu $left, Mu $right) {
	op($left, $right)
}

# An operand of a triangle reduction of a list operator that the operator
# works out (a delayed operand, or code `andthen` and its relatives call),
# as every prefix of the values gets it: it is worked out the first time a
# prefix needs it, and what it gave is the answer from then on, so that its
# side effects happen once, however many prefixes reach it. The value the
# code of `andthen` gets is the same in every prefix: the operands before
# it are the same.
my class Remembered {
	has Mu $.operand;
	has Mu $!result;
	has $!done = False;

	method answer(&work) {
		unless $!done {
			$!result := work($!operand);
			$!done = True;
		}
		$!result
	}
}

# True for an operand the parser delayed: code without parameters made of
# the expression written there. Code the program wrote is a value.
my sub thunk(Mu $operand) {
	$operand.WHAT !=== Junction && $operand ~~ WhateverCode && $operand.count == 0
}

# The value of an operand: a delayed one is worked out now.
my sub forced(Mu $operand) {
	return $operand.answer(&forced) if $operand.WHAT === Remembered;
	thunk($operand) ?? $operand() !! $operand
}

# `&&` and `and`: the first false value, or the last one.
my sub thunked-and(\operands) {
	return &infix:<&&>() unless operands.elems;
	my $value = forced(operands[0]);
	my $index = 1;
	while $index < operands.elems {
		return $value unless $value;
		$value = forced(operands[$index]);
		$index++;
	}
	$value
}

# `||` and `or`: the first true value, or the last one.
my sub thunked-or(\operands) {
	return &infix:<||>() unless operands.elems;
	my $value = forced(operands[0]);
	my $index = 1;
	while $index < operands.elems {
		return $value if $value;
		$value = forced(operands[$index]);
		$index++;
	}
	$value
}

# `//`: the first defined value, or the last one.
my sub thunked-defined(\operands) {
	return &infix:<//>() unless operands.elems;
	my $value = forced(operands[0]);
	my $index = 1;
	while $index < operands.elems {
		return $value if $value.defined;
		$value = forced(operands[$index]);
		$index++;
	}
	$value
}

# `xor` and `^^`: the one true value; `Nil` as soon as a second one turns
# up, and the operands after it are not worked out; the last value when
# none is true.
my sub thunked-xor(\operands) {
	return &infix:<^^>() unless operands.elems;
	my $found;
	my $seen = False;
	my $value;
	my $index = 0;
	while $index < operands.elems {
		$value = forced(operands[$index]);
		if $value {
			return Nil if $seen;
			$seen = True;
			$found = $value;
		}
		$index++;
	}
	$seen ?? $found !! $value
}

# `xx`: a delayed left side is worked out for every copy. Further counts
# repeat the result of the ones before.
my sub thunked-repeat(\operands) {
	return &infix:<xx>() unless operands.elems;
	my $first = operands[0];
	return forced($first) if operands.elems == 1;
	my $result = thunk($first) ?? REPEAT-THUNK($first, operands[1]) !! REPEAT-VALUE($first, operands[1]);
	my $index = 2;
	while $index < operands.elems {
		$result = REPEAT-VALUE($result, operands[$index]);
		$index++;
	}
	$result
}

# Values without an end (`[\*] 1..*`). The triangle form of an operator
# that groups to the left, of a comparison and of a list operator gives its
# partial results as they are asked for; a single result would never come,
# and neither would the first partial result of one that groups to the
# right.
my sub reduce-endless(&op, $triangle, @values, $kind, $plain = False) {
	if !$triangle || $kind eq 'right' {
		die X::Cannot::Lazy.new(action => 'reduce');
	}
	if $kind eq 'chain' {
		return SEQUENCE-LAZY(SEQUENCE-PASSES-TAKE(gather {
			PRODUCE(True);
			my $answer = True;
			my $index = 1;
			while True {
				my \value = @values[$index];
				last if list-ended(@values, $index, value);
				if $answer {
					$answer = apply-pair(&op, @values[$index - 1], value);
				}
				PRODUCE($answer);
				$index++;
			}
		}));
	}
	if $kind eq 'list' {
		return SEQUENCE-LAZY(SEQUENCE-PASSES-TAKE(gather {
			my @prefix;
			my $index = 0;
			while True {
				my \value = @values[$index];
				last if list-ended(@values, $index, value);
				prefix-push(@prefix, triangle-operand(&op, $index, value));
				my \partial = list-apply(&op, @prefix.List, $plain);
				last if triangle-ended(partial);
				PRODUCE(partial);
				$index++;
			}
		}));
	}
	SEQUENCE-LAZY(SEQUENCE-PASSES-TAKE(gather {
		my $accumulator := @values[0];
		PRODUCE($accumulator);
		my $index = 1;
		while True {
			my \value = @values[$index];
			last if list-ended(@values, $index, value);
			$accumulator := apply-pair(&op, $accumulator, value);
			PRODUCE($accumulator);
			$index++;
		}
	}))
}

# How many operands a fold gives the operator at a time: as many as it says
# it takes, but two when that is fewer or any number.
my sub operands-at-once(&op) {
	my $count = &op.count;
	$count > 2 && $count != Inf ?? $count !! 2
}

# A fold steps with `loop`, not at the end of a body: a `next` in the code
# it folds with goes on with the next value, a `last` leaves what there is.
# The operator is given the elements as they lie, and what it gives is kept
# as it is, so that code with a raw parameter can hand a container on.
my sub reduce-left(&op, $triangle, @values) is raw {
	if @values.is-lazy {
		my $size = operands-at-once(&op);
		return reduce-endless(&op, $triangle, @values, 'left') if $size == 2 || !$triangle;
		# Bound, here and below, so that a sequence it ends with is not sunk.
		return SEQUENCE-LAZY(SEQUENCE-PASSES-TAKE(gather {
			my \folded = fold-groups-left(&op, $size, $triangle, @values);
		}));
	}
	my $count = @values.elems;
	if $count < 2 && !$triangle {
		return $count == 0 ?? op() !! op(@values[0]);
	}
	if $count > 2 || $triangle {
		# Asked here, not through `operands-at-once`: a call for every short
		# fold is felt.
		my $size = &op.count;
		if $size > 2 && $size != Inf {
			if $triangle {
				return partial-results(SEQUENCE-PASSES-TAKE(gather {
					my \folded = fold-groups-left(&op, $size, $triangle, @values);
				}));
			}
			return $count < $size ?? op(|@values) !! fold-groups-left(&op, $size, $triangle, @values);
		}
	}
	if $triangle {
		return partial-results(SEQUENCE-PASSES-TAKE(gather {
			if $count > 0 {
				my $accumulator := @values[0];
				PRODUCE($accumulator);
				loop (my $index = 1; $index < $count; $index++) {
					$accumulator := op($accumulator, @values[$index]);
					PRODUCE($accumulator);
				}
			}
		}));
	}
	my $accumulator := @values[0];
	loop (my $index = 1; $index < $count; $index++) {
		$accumulator := op($accumulator, @values[$index]);
	}
	$accumulator
}

# A fold from the left with an operator of `$size` operands, more than two:
# each call takes the result so far and the next values, and values too few
# for another call are left out. With `$triangle` every result is handed to
# the `gather` this is called in.
my sub fold-groups-left(&op, $size, $triangle, @values) is raw {
	my $accumulator;
	my $started = False;
	my @group;
	for @values -> Mu \value {
		if $started {
			@group[@group.elems] := value;
			if @group.elems == $size - 1 {
				my \operands = @group.List;
				@group = ();
				$accumulator := op($accumulator, |operands);
				PRODUCE($accumulator) if $triangle;
			}
		}
		else {
			$accumulator := value;
			$started = True;
			PRODUCE($accumulator) if $triangle;
		}
	}
	$accumulator
}

# The partial results of a triangle reduction of values that end, worked out
# at once. They are kept as the operator gave them: an element of an array
# would turn a `Nil` (`[\^^] 1, 1`) into `Any`.
my sub partial-results(\partials) {
	partials.eager.Seq
}

# From the right, what the operator gives for no values or for one is a
# partial result too.
my sub reduce-right(&op, $triangle, @values) is raw {
	return reduce-endless(&op, $triangle, @values, 'right') if @values.is-lazy;
	my $count = @values.elems;
	my $size = $count > 1 ?? operands-at-once(&op) !! 2;
	if $count < $size {
		return $triangle ?? (op(|@values),).Seq !! op(|@values);
	}
	if $triangle {
		return partial-results(SEQUENCE-PASSES-TAKE(gather {
			my \folded = fold-right(&op, $size, $triangle, @values);
		}));
	}
	fold-right(&op, $size, $triangle, @values)
}

# A fold from the right with an operator of `$size` operands: each call
# takes the values before the ones already folded and the result so far.
# The last call takes the values that are left, be they too few.
my sub fold-right(&op, $size, $triangle, @values) is raw {
	my $next = @values.elems - 1;
	my $accumulator := @values[$next];
	PRODUCE($accumulator) if $triangle;
	while $next > 0 {
		if $size == 2 {
			$next--;
			$accumulator := op(@values[$next], $accumulator);
		}
		else {
			my $from = $next < $size ?? 0 !! $next - $size + 1;
			my \operands = @values[$from ..^ $next].List;
			$next = $from;
			$accumulator := op(|operands, $accumulator);
		}
		PRODUCE($accumulator) if $triangle;
	}
	$accumulator
}

my sub reduce-chain(&op, $triangle, @values) {
	return reduce-endless(&op, $triangle, @values, 'chain') if @values.is-lazy;
	my $count = @values.elems;
	if $triangle {
		my @partials;
		@partials.push(True);
		my $index = 1;
		my $failed = False;
		my $failure = True;
		while $index < $count {
			if $failed {
				@partials.push($failure);
			}
			else {
				my $answer = compare-pair(&op, @values[$index - 1], @values[$index]);
				if !$answer {
					$failed = True;
					$failure = $answer;
				}
				@partials.push($answer);
			}
			$index++;
		}
		return @partials.Seq;
	}
	my $index = 1;
	while $index < $count {
		my $answer = compare-pair(&op, @values[$index - 1], @values[$index]);
		if !$answer {
			return $answer;
		}
		$index++;
	}
	True
}

# A comparison of two neighbouring operands of a chain, in the variables
# they came in, if any.
my sub compare-pair(&op, Mu \left, Mu \right) {
	op(left, right)
}

my sub reduce-list(&op, $triangle, @values, $plain) {
	return reduce-endless(&op, $triangle, @values, 'list', $plain) if @values.is-lazy;
	my $count = @values.elems;
	if $triangle {
		return partial-results(SEQUENCE-PASSES-TAKE(gather {
			my @operands;
			my $index = 0;
			while $index < $count {
				prefix-push(@operands, triangle-operand(&op, $index, @values[$index]));
				$index++;
			}
			my $length = 1;
			while $length <= $count {
				my @prefix;
				$index = 0;
				while $index < $length {
					prefix-push(@prefix, @operands[$index]);
					$index++;
				}
				my \partial = list-apply(&op, @prefix, $plain);
				last if triangle-ended(partial);
				PRODUCE(partial);
				$length++;
			}
			if $count == 0 {
				PRODUCE(op());
			}
		}));
	}
	list-apply(&op, @values, $plain)
}

# An operand of a triangle reduction of a list operator, as all the prefixes
# share it: one the operator works out is wrapped (see `Remembered`). The
# first operand is never delayed.
my sub triangle-operand(&op, $index, Mu \value) {
	return value if $index == 0 || value.WHAT === Junction;
	if thunk(value) || (chain-operator(&op) && value ~~ Callable) {
		return Remembered.new(operand => value);
	}
	value
}

# True for `andthen`, `notandthen` and `orelse`: they call the code among
# their operands.
my sub chain-operator(&op) {
	my $name = &op.name;
	$name eq 'infix:<andthen>' || $name eq 'infix:<notandthen>' || $name eq 'infix:<orelse>'
}

# Adds an operand to a prefix of a triangle reduction. `Nil` is bound, not
# assigned, so that it stays `Nil` (`[\orelse] Nil, Int`) instead of
# turning into `Any`.
my sub prefix-push(@prefix, Mu \value) {
	if value.WHAT === Nil {
		@prefix[@prefix.elems] := value;
	}
	else {
		@prefix.push(value);
	}
}

# The triangle of a list operator ends at the first prefix the operator
# answers with nothing (`Empty`): `[\andthen] Int, 1` is `((Int))`.
my sub triangle-ended(Mu \partial) {
	partial.WHAT === Slip && partial === Empty
}

# The operator applied to all the values at once; an operator that takes
# two at most (`min`, `max`) is folded from the left instead. With `$plain`
# the operator gets the values without the elements that hold them.
my sub list-apply(&op, @values, $plain) {
	my $count = &op.count;
	if $count ~~ Int && $count <= 2 && @values.elems > 2 {
		my $accumulator := @values[0];
		my $index = 1;
		while $index < @values.elems {
			$accumulator := apply-pair(&op, $accumulator, @values[$index]);
			$index++;
		}
		return $accumulator;
	}
	if $plain {
		return op(|@values.List);
	}
	op(|@values)
}

# What an operand of `andthen` and its relatives becomes when it is the
# turn of it: code is called with the previous result as its topic (code
# that takes no argument is called without), anything else is the value.
my sub chain-step(Mu $step, Mu $previous) {
	if $step.WHAT === Remembered {
		return $step.answer(-> Mu $operand { chain-step($operand, $previous) });
	}
	if $step ~~ Callable {
		my $arity = $step.count;
		if $arity ~~ Int && $arity == 0 {
			return $step();
		}
		return $step($previous);
	}
	$step
}

# The operands of a call of `andthen` and its relatives: a single list or
# hash is taken apart into its elements (a hash into its pairs), as a
# slurpy `+@` does; an empty `Slip` stays one operand, and so does a set,
# a bag or a mix.
my sub chain-operands(@given) {
	if @given.elems == 1 && !(@given[0] ~~ Slip) {
		my $only = @given[0];
		if $only ~~ Associative && !quanthash($only) {
			return $only.pairs.list;
		}
		if $only ~~ Positional {
			return $only.list;
		}
	}
	@given
}

# `a andthen b`: `b` when `a` is defined, else nothing (`Empty`); the last
# operand is the answer as it is. With no operands the answer is `True`; a
# list of one operand is the operands themselves. The operands and the
# results are bound, not assigned, so that a `Nil` stays `Nil`.
multi sub infix:<andthen>(**@given) {
	my @operands := chain-operands(@given);
	if @operands.elems == 0 {
		return True;
	}
	my $current := @operands[0];
	my $index = 1;
	while $index < @operands.elems {
		if !$current.defined {
			return Empty;
		}
		$current := chain-step(@operands[$index], $current);
		$index++;
	}
	$current
}

# Two operands are taken as they are, so that an empty `Slip` as the first
# one stays what the chain answers.
multi sub infix:<andthen>(Mu $a, Mu $b) {
	if !$a.defined {
		return Empty;
	}
	chain-step($b, $a)
}

multi sub infix:<orelse>(Mu $a, Mu $b) {
	if $a.defined {
		return $a;
	}
	chain-step($b, $a)
}

multi sub infix:<notandthen>(Mu $a, Mu $b) {
	if $a.defined {
		return Empty;
	}
	chain-step($b, $a)
}

# `a orelse b`: `a` when it is defined, else `b`. With no operands the
# answer is `Nil`.
multi sub infix:<orelse>(**@given) {
	my @operands := chain-operands(@given);
	if @operands.elems == 0 {
		return Nil;
	}
	my $current := @operands[0];
	my $index = 1;
	while $index < @operands.elems {
		if $current.defined {
			return $current;
		}
		$current := chain-step(@operands[$index], $current);
		$index++;
	}
	$current
}

# `a notandthen b`: `b` when `a` is not defined, else nothing.
multi sub infix:<notandthen>(**@given) {
	my @operands := chain-operands(@given);
	if @operands.elems == 0 {
		return True;
	}
	my $current := @operands[0];
	my $index = 1;
	while $index < @operands.elems {
		if $current.defined {
			return Empty;
		}
		$current := chain-step(@operands[$index], $current);
		$index++;
	}
	$current
}

# Calls the outer code of a composition with what the inner code gave: a
# list or a sequence is spread into arguments, except for code that takes
# exactly one argument, which gets it whole; a `Slip` is always spread.
my sub compose-call(&f, Mu $value) {
	if $value ~~ Slip {
		return f(|$value);
	}
	if $value ~~ Seq || $value ~~ Positional {
		my $count = &f.count;
		if $count ~~ Int && $count == 1 {
			return f($value);
		}
		return f(|$value.list);
	}
	f($value)
}

# `f o g`: the code that calls `g` with its arguments and `f` with what `g`
# gave, spread into arguments. The composition takes as many arguments as
# `g` does when `g` takes a fixed number, so that `.arity` and `.count` of
# the result tell it. `o` with no operand is the identity, with one it is
# that operand.
multi sub infix:<o>(&f, &g) {
	my $arity = &g.arity;
	my $count = &g.count;
	my $type = &f.of;
	if $arity ~~ Int && $count ~~ Int && $arity == $count {
		if $arity == 1 {
			return CODE-WITH-RETURN-TYPE(-> $a { compose-call(&f, g($a)) }, $type);
		}
		if $arity == 2 {
			return CODE-WITH-RETURN-TYPE(-> $a, $b { compose-call(&f, g($a, $b)) }, $type);
		}
		if $arity == 3 {
			return CODE-WITH-RETURN-TYPE(-> $a, $b, $c { compose-call(&f, g($a, $b, $c)) }, $type);
		}
	}
	CODE-WITH-RETURN-TYPE(-> |arguments { compose-call(&f, g(|arguments)) }, $type)
}

multi sub infix:<o>(&f) { &f }

multi sub infix:<o>() { -> $x { $x } }

# The iterator of `value xx count` for a value that is one value: it gives
# the value until the count runs out, and tells how many copies are left
# without making them, so that a count of any size costs nothing until it
# is read, and sinking the copies costs nothing at all. A count that does
# not fit 31 bits makes the sequence lazy, so that it is not read whole by
# mistake.
my class RepeatedValue does PredictiveIterator {
	has Mu $!value;
	has $!left;

	submethod BUILD(Mu :$value, :$left) {
		$!value := $value;
		$!left = $left;
	}

	method pull-one() {
		return IterationEnd unless $!left > 0;
		$!left--;
		$!value<>
	}

	method skip-one() {
		return 0 unless $!left > 0;
		$!left--;
		1
	}

	method skip-at-least(Int() $count) {
		if $count > $!left {
			$!left = 0;
			return 0;
		}
		$!left -= $count if $count > 0;
		1
	}

	method count-only() { $!left }

	method bool-only() { $!left > 0 }

	method sink-all() {
		$!left = 0;
		IterationEnd
	}

	method is-lazy() { $!left >= 2 ** 31 }
}

# The same without an end: it has no count to tell, and sinking it ends
# at once.
my class EndlessValue does Iterator {
	has Mu $!value;

	submethod BUILD(Mu :$value) {
		$!value := $value;
	}

	method pull-one() { $!value<> }

	method skip-one() { 1 }

	method skip-at-least(Int() $count) { 1 }

	method sink-all() { IterationEnd }

	method is-lazy() { True }
}

# `value xx count` for a left side that does not change: the sequence gives
# the value `count` times without making the copies first, so a huge count
# costs nothing until it is read. The count is read as for `REPEAT-THUNK`;
# `Inf` and `*` make the sequence endless, and it says so to `.is-lazy`.
# A `Slip` gives all its elements for each copy, and a `Seq` its values:
# such a left side is not one value, and its copies are made one by one.
sub REPEAT-VALUE(Mu $value, $count) {
	my $times = $count;
	if $count ~~ Positional {
		$times = $count.elems;
	}
	elsif $count ~~ Whatever {
		$times = Inf;
	}
	else {
		$times = $count.Numeric;
	}
	unless $value ~~ Slip || $value ~~ Seq {
		return Seq.new(EndlessValue.new(value => $value)) if $times == Inf;
		return Seq.new(RepeatedValue.new(value => $value, left => $times < 0 ?? 0 !! $times.Int));
	}
	if $times == Inf {
		return SEQUENCE-LAZY(SEQUENCE-PASSES-TAKE(gather {
			loop {
				PRODUCE($value);
			}
		}));
	}
	my $wanted = $times < 0 ?? 0 !! $times.Int;
	SEQUENCE-PASSES-TAKE(gather {
		my $made = 0;
		while $made < $wanted {
			PRODUCE($value);
			$made++;
		}
	})
}

# `code xx count`, for a left side that has to be worked out again for
# every copy: the generator makes the left side a block and calls this with
# it. The count is a whole number (a list counts its elements, a string is
# read as a number and a string that is not one fails), `Inf` and `*` make
# the sequence endless (and lazy), and a negative count makes it empty. A
# `Slip` the block gives is spread into the sequence.
sub REPEAT-THUNK($thunk, $count) {
	my $times = $count;
	if $count ~~ Positional {
		$times = $count.elems;
	}
	elsif $count ~~ Whatever {
		$times = Inf;
	}
	else {
		$times = $count.Numeric;
	}
	if $times == Inf {
		return SEQUENCE-LAZY(SEQUENCE-PASSES-TAKE(gather {
			loop {
				my $value = $thunk();
				if $value ~~ Slip {
					# An endless sequence has to give something for every
					# copy, or reading it would never end.
					if $value.list.elems == 0 {
						PRODUCE(Nil);
					}
					for $value.list -> $item {
						PRODUCE($item);
					}
				}
				else {
					PRODUCE($value ~~ Seq ?? $value.list !! $value);
				}
			}
		}));
	}
	my @copies;
	my $wanted = $times < 0 ?? 0 !! $times.Int;
	my $made = 0;
	while $made < $wanted {
		my $value = $thunk();
		if $value ~~ Slip {
			for $value.list -> $item {
				@copies.push($item);
			}
		}
		else {
			@copies.push($value ~~ Seq ?? $value.list !! $value);
		}
		$made++;
	}
	@copies.List.Seq
}

# `.roll(*)` of a range: values picked at random without end, each when it
# is asked for. The interpreter hands the range here; an empty one has
# nothing to pick from and gives an empty sequence.
sub ROLL-ENDLESS(\source) {
	return ().Seq if source.elems == 0;
	SEQUENCE-LAZY(SEQUENCE-PASSES-TAKE(gather {
		loop {
			PRODUCE(source.roll);
		}
	}))
}

# `reduce` and `produce`: the reduction an operator, or any code, asks for
# by the way it groups, with one answer or with every partial result.
sub reduce(&op, +@values) {
	@values.reduce(&op)
}

sub produce(&op, +@values) {
	@values.produce(&op)
}

my sub reduce-grouping(&op, $triangle, @values) is raw {
	my $grouping = ROUTINE-ASSOCIATIVITY(&op);
	if $grouping eq 'left' && !@values.is-lazy {
		return reduce-left(&op, $triangle, @values);
	}
	if $grouping eq 'right' {
		die X::Cannot::Lazy.new(action => '.elems') if @values.is-lazy;
		return reduce-right(&op, $triangle, @values);
	}
	if $grouping eq 'chain' {
		return @values.is-lazy && !$triangle
			?? chain-until-false(&op, @values)
			!! reduce-chain(&op, $triangle, @values);
	}
	my \given = $triangle ?? @values !! all-values(@values);
	$grouping eq 'list'
		?? reduce-list(&op, $triangle, given, combines-lists(&op))
		!! reduce-left(&op, $triangle, given)
}

# The values of a list that is read to its end: one that is only marked
# lazy is read now, one without an end is refused.
my sub all-values(\values) {
	values.is-lazy ?? values.eager !! values
}

# A chain over a list whose end is not known: read no further than the
# first false answer.
my sub chain-until-false(&op, @values) {
	my $index = 1;
	loop {
		my \value = @values[$index];
		return True if list-ended(@values, $index, value);
		my $answer = compare-pair(&op, @values[$index - 1], value);
		return $answer unless $answer;
		$index++;
	}
}

# `deepmap` and `duckmap`: the method of the value, which is not taken apart.
sub deepmap(&code, Mu \values) {
	values.deepmap(&code)
}

sub duckmap(&code, Mu \values) {
	values.duckmap(&code)
}

# What the code gives for the values of a list or a hash, in one of the same
# kind (a sequence, a range or a single value gives a list). The code runs
# in the loop here, so `next` leaves a value out and `last` ends this list,
# not the ones around it. A `Slip` the code gives joins the list; an empty
# one takes the key out of a hash. Values are bound, not assigned: `Nil`
# stays, and a list inside keeps the container that makes it one value.
#
# The loop here is not the one the phasers of the code were written for:
# every list gone into warns of them once, a hash only in `duckmap`.
my sub map-inside(&code, Mu \values, &mapped, $method) {
	my @results;
	my $hash = values.DEFINITE && !(values ~~ Pair) && (values ~~ Associative || quanthash(values));
	unless $hash && $method eq 'deepmap' {
		my \ignored = CODE-LOOP-PHASERS(&code);
		warn ".$method ignores {ignored.join(', ')} phaser(s)" if ignored.elems;
	}
	if $hash {
		my @keys;
		for values.keys -> $key {
			my \result = mapped(&code, values{$key});
			next if result.WHAT === Slip && result.elems == 0;
			@keys.push($key);
			@results[@results.elems] := result;
		}
		return hash-result(values, @keys, @results);
	}
	for values.DEFINITE ?? all-values(values.list) !! (values,) -> Mu \value {
		my \result = mapped(&code, value);
		if result.WHAT === Slip {
			@results.push(result);
		}
		else {
			@results[@results.elems] := result;
		}
	}
	# `.List` of the array itself would drop the containers.
	values ~~ Slip || values ~~ Array ?? hyper-result(values, @results) !! @results.Seq.List
}

# A value `deepmap` and `duckmap` can go into.
my sub has-inside(Mu \value) {
	value.WHAT !=== Junction && value.DEFINITE && value ~~ Iterable
}

my sub mapped-deep(&code, Mu \value) is raw {
	return map-inside(&code, value, &mapped-deep, 'deepmap').item if has-inside(value);
	code(value)<>
}

# The code is tried on the value as it is. When it does not take it, or
# dies, the values inside are tried; a value without any stays.
my sub mapped-duck(&code, Mu \value) is raw {
	CATCH {
		default {
			return has-inside(value) ?? map-inside(&code, value, &mapped-duck, 'duckmap').item !! value<>;
		}
	}
	code(value)<>
}

my sub check-single-parameter(Mu \code, $method) {
	die X::Multi::NoMatch.new unless code ~~ Callable;
	my $count = code.count;
	unless $count == 1 || $count == Inf {
		die ".$method only supports Callables with a single parameter, got $count";
	}
}

class RakuKit::Core::Any {
	# The values folded into one with the operator, from the side it groups
	# to. No values give what the operator gives without arguments, one
	# value what it gives for that value alone. The answer can be a
	# container the code gave.
	#
	# Here and below anything may be passed, so that what is no code is
	# refused as a call no signature takes.
	method reduce(Mu \op) is raw {
		die X::Multi::NoMatch.new unless op ~~ Callable;
		return Nil unless self.DEFINITE;
		# The fold reads by number: with several dimensions, the leaves.
		reduce-grouping(op, False, HAS-DIMENSIONS(self) ?? SHAPED-LEAVES(self) !! self.list)
	}

	# The same with every partial result, as a sequence.
	method produce(Mu \op) {
		die X::Multi::NoMatch.new unless op ~~ Callable;
		return Nil unless self.DEFINITE;
		reduce-grouping(op, True, HAS-DIMENSIONS(self) ?? SHAPED-LEAVES(self) !! self.list)
	}

	# What the code gives for every value inside, at any depth.
	method deepmap(Mu \code) {
		check-single-parameter(code, 'deepmap');
		map-inside(code, self, &mapped-deep, 'deepmap')
	}

	# What the code gives for the values it takes; the lists and hashes it
	# does not take are gone into, and anything else stays.
	method duckmap(Mu \code) {
		check-single-parameter(code, 'duckmap');
		map-inside(code, self, &mapped-duck, 'duckmap')
	}
}

# `values>>.name(arguments)`: the method called on every leaf of the
# values, where a list, an array, a sequence or a range is walked into and
# a hash is walked by its values. The result has the shape of the input: a
# list gives a list, an array an array (a typed one only when the results
# fit its type, else a list), a slip a slip, a hash a hash with the same
# keys. A method that asks about a list as a whole (`elems`,
# `sum`, `sort` ...) is called on the elements of the values themselves,
# without walking into them, and a list of any kind gives a list.
# Positional arguments up to three are passed on to the method (a call with
# the name in a string cannot spread a capture yet), and named ones with
# any number of them. A set, a bag or a mix is walked
# by its weights only as the operand itself; inside the values it is a leaf.
sub METAOP_HYPER_METHOD(\object, Str $name, |arguments) {
	if quanthash(object) {
		return hyper-weights(object, $name, |arguments);
	}
	unless hyper-walked(object) {
		# A match and a buffer are walked by what they list; any other value
		# is an operand of one element, which gives a list of one result.
		return METAOP_HYPER_METHOD(object.list, $name, |arguments)
			if object.DEFINITE && (object ~~ Match || object ~~ Blob);
		return (hyper-leaf(object, $name, |arguments),);
	}
	nodal-method($name)
		?? hyper-nodal(object, $name, |arguments)
		!! hyper-deep(object, $name, |arguments)
}

# Whether a hyper method call goes into the value: a list or a hash of any
# kind, but not the type object of one.
my sub hyper-walked(Mu \object) {
	object.DEFINITE
		&& (object ~~ List || object ~~ Associative || object ~~ Seq || object ~~ Range)
}

# A method that asks about a list as a whole, called on every element of
# the values, or on the values themselves when they are no list.
my sub hyper-nodal(Mu \object, Str $name, |arguments) {
	return hyper-leaf(object, $name, |arguments) unless object.DEFINITE;
	if object ~~ Associative {
		if object ~~ Map && !(object ~~ Hash) {
			my @pairs;
			for object.pairs -> $pair {
				@pairs.push(Pair.new($pair.key, hyper-leaf($pair.value, $name, |arguments)));
			}
			return Map.new(@pairs);
		}
		my %result;
		for object.pairs -> $pair {
			%result{$pair.key} = hyper-leaf($pair.value, $name, |arguments);
		}
		return %result;
	}
	if object ~~ List || object ~~ Seq || object ~~ Range {
		# Assigned, not pushed: a `Slip` the method gives (`».Slip`) is one
		# result and is not spread among the others.
		my @result;
		for object.list -> $item {
			@result[@result.elems] = hyper-leaf($item, $name, |arguments);
		}
		return @result.List;
	}
	hyper-leaf(object, $name, |arguments)
}

# A set, a bag or a mix: the method is called on the weight of every
# element (`True` in a set), and a container of the same kind keeps what
# it gives as weights, as far as its kind can hold them.
my sub hyper-weights(\object, Str $name, |arguments) {
	my @keys;
	my @values;
	for object.qh-plain-pairs -> $pair {
		@keys.push($pair.key);
		@values.push(hyper-leaf($pair.value, $name, |arguments));
	}
	hash-result(object, @keys, @values)
}

# Any other method, called on every leaf of the values. A set, a bag or a
# mix among the values is a leaf, and so is a pair: only the operand itself
# is walked by its value (`(a => 1, b => 2)».key` gives the keys).
my sub hyper-deep(Mu \object, Str $name, |arguments) {
	# The type object of a list has nothing inside but would list itself.
	if !object.DEFINITE || quanthash(object) {
		return hyper-leaf(object, $name, |arguments);
	}
	if object ~~ Associative {
		if object ~~ Map && !(object ~~ Hash) {
			my @pairs;
			for object.pairs -> $pair {
				@pairs.push(Pair.new($pair.key, hyper-inner($pair.value, $name, |arguments)));
			}
			return Map.new(@pairs);
		}
		my %result;
		for object.pairs -> $pair {
			%result{$pair.key} = hyper-inner($pair.value, $name, |arguments);
		}
		return %result;
	}
	if object ~~ List || object ~~ Seq || object ~~ Range {
		my @result;
		for object.list -> $item {
			@result.push(hyper-inner($item, $name, |arguments));
		}
		return hyper-result(object, @result);
	}
	hyper-leaf(object, $name, |arguments)
}

# A value inside the operand of `hyper-deep`.
my sub hyper-inner(Mu \object, Str $name, |arguments) {
	object ~~ Pair
		?? hyper-leaf(object, $name, |arguments)
		!! hyper-deep(object, $name, |arguments)
}

# The methods a list has that ask about it as a whole, or change it as a
# whole (those marked nodal): a hyper call of one of them stops at the
# elements of the values. The upper-case names are the subscript methods.
my sub nodal-method(Str $name) {
	' all antipairs any append Array ASSIGN-KEY AT-KEY AT-POS Bag BagHash batch BIND-KEY categorize classify combinations deepmap DELETE-KEY DELETE-POS duckmap elems end EXISTS-KEY EXISTS-POS first flat flatmap grep hash Hash head invert join keys kv list List map Map max min minmax Mix MixHash nodemap none one pairs pairup permutations pick pop prepend produce push reduce repeated reverse roll rotate rotor Seq serial Set SetHash shift slice Slip sort splice squish sum Supply tail tree unique unshift values '.contains(' ' ~ $name ~ ' ')
}

my sub hyper-leaf(Mu \object, Str $name, |arguments) {
	# Only the call of a value can spread named arguments of any name. A
	# method that is missing goes on to the calls below, which say so.
	if arguments.hash.elems {
		my $method = object.^find_method($name);
		return $method(object, |arguments) if $method.defined;
	}
	my $count = arguments.elems;
	if $count == 0 {
		return object."$name"();
	}
	if $count == 1 {
		return object."$name"(arguments[0]);
	}
	if $count == 2 {
		return object."$name"(arguments[0], arguments[1]);
	}
	object."$name"(arguments[0], arguments[1], arguments[2])
}
