# Priming: `.assuming` gives a routine with some of the arguments of another
# one already given, loaded when the interpreter starts.
#
# The routine given passes the arguments on: the primed positional ones in
# front, with a `*` among them standing for the next argument of the call,
# and the primed named ones ahead of those of the call, which win. What the
# signature of the original can refuse for certain (too many positional
# arguments, a name it does not take, a value of the wrong type) is refused
# at once; everything else is left to the call. Arguments are passed on with
# their containers.
#
# The signature of the routine given is not one the routine binds: it is made
# from the parameters of the original and their texts, when first asked for.

# What the routine given is called with to be asked for its signature; no
# program can name it.
my class PrimedAsk {}

# Whether the value is the `*` that leaves its place to the call.
my sub is-hole(Mu \value) {
	value.WHAT === Whatever && value.DEFINITE
}

# Whether the parameter takes one positional argument, and whether it takes
# whatever positional arguments are left.
my sub takes-one($parameter) {
	$parameter.positional && !$parameter.slurpy && !$parameter.capture
}
my sub takes-rest($parameter) {
	$parameter.capture || ($parameter.slurpy && !$parameter.named)
}

# Whether the text of a parameter names a type that another parameter gives
# (`::T`).
my sub is-generic($text, @names) {
	for @names -> $name {
		return True if $text.starts-with($name ~ ' ') || $text.starts-with($name ~ ':')
			|| $text.contains('[' ~ $name ~ ']');
	}
	False
}

# The signature of a primed routine: the parameters that are left, each with
# the text it is written with.
my class PrimedSignature {
	has $.params;
	has $.texts;
	has $.routine-name;
	# The code that was primed.
	has $.original;

	method arity() {
		$!params.grep({ takes-one($_) && !.optional }).elems
	}
	method count() {
		$!params.grep(&takes-rest) ?? Inf !! $!params.grep(&takes-one).elems
	}
	method returns() { Mu }
	method raku() {
		my @texts = $!texts.list;
		# The invocant has its own mark behind it.
		if @texts.elems > 1 && $!params[0].invocant {
			return ':(' ~ @texts[0] ~ ': ' ~ @texts[1..*].join(', ') ~ ')';
		}
		':(' ~ @texts.join(', ') ~ ')'
	}
	method gist() { self.raku }
	method Str() { self.raku }
}

# What a primed routine answers about itself.
role RakuKit::Core::Primed {
	method signature() { self.(PrimedAsk) }
	method arity() { self.(PrimedAsk).arity }
	method count() { self.(PrimedAsk).count }
	method name() { self.(PrimedAsk).routine-name }
	# What can be assigned to is what the original gives.
	method rw() { self.(PrimedAsk).original.rw }
}

# Whether the parameter takes the value, as far as its type tells. A type
# that cannot be asked about ends in an exception, which the caller takes as
# nothing known.
my sub primer-fits($parameter, Mu \value) {
	return True if value.WHAT === Junction;
	my $type := $parameter.type;
	my $name = $type.^name;
	if $parameter.sigil ne '$' && $parameter.sigil ne '\\' {
		# Elements that are coerced are made when the call binds them.
		return True if $name.contains('(');
		return so value ~~ $type;
	}
	if $parameter.coerce_type !=== Mu {
		return True if value ~~ $parameter.coerce_type;
		my $source = $name.substr($name.index('(') + 1, *-1);
		return so value ~~ ::($source);
	}
	# A native parameter takes the values of the type it is made of.
	return so value ~~ Int if $name.starts-with('int') || $name.starts-with('uint');
	return so value ~~ Num if $name.starts-with('num');
	return so value ~~ Str if $name eq 'str';
	my $modifier = $parameter.modifier;
	so value ~~ $type
		&& ($modifier ne ':D' || value.defined) && ($modifier ne ':U' || !value.defined)
}

# Refuses a primer of a type its parameter does not take. A parameter of a
# type that is given by the call is left to the call.
my sub check-primer($parameter, Mu \value, @generic) {
	return if $parameter.type_captures || is-generic($parameter.raku, @generic);
	my $fits = try primer-fits($parameter, value);
	return unless $fits === False;
	die X::TypeCheck::Binding::Parameter.new(
		got => value,
		expected => $parameter.type,
		symbol => $parameter.name,
		parameter => $parameter,
	);
}

# Refuses the primers that no call could put right.
my sub check-primers($parameters, \primers) {
	my @positional = $parameters.grep(&takes-one);
	my @generic = $parameters.map({ |.type_captures });
	# A `*` behind the last value asks for no parameter.
	my $given = primers.list.elems;
	$given-- while $given > 0 && is-hole(primers[$given - 1]);
	if $given > @positional.elems && !$parameters.grep(&takes-rest) {
		die "Too many positionals";
	}
	for ^($given min @positional.elems) -> $index {
		my \value = primers[$index];
		check-primer(@positional[$index], value, @generic) unless is-hole(value);
	}
	my %named = primers.hash;
	for %named.keys -> $name {
		my $parameter = $parameters.first({ .named && !.slurpy && .named_names.grep($name) });
		if $parameter.defined {
			check-primer($parameter, %named{$name}, @generic);
		}
		elsif !$parameters.grep({ .capture || ($_.slurpy && .named) }) {
			die "Unexpected $name";
		}
	}
}

