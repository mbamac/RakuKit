# What a class of the program gets from the roles of numbers, loaded when
# the interpreter starts.
#
# `Numeric`, `Real` and `Rational` are types of the interpreter itself. When
# a class does one of them, the interpreter composes the role below that has
# its name after `RakuKit::`, and the class passes for the built-in type. The
# numbers of the core compose nothing: their methods are the interpreter's.
#
# A class says what number it stands for in one method, and everything here
# works through that one: `Numeric` for a class that does `Numeric`, `Bridge`
# (or `Num`) for one that does `Real`. The methods are written so that a
# method of the class, `multi` or not, takes the place of the one here.
#
# The roles of containers, code and iteration are done the same way; they
# are at the end of the unit.

# A number of any kind. The role gives no `Numeric`: it is what the class
# has to say. What only some numbers have (`log`, `Rat`, `Complex`) is asked
# of the object, and a class without it is told that it has no such method.
role RakuKit::Numeric {
	method Bool() { self.defined && self != 0 }
	method gist() { self.defined ?? self.Str !! self.Mu::gist }

	method succ() { self + 1 }
	method pred() { self - 1 }

	method exp($base) { $base ** self }
	method log2() { self.log / 2e0.log }
	method log10() { self.log / 10e0.log }
	method roots($count) { self.Complex.roots($count.Int) }
	method FatRat() { self.Rat.FatRat }

	# Whether the other value is the same number; a type object asks for the
	# type as every other one does.
	method ACCEPTS(Mu \other) {
		return self.Mu::ACCEPTS(other) unless self.defined;
		my \number = try other.Numeric;
		return False unless number.defined;
		(self.isNaN && number.isNaN) || number == self
	}
}

# A real number, computed with as the number of the core that `Bridge` gives.
role RakuKit::Real does RakuKit::Numeric {
	# As a number the object is itself: an operator that needs a number of
	# the core asks for the `Bridge` of it.
	method Numeric() {
		return self if self.defined;
		self.Mu::Numeric; # for the warning
		self.new
	}
	method Real() { self.defined ?? self !! self.Numeric }
	method conj() { self }

	# A class gives `Bridge` or `Num`, and the other one follows from it. In
	# a class that gives neither the two would call each other for ever.
	# `Bridge` therefore passes the object along, which a `Num` of the class
	# does not look at, and the `Num` below knows by it who asked. The object
	# and not a mark: a `Num` that hands its arguments on to another number
	# must not be taken for a circle.
	method Bridge() {
		die X::Numeric::Uninitialized.new(type => self) unless self.defined;
		self.Num(bridge-of => self)
	}
	method Num(Mu :$bridge-of) {
		if $bridge-of.defined && $bridge-of =:= self {
			die X::Method::NotFound.new(method => 'Bridge', typename => self.^name, invocant => self);
		}
		self.Bridge.Num
	}

	method Int() { self.Bridge.Int }
	method Rat($epsilon = 0.000001) { self.Bridge.Rat($epsilon) }
	method Complex() { self.Num.Complex }
	method Str() { self.defined ?? self.Bridge.Str !! self.Mu::Str }
	method Bool() { self.defined && self.Bridge != 0 }

	# One more or less is a number of the core and no object of the class,
	# which cannot be made from a number here.
	method succ() { self.Num + 1 }
	method pred() { self.Num - 1 }

	method abs() {
		my \value = self.Bridge;
		value < 0 ?? -value !! self
	}
	method sign() {
		my \value = self.Bridge;
		value > 0 ?? 1 !! value < 0 ?? -1 !! 0
	}
	# Never, whatever `Bridge` gives.
	method isNaN() { False }

	method floor() { self.Bridge.floor }
	method ceiling() { self.Bridge.ceiling }
	method truncate() { self.Bridge < 0 ?? self.ceiling !! self.floor }
	method round(|c) { self.Bridge.round(|c) }

	# These three have forms for numbers only: a type object fits none of
	# them, whatever its `Bridge` would give.
	method sqrt() { self.defined ?? self.Bridge.sqrt !! die X::Multi::NoMatch.new }
	method exp(|c) { self.defined ?? self.Bridge.exp(|c) !! die X::Multi::NoMatch.new }
	method log(|c) { self.defined ?? self.Bridge.log(|c) !! die X::Multi::NoMatch.new }

	method sin() { self.Bridge.sin }
	method cos() { self.Bridge.cos }
	method tan() { self.Bridge.tan }
	method sec() { self.Bridge.sec }
	method cosec() { self.Bridge.cosec }
	method cotan() { self.Bridge.cotan }
	method asin() { self.Bridge.asin }
	method acos() { self.Bridge.acos }
	method atan() { self.Bridge.atan }
	method asec() { self.Bridge.asec }
	method acosec() { self.Bridge.acosec }
	method acotan() { self.Bridge.acotan }
	method sinh() { self.Bridge.sinh }
	method cosh() { self.Bridge.cosh }
	method tanh() { self.Bridge.tanh }
	method sech() { self.Bridge.sech }
	method cosech() { self.Bridge.cosech }
	method cotanh() { self.Bridge.cotanh }
	method asinh() { self.Bridge.asinh }
	method acosh() { self.Bridge.acosh }
	method atanh() { self.Bridge.atanh }
	method asech() { self.Bridge.asech }
	method acosech() { self.Bridge.acosech }
	method acotanh() { self.Bridge.acotanh }
	method atan2(|c) { self.Bridge.atan2(|c) }

	method cis() { self.Bridge.cis }
	method unpolar(|c) { self.Bridge.unpolar(|c) }
	method rand() { self.Bridge.rand }
	method base(|c) { self.Bridge.base(|c) }
	method polymod(|c) { self.Bridge.polymod(|c) }
}

