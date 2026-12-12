# Routines behind the reduction operators, the definedness chains and the
# repetition operator, loaded when the interpreter starts.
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

# Reduction of an operator that groups to the left: `[-] 10, 3, 2` is
# `(10 - 3) - 2`. The triangle form (`[\-]`) gives every partial result.
sub METAOP_REDUCE_LEFT(&op, $triangle = False) {
	-> +@values { reduce-left(&op, $triangle, @values) }
}

# Reduction of an operator that groups to the right: `[**] 2, 3, 2` is
# `2 ** (3 ** 2)`. The triangle form gives the partial results in the order
# they are worked out, from the right.
sub METAOP_REDUCE_RIGHT(&op, $triangle = False) {
	-> +@values { reduce-right(&op, $triangle, @values) }
}

# Reduction of a comparison: `[<] 1, 2, 3` is true when every neighbouring
# pair is. The result is the first false answer, else `True`.
sub METAOP_REDUCE_CHAIN(&op, $triangle = False) {
	-> +@values { reduce-chain(&op, $triangle, @values) }
}

# Reduction of an operator that takes any number of operands at once:
# `[(|)] <a b>, <c>` is `(|)(<a b>, <c>)`. The triangle form applies the
# operator to every prefix of the values.
sub METAOP_REDUCE_LIST(&op, $triangle = False) {
	-> +@values { reduce-list(&op, $triangle, @values) }
}

# The same for the operators of the list infix level (`Z`, `X`, `...`).
sub METAOP_REDUCE_LISTINFIX(&op, $triangle = False) {
	-> +@values { reduce-list(&op, $triangle, @values) }
}

# The negation of a comparison, as in `[!==]` and `!eqv`: a comparison of
# fewer than two values is true.
sub METAOP_NEGATE(&op) {
	-> **@operands { @operands.elems > 1 ?? !op(|@operands) !! True }
}

# The operator applied to two values. The values come in as parameters, so
# a result that keeps them (a pair, a list) holds the values and not the
# variables of the fold.
my sub apply-pair(&op, $left, $right) {
	op($left, $right)
}

my sub reduce-left(&op, $triangle, @values) {
	my $count = @values.elems;
	if $triangle {
		my @partials;
		if $count > 0 {
			my $accumulator = @values[0];
			@partials.push($accumulator);
			my $index = 1;
			while $index < $count {
				$accumulator = apply-pair(&op, $accumulator, @values[$index]);
				@partials.push($accumulator);
				$index++;
			}
		}
		return @partials.Seq;
	}
	if $count == 0 {
		return op();
	}
	if $count == 1 {
		return op(@values[0]);
	}
	my $accumulator = @values[0];
	my $index = 1;
	while $index < $count {
		$accumulator = apply-pair(&op, $accumulator, @values[$index]);
		$index++;
	}
	$accumulator
}

my sub reduce-right(&op, $triangle, @values) {
	my $count = @values.elems;
	if $triangle {
		my @partials;
		if $count > 0 {
			my $accumulator = @values[$count - 1];
			@partials.push($accumulator);
			my $index = $count - 2;
			while $index >= 0 {
				$accumulator = apply-pair(&op, @values[$index], $accumulator);
				@partials.push($accumulator);
				$index--;
			}
		}
		return @partials.Seq;
	}
	if $count == 0 {
		return op();
	}
	if $count == 1 {
		return op(@values[0]);
	}
	my $accumulator = @values[$count - 1];
	my $index = $count - 2;
	while $index >= 0 {
		$accumulator = apply-pair(&op, @values[$index], $accumulator);
		$index--;
	}
	$accumulator
}

my sub reduce-chain(&op, $triangle, @values) {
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
				my $answer = apply-pair(&op, @values[$index - 1], @values[$index]);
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
		my $answer = apply-pair(&op, @values[$index - 1], @values[$index]);
		if !$answer {
			return $answer;
		}
		$index++;
	}
	True
}

my sub reduce-list(&op, $triangle, @values) {
	my $count = @values.elems;
	if $triangle {
		my @partials;
		my $length = 1;
		while $length <= $count {
			my @prefix;
			my $index = 0;
			while $index < $length {
				@prefix.push(@values[$index]);
				$index++;
			}
			@partials.push(list-apply(&op, @prefix));
			$length++;
		}
		if $count == 0 {
			@partials.push(op());
		}
		return @partials.Seq;
	}
	list-apply(&op, @values)
}

# The operator applied to all the values at once; an operator that takes
# two at most (`min`, `max`) is folded from the left instead.
my sub list-apply(&op, @values) {
	my $count = &op.count;
	if $count ~~ Int && $count <= 2 && @values.elems > 2 {
		my $accumulator = @values[0];
		my $index = 1;
		while $index < @values.elems {
			$accumulator = apply-pair(&op, $accumulator, @values[$index]);
			$index++;
		}
		return $accumulator;
	}
	op(|@values)
}