# The text with the types that are known by now in place of their names.
my sub substituted($text, %captured) {
	my $result = $text;
	for %captured.keys -> $name {
		if $result.starts-with($name ~ ' ') || $result.starts-with($name ~ ':') {
			$result = %captured{$name} ~ $result.substr($name.chars);
		}
		$result = $result.subst('[' ~ $name ~ ']', '[' ~ %captured{$name} ~ ']', :g);
	}
	$result
}

# The text of a primed named parameter: optional, with the value given as its
# default in place of one it had.
my sub defaulted($parameter, $text, Mu \value) {
	my $result = $text;
	my $at = $result.index(' = ');
	$result = $result.substr(0, $at) if $at.defined;
	# The mark of a required parameter stands behind the name.
	my $mark = $result.index('!', $result.index($parameter.name) + $parameter.name.chars);
	$result = $result.substr(0, $mark) ~ $result.substr($mark + 1) if $mark.defined;
	# A list or a hash given to `@` or `%` is written without the mark of an
	# item.
	my $listed = $parameter.sigil eq '@' || $parameter.sigil eq '%';
	$result ~ ' = ' ~ ($listed ?? value<>.raku !! value.raku)
}

# The texts of the parameters as the signature of the code writes them: a
# parameter written without a type says `Mu` on its own in a block, which the
# whole signature leaves out.
my sub texts-of($code, $parameters) {
	my $whole = try $code.signature.raku;
	$parameters.map({
		my $text = .raku;
		$whole.defined && $text.starts-with('Mu ') && !$whole.contains($text)
			?? $text.substr(3)
			!! $text
	}).List
}

# The names under which a parameter that was primed can also be passed, by
# each of those given to `.assuming`.
my sub aliases-of($parameters, \primers) {
	my %aliases;
	for $parameters.list -> $parameter {
		# Only a named parameter that collects nothing has names.
		my @names = $parameter.named_names;
		next unless @names.elems > 1;
		for @names -> $name {
			%aliases{$name} = @names.List if primers.hash{$name}:exists;
		}
	}
	%aliases
}

# The primed named arguments without those the call passes under another of
# their names.
my sub unshadowed(\primed, \passed, %aliases) {
	my %kept;
	for primed.keys -> $name {
		next if %aliases{$name}:exists && %aliases{$name}.first({ passed{$_}:exists }).defined;
		%kept{$name} = primed{$name};
	}
	%kept
}

# What is left of the signature once the primers are given.
my sub primed-signature($parameters, $texts, \primers, $routine-name, $original) {
	my %captured;
	my @kept;
	my @kept-texts;
	my %named = primers.hash;
	my $given = primers.list.elems;
	my $reached = 0;
	for ^$parameters.elems -> $index {
		my $parameter = $parameters[$index];
		my $text = $texts[$index];
		if takes-one($parameter) && $reached < $given {
			my \value = primers[$reached];
			$reached++;
			if !is-hole(value) {
				for $parameter.type_captures -> $name {
					%captured{$name} = value.WHAT.^name;
				}
				next;
			}
		}
		$text = substituted($text, %captured);
		if $parameter.named && !$parameter.slurpy {
			my $name = $parameter.named_names.first({ %named{$_}:exists });
			$text = defaulted($parameter, $text, %named{$name}) if $name.defined;
		}
		@kept.push($parameter);
		@kept-texts.push($text);
	}
	PrimedSignature.new(
		params => @kept.List,
		texts => @kept-texts.List,
		routine-name => $routine-name,
		original => $original,
	)
}

# The arguments of a call of a routine primed with `*`: the primers with the
# places filled by the first arguments of the call, then the others. A `*`
# for which the call has nothing may be left out only behind the last value.
my sub filled(\primers, \passed) {
	my @arguments;
	my $taken = 0;
	my $given = passed.list.elems;
	my $unfilled = False;
	for ^primers.list.elems -> $index {
		if is-hole(primers[$index]) {
			if $taken < $given {
				@arguments.BIND-POS(@arguments.elems, passed[$taken]);
				$taken++;
			}
			else {
				$unfilled = True;
			}
		}
		else {
			die "Too few positionals passed" if $unfilled;
			@arguments.BIND-POS(@arguments.elems, primers[$index]);
		}
	}
	for $taken ..^ $given -> $index {
		@arguments.BIND-POS(@arguments.elems, passed[$index]);
	}
	@arguments
}

# The methods of code.
class RakuKit::Core::Code {
	# The code with the first arguments, positional and named, fixed: the
	# code it gives takes the rest.
	method assuming(|primers) {
		my $code = self;
		my $parameters;
		my $texts;
		if $code ~~ RakuKit::Core::Primed {
			my $signature = $code.signature;
			$parameters = $signature.params;
			$texts = $signature.texts;
		}
		else {
			$parameters = try $code.signature.params.List;
		}
		# Nothing is checked for code that cannot tell its parameters.
		check-primers($parameters, primers) if $parameters.defined;
		$parameters //= ();
		$texts //= texts-of($code, $parameters);
		my $routine-name = 'assumed.' ~ $code.name;
		my $holes = so primers.list.grep(&is-hole);
		my %aliases = aliases-of($parameters, primers);
		my $signature;
		my &primed = sub (|passed) is raw {
			if passed.list.elems == 1 && passed[0] =:= PrimedAsk {
				$signature //= primed-signature($parameters, $texts, primers, $routine-name, $code)
			}
			elsif $holes || %aliases {
				$code(|filled(primers, passed), |unshadowed(primers.hash, passed.hash, %aliases), |passed.hash)
			}
			else {
				$code(|primers, |passed)
			}
		}
		&primed does RakuKit::Core::Primed;
		&primed
	}
}