# One of the two numbers a fraction is made from, as the caller of `new` gave
# it. The types are arguments of the role, which a parameter cannot name yet.
my sub check-ratio-part(Mu \part, Mu \type, $name) {
	unless part ~~ type {
		die X::TypeCheck::Binding::Parameter.new(
			operation => 'binding', symbol => $name, got => part, expected => type);
	}
	unless part.defined {
		die X::Parameter::InvalidConcreteness.new(
			expected => type.^name, got => part.^name, routine => 'new', param => $name,
			should-be-concrete => True, param-is-invocant => False);
	}
}

# A part of a reduced fraction in the type the class asked for.
my sub ratio-part(\value, Mu \type) {
	type === Int ?? value !! type.new(value)
}

# A fraction in lowest terms with the sign in the numerator. Over zero the
# numerator is -1, 0 or 1. Operators compute with the `Rat` of the same
# value, so that they give what they give for a `Rat`.
role RakuKit::Rational[::NuT = Int, ::DeT = Int] does RakuKit::Real {
	has $.numerator;
	has $.denominator;

	method new($numerator = 0, $denominator = 1) {
		check-ratio-part($numerator, NuT, 'nu');
		check-ratio-part($denominator, DeT, 'de');
		self.CREATE.SET-RATIO($numerator, $denominator)
	}

	# Fills in a new object and gives it back; no part of the language.
	method SET-RATIO($numerator, $denominator) {
		if $denominator == 0 {
			$!numerator = ratio-part($numerator.sign, NuT);
			$!denominator = ratio-part(0, DeT);
		}
		else {
			my $divisor = $numerator gcd $denominator;
			$divisor = -$divisor if $denominator < 0;
			$!numerator = ratio-part($numerator div $divisor, NuT);
			$!denominator = ratio-part($denominator div $divisor, DeT);
		}
		self
	}

	method nude() { ($!numerator, $!denominator) }
	method norm() { self }
	method narrow() { $!denominator == 1 ?? $!numerator !! self }

	method Numeric() {
		return Rat.new($!numerator, $!denominator) if self.defined;
		self.Mu::Numeric; # for the warning
		self.new.Numeric
	}
	method Real() { self.Numeric }
	method Num() { self.Numeric.Num }
	method Int() { self.Numeric.Int }
	method Bool() { self.defined && $!numerator != 0 }

	# All its digits: a `Rat` of the same value may show fewer.
	method Str() {
		self.defined ?? FatRat.new($!numerator, $!denominator).Str !! self.Mu::Str
	}
	method raku() {
		self.defined ?? "{self.^name}.new($!numerator, $!denominator)" !! self.Mu::raku
	}
	method WHICH() {
		self.defined ?? ValueObjAt.new("{self.^name}|$!numerator/$!denominator") !! self.Mu::WHICH
	}

	method succ() { self.CREATE.SET-RATIO($!numerator + $!denominator, $!denominator) }
	method pred() { self.CREATE.SET-RATIO($!numerator - $!denominator, $!denominator) }

	# Unary minus gives a `Num`, unlike the operators of two numbers. This is
	# where an operator asks an object how to compute; of two that can tell
	# only the left one is asked, so a length of time on the right is given
	# its turn from here.
	method ARITHMETIC($operator, Mu \other, $reversed) {
		return -self.Num if $operator eq 'neg';
		return Nil if $reversed || !other.^can('ARITHMETIC');
		other.ARITHMETIC($operator, self, True)
	}
	method abs() { $!numerator < 0 ?? -self.Num !! self }
	method sign() { $!numerator.sign }
	method isNaN() { $!numerator == 0 && $!denominator == 0 }
	method is-prime() { $!denominator == 1 && $!numerator.is-prime }

	method floor() { self.Numeric.floor }
	method ceiling() { self.Numeric.ceiling }
	method truncate() { self.Numeric.truncate }
	method round(|c) { self.Numeric.round(|c) }
	method base(|c) { self.Numeric.base(|c) }
	method base-repeating(|c) { self.Numeric.base-repeating(|c) }
	method polymod(|c) { self.Numeric.polymod(|c) }
}

# What a class gets from `Positional`, `Associative` and `Callable`: the
# types of what it holds or returns, as the arguments of the role say them.
# Indexing and calling are left to the class, so these bring nothing else.
# A class that does two of these roles gets `of` from both and has to say
# which it means.
role RakuKit::Positional[::T = Mu] {
	method of() { T }
}

role RakuKit::Associative[::TValue = Mu, ::TKey = Str(Any)] {
	method of() { TValue }
	method keyof() { TKey }
}

role RakuKit::Callable[::T = Mu] {
	method of() { T }
	method returns() { T }
}

# Gives no method: `iterator` is the one of `Any` until the class writes its
# own. The role is here so that a class lists `Iterable` among its roles.
role RakuKit::Iterable {
}