# What an operand of `andthen` and its relatives becomes when it is the
# turn of it: code is called with the previous result as its topic (code
# that takes no argument is called without), anything else is the value.
my sub chain-step($step, $previous) {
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
# slurpy `+@` does; an empty `Slip` stays one operand.
my sub chain-operands(@given) {
	if @given.elems == 1 && !(@given[0] ~~ Slip) {
		my $only = @given[0];
		if $only ~~ Associative {
			return $only.pairs.list;
		}
		if $only ~~ Positional {
			return $only.list;
		}
	}
	@given
}

# `a andthen b`: `b` when `a` is defined, else `a`. With no operands the
# answer is `True`; a list of one operand is the operands themselves.
multi sub infix:<andthen>(**@given) {
	my @operands = chain-operands(@given);
	if @operands.elems == 0 {
		return True;
	}
	my $current = @operands[0];
	my $index = 1;
	while $index < @operands.elems {
		if !$current.defined {
			return $current;
		}
		$current = chain-step(@operands[$index], $current);
		$index++;
	}
	$current
}

# Two operands are taken as they are, so that an empty `Slip` as the first
# one stays what the chain answers.
multi sub infix:<andthen>(Mu $a, Mu $b) {
	if !$a.defined {
		return $a;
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

# `a orelse b`: `a` when it is defined, else `b`.
multi sub infix:<orelse>(**@given) {
	my @operands = chain-operands(@given);
	if @operands.elems == 0 {
		return Any;
	}
	my $current = @operands[0];
	my $index = 1;
	while $index < @operands.elems {
		if $current.defined {
			return $current;
		}
		$current = chain-step(@operands[$index], $current);
		$index++;
	}
	$current
}

# `a notandthen b`: `b` when `a` is not defined, else nothing.
multi sub infix:<notandthen>(**@given) {
	my @operands = chain-operands(@given);
	if @operands.elems == 0 {
		return True;
	}
	my $current = @operands[0];
	my $index = 1;
	while $index < @operands.elems {
		if $current.defined {
			return Empty;
		}
		$current = chain-step(@operands[$index], $current);
		$index++;
	}
	$current
}

# Calls the outer code of a composition with what the inner code gave: a
# list or a sequence is spread into arguments, except for code that takes
# exactly one argument, which gets it whole; a `Slip` is always spread.
my sub compose-call(&f, $value) {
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

# `value xx count` for a left side that does not change: the sequence gives
# the value `count` times without making the copies first, so a huge count
# costs nothing until it is read. The count is read as for `REPEAT-THUNK`;
# `Inf` and `*` make the sequence endless. A sequence made here by
# `gather` does not answer `.is-lazy` with true.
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
	if $times == Inf {
		return gather {
			loop {
				take $value;
			}
		};
	}
	my $wanted = $times < 0 ?? 0 !! $times.Int;
	gather {
		my $made = 0;
		while $made < $wanted {
			take $value;
			$made++;
		}
	}
}

# `code xx count`, for a left side that has to be worked out again for
# every copy: the generator makes the left side a block and calls this with
# it. The count is a whole number (a list counts its elements, a string is
# read as a number and a string that is not one fails), `Inf` and `*` make
# the sequence endless, and a negative count makes it empty. A `Slip` the
# block gives is spread into the sequence.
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
		return gather {
			loop {
				my $value = $thunk();
				if $value ~~ Slip {
					# An endless sequence has to give something for every
					# copy, or reading it would never end.
					if $value.list.elems == 0 {
						take Nil;
					}
					for $value.list -> $item {
						take $item;
					}
				}
				else {
					take $value ~~ Seq ?? $value.list !! $value;
				}
			}
		};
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

# The methods of code.
class RakuKit::Core::Code {
	# The code with the first arguments, positional and named, fixed: the
	# code it gives takes the rest.
	method assuming(|first) {
		my $code = self;
		-> |rest { $code(|first, |rest) }
	}
}

# `values>>.name(arguments)`: the method called on every leaf of the
# values, where a list, an array, a sequence or a range is walked into and
# a hash is walked by its values. The result has the shape of the input: a
# list gives a list, an array an array, a hash a hash with the same keys.
# The methods that ask about a whole list (`elems`, `keys`, `sort` ...) are
# called on the lists inside the values and not on what they hold.
# Positional arguments up to three are passed on to the method (the call
# of a method cannot spread a capture yet).
sub METAOP_HYPER_METHOD(\object, Str $name, |arguments) {
	if object ~~ Associative {
		my %result;
		for object.pairs -> $pair {
			%result{$pair.key} = hyper-step($pair.value, $name, |arguments);
		}
		return %result;
	}
	if object ~~ Array {
		my @result;
		for object.list -> $item {
			@result.push(hyper-step($item, $name, |arguments));
		}
		return @result;
	}
	if object ~~ List || object ~~ Seq || object ~~ Range {
		my @result;
		for object.list -> $item {
			@result.push(hyper-step($item, $name, |arguments));
		}
		return @result.List;
	}
	hyper-leaf(object, $name, |arguments)
}

# One value inside the values: a list asked a question about lists is
# asked it whole, anything else is walked as usual.
my sub hyper-step(\item, Str $name, |arguments) {
	my $whole = $name eq 'elems' || $name eq 'end' || $name eq 'keys' || $name eq 'values' || $name eq 'kv'
		|| $name eq 'pairs' || $name eq 'antipairs' || $name eq 'list' || $name eq 'flat' || $name eq 'sort'
		|| $name eq 'reverse';
	if $whole && (item ~~ Positional || item ~~ Associative || item ~~ Seq || item ~~ Range) {
		return hyper-leaf(item, $name, |arguments);
	}
	METAOP_HYPER_METHOD(item, $name, |arguments)
}

my sub hyper-leaf(\object, Str $name, |arguments) {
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
