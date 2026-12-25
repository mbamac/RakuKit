# Running `MAIN`: reading the command line into a capture, choosing the
# candidate, and the usage message.
#
# `RUN-MAIN` is what the interpreter calls after the mainline of a program
# that has a `&MAIN` and no `&RUN-MAIN` of its own. The names of the main
# scope of the program (its hooks `ARGS-TO-CAPTURE`, `GENERATE-USAGE` and
# `USAGE`, and its enum values) are asked for with `MAIN-SCOPE-LOOKUP`.
#
# Nothing here reads the state of the process until `RUN-MAIN` is called.

# Parameters.

# Whether the type or a constraint of a parameter takes `True`; an option
# none of whose parameters do takes its value from the next argument.
my sub accepts-true($parameter) {
	return False if $parameter.type.^name eq any(<int int8 int16 int32 int64 uint uint8 uint16 uint32 uint64 byte num num32 num64 str>);
	return True if $parameter.type.ACCEPTS(True);
	for $parameter.constraint_list -> $constraint {
		return True if try $constraint.ACCEPTS(True);
	}
	False
}

my sub is-subset($constraint) {
	!$constraint.defined && $constraint.HOW.^name.ends-with('SubsetHOW')
}

# Whether there is a condition to show: code, or a type named after `where`.
my sub has-where($parameter) {
	# The constraint found may be a type object, which is false itself.
	$parameter.constraint_list.grep({ $_.defined ?? $_ ~~ Code !! !is-subset($_) }).elems > 0
}

# The literal an anonymous parameter stands for, or `Nil`.
my sub literal-of($parameter) {
	return Nil unless $parameter.usage-name eq '';
	my @constraints = $parameter.constraint_list;
	return Nil unless @constraints.elems == 1 && @constraints[0].defined && !(@constraints[0] ~~ Code);
	@constraints[0]
}

# The name of the type as the usage message shows it: a subset is a type
# object among the constraints and goes by the last part of its own name,
# where any other type goes by all of it.
my sub type-name($parameter) {
	my @subsets = $parameter.constraint_list.grep({ is-subset($_) });
	@subsets.elems == 1 ?? @subsets[0].^name.split('::').tail !! $parameter.type.^name
}

my sub is-enumeration($type) {
	$type ~~ Enumeration && $type.^name ne 'Bool'
}

my sub enum-keys($type) {
	$type.WHO.keys.grep({ !$_.starts-with('&') }).sort.List
}

# Reading the arguments.

my sub dynamic-options() {
	my %options = (try %*SUB-MAIN-OPTS) // ();
	%options
}

# The options that need an argument, by every name they answer to.
my sub names-needing-argument(&main) {
	my %needing;
	for &main.candidates -> $candidate {
		for $candidate.signature.params -> $parameter {
			next unless $parameter.named;
			my @names = $parameter.named_names;
			next unless @names;
			next if accepts-true($parameter);
			%needing{$_} = True for @names;
		}
	}
	%needing
}

# The enum values an argument can name without the program seeing them: the
# built-in ones and those of the enums in the signatures of `MAIN`.
my sub enum-values(&main) {
	my %values =
		'True' => True, 'False' => False, 'Bool::True' => True, 'Bool::False' => False,
		'Less' => Less, 'Same' => Same, 'More' => More,
		'Order::Less' => Less, 'Order::Same' => Same, 'Order::More' => More,
		'NativeEndian' => NativeEndian, 'LittleEndian' => LittleEndian, 'BigEndian' => BigEndian,
		'Endian::NativeEndian' => NativeEndian, 'Endian::LittleEndian' => LittleEndian,
		'Endian::BigEndian' => BigEndian;
	for &main.candidates -> $candidate {
		for $candidate.signature.params -> $parameter {
			my $type = $parameter.type;
			next unless is-enumeration($type);
			for enum-keys($type) -> $key {
				%values{$key} = $type.WHO{$key};
				%values{$type.^name ~ '::' ~ $key} = $type.WHO{$key};
			}
		}
	}
	%values
}

# The enum value the program sees under the name an argument spells, or
# `Nil`. A name with a sigil is a variable or a routine, and a constant that
# holds an enum value goes by another name than the value: neither counts.
my sub visible-enum-value($scope, $text) {
	return Nil if $text eq '' || $text.substr(0, 1) eq '$' | '@' | '%' | '&';
	my $key = $text;
	my $value;
	with $text.rindex('::') -> $at {
		$key = $text.substr($at + 2);
		my $type = MAIN-SCOPE-LOOKUP($scope, $text.substr(0, $at));
		return Nil unless $type ~~ Enumeration && ($type.WHO{$key}:exists);
		$value = $type.WHO{$key};
	}
	else {
		$value = MAIN-SCOPE-LOOKUP($scope, $text);
	}
	$value ~~ Enumeration && $value.defined && $value.key eq $key ?? $value !! Nil
}

my sub coerced($value, $target) {
	return $value unless $value ~~ Allomorph;
	my $name = $target ~~ Str && $target.defined ?? $target !! $target.^name;
	given $name {
		when 'Numeric' { $value.Numeric }
		when 'Int' { $value.Int }
		when 'Rat' { $value.Rat }
		when 'Num' { $value.Num }
		when 'Complex' { $value.Complex }
		when 'Str' { $value.Str }
		default { die "Unsupported allomorph coercion: $name" }
	}
}

# Rewrites, in `@*ARGS` itself, the forms that two of the settings allow.
my sub rewrite-arguments(%options) {
	return unless %options<allow-no> || %options<numeric-suffix-as-value>;
	for ^@*ARGS.elems -> $i {
		my $argument = @*ARGS[$i].Str;
		last if $argument eq '--';
		if %options<allow-no> && $argument.starts-with('--no-') {
			@*ARGS[$i] = '--/' ~ $argument.substr(5);
		}
		elsif %options<numeric-suffix-as-value> && $argument ~~ /^ '-' <:L> \d+ $/ {
			@*ARGS[$i] = $argument.substr(0, 2) ~ '=' ~ $argument.substr(2);
		}
	}
}

# Reads the arguments. Gives the positional ones, the named ones, the names
# that were written more than once, and whether an option had no name.
my sub read-arguments(&main, @args, $scope) {
	my %options = dynamic-options();
	my %needing = names-needing-argument(&main);
	my %values = enum-values(&main);
	my @positional;
	my %named;
	my %repeated;
	my $nameless = False;

	my sub value-of($text) {
		# An enum of the program wins over a built-in one.
		my $seen = visible-enum-value($scope, $text);
		return $seen if $seen.defined;
		return %values{$text} if %values{$text}:exists;
		my $value = val($text);
		%options<coerce-allomorphs-to>:exists
			?? coerced($value, %options<coerce-allomorphs-to>)
			!! $value
	}

	my sub store($name, $value) {
		$nameless = True if $name eq '';
		if %repeated{$name} {
			%named{$name}.push($value);
		}
		elsif %named{$name}:exists {
			my @all;
			@all.push(%named{$name});
			@all.push($value);
			%named{$name} = @all;
			%repeated{$name} = True;
		}
		else {
			%named{$name} = $value;
		}
	}

	my $options-over = False;
	my $i = 0;
	while $i < @args.elems {
		my $argument = @args[$i++].Str;
		if $options-over {
			@positional.push(value-of($argument));
			next;
		}
		if $argument eq '--' {
			$options-over = True;
			next;
		}
		my $prefix = $argument.starts-with('--') ?? '--'
			!! $argument.chars > 1 && ($argument.starts-with('-') || $argument.starts-with(':'))
				?? $argument.substr(0, 1)
				!! '';
		if $prefix eq '' {
			@positional.push(value-of($argument));
			$options-over = True unless %options<named-anywhere>;
			next;
		}

		my $name = $argument.substr($prefix.chars);
		my $negated = $name.starts-with('/');
		$name = $name.substr(1) if $negated;
		my $text;
		with $name.index('=') -> $at {
			$text = $name.substr($at + 1);
			$name = $name.substr(0, $at);
		}

		if %options<bundling> && $prefix eq '-' && $name.chars > 1 {
			die "Can't combine bundling with explicit negation" if $negated;
			die "Can't combine bundling with explicit arguments" if $text.defined;
			store($_, True) for $name.comb;
			next;
		}

		if !$negated && %needing{$name} && !($text.defined && $text ne '') {
			$text = $i < @args.elems ?? @args[$i++].Str !! '';
		}
		if $text.defined {
			store($name, $negated ?? value-of($text) but False !! value-of($text));
		}
		else {
			store($name, !$negated);
		}
	}
	(@positional, %named, %repeated, $nameless)
}

my sub make-capture(@positional, %named) {
	Capture.new(list => @positional.List, hash => %named)
}

# Choosing the candidate.

# A native `int` or `str` parameter never takes a command line argument.
my sub takes-natively($candidate, $capture) {
	my $position = 0;
	for $candidate.signature.params -> $parameter {
		my $given = False;
		if $parameter.named {
			$given = so $parameter.named_names.first({ $capture.hash{$_}:exists });
		}
		elsif $parameter.positional {
			$given = $position++ < $capture.list.elems;
		}
		return True if $given && $parameter.type.^name eq 'int' | 'str';
	}
	False
}

my sub candidates-for(&main, $capture) {
	&main.cando($capture).grep({ !takes-natively($_, $capture) }).List
}

# Whether the parameters of the repeated options are all lists.
my sub takes-lists($candidate, %repeated) {
	for %repeated.keys -> $name {
		my $parameter = $candidate.signature.params.first({ .named && so .named_names.first($name) });
		return False unless $parameter.defined && $parameter.sigil eq '@';
	}
	True
}

# The capture to call with and the candidate chosen for it, or two `Nil`s.
# When nothing matches, options given once are tried as lists of one, as few
# of them at a time as will do.
my sub choose(&main, @positional, %named, %repeated) {
	my $capture = make-capture(@positional, %named);
	my @candidates = candidates-for(&main, $capture);
	if !@candidates {
		my @single = %named.keys.grep({ !(%named{$_} ~~ Positional) }).sort;
		SIZE:
		for 1 .. @single.elems -> $size {
			for @single.combinations($size) -> $wrapped {
				my %attempt;
				%attempt{.key} = .value for %named.pairs;
				for @($wrapped) -> $name {
					%attempt{$name} = (%named{$name},);
				}
				$capture = make-capture(@positional, %attempt);
				@candidates = candidates-for(&main, $capture);
				last SIZE if @candidates;
			}
		}
	}
	return (Nil, Nil) unless @candidates;
	my $chosen = %repeated
		?? @candidates.first({ takes-lists($_, %repeated) }) // @candidates[0]
		!! @candidates[0];
	($capture, $chosen)
}

# The usage message.

# The name of the program as it was run, shortened to the file name when a
# search of `PATH` would find that very file.
my sub program-name() {
	my $given = $*PROGRAM.Str;
	return "-e '...'" if $given eq '-e';
	my $file = $*PROGRAM.basename;
	my $directory = $*PROGRAM.absolute.IO.parent.Str;
	my @names = $file,;
	@names.push($file.substr(0, $file.rindex('.'))) if $file.ends-with('.raku');
	for @names -> $name {
		for (%*ENV<PATH> // '').split(':', :skip-empty) -> $entry {
			my $found = $entry.IO.add($name);
			next unless $found.f && $found.x;
			return $name if $found.parent.absolute eq $directory;
			last;
		}
	}
	$given
}

my sub literal-text($literal) {
	my $text = $literal.Str;
	return '<Str>' if $text eq '';
	return "'" ~ $text.subst("'", q|'"'"'|, :g) ~ "'" if $text.contains("'");
	return "'$text'" if $text.contains(' ') || $text.contains('"');
	$text
}

my sub positional-text($parameter) {
	my $literal = literal-of($parameter);
	my $text;
	if $literal.defined {
		$text = literal-text($literal);
	}
	elsif $parameter.usage-name ne '' {
		$text = '<' ~ $parameter.usage-name ~ '>';
	}
	elsif $parameter.slurpy {
		$text = '<Positional>';
	}
	else {
		$text = '<' ~ type-name($parameter) ~ (has-where($parameter) ?? ' where { ... }' !! '') ~ '>';
	}
	return "[$text ...]" if $parameter.slurpy;
	$parameter.optional ?? "[$text]" !! $text
}

my sub named-text($parameter) {
	my $flags = $parameter.named_names.reverse.map({ ($_.chars == 1 ?? '-' !! '--') ~ $_ }).join('|');
	return $flags ~ '=<Any> ...' if $parameter.sigil eq '@';
	my $type = $parameter.type;
	my $where = has-where($parameter) ?? ' where { ... }' !! '';
	my $name = type-name($parameter);
	return $flags if $name eq 'Bool' && $where eq '';
	if is-enumeration($type) {
		my $keys = enum-keys($type).join(' ');
		# A long list is cut, and then not closed.
		my $shown = $keys.chars > 50 ?? $keys.substr(0, 50) ~ '...' !! "$keys)";
		return "$flags=<$name> ($shown";
	}
	accepts-true($parameter)
		?? $flags ~ '[=' ~ $name ~ $where ~ ']'
		!! $flags ~ '=<' ~ $name ~ $where ~ '>'
}

# The text of a declarator comment, empty when there is none.
my sub documentation($thing) {
	return '' unless $thing.can('WHY');
	my $why = $thing.WHY;
	$why.defined ?? $why.Str !! ''
}

# The default of a described parameter, as the table shows it.
my sub default-text($parameter) {
	my $code = $parameter.default;
	return '' unless $code.defined;
	my $value = try $code();
	return '' unless $value.defined;
	my $text = $value ~~ Str && !($value ~~ Allomorph) ?? "'$value'" !! $value.Str;
	if $text.chars > 20 {
		$text = $value ~~ Int && !($value ~~ Allomorph)
			?? $text.substr(0, 9) ~ '…' ~ $text.substr($text.chars - 10)
			!! $text.substr(0, 19) ~ '…';
	}
	" [default: $text]"
}

# The candidates to show: when the first argument is the literal that some
# candidates begin with, those; all of them otherwise.
my sub candidates-shown(&main, $capture) {
	my @visible = &main.candidates.grep({ !$_.can('is-hidden-from-USAGE') });
	if $capture.list.elems {
		my $first = $capture.list[0];
		my @matching = @visible.grep(-> $candidate {
			my @parameters = $candidate.signature.params;
			my $literal = @parameters && @parameters[0].positional ?? literal-of(@parameters[0]) !! Nil;
			$literal.defined && $first ~~ $literal
		});
		return @matching if @matching;
	}
	@visible
}

my sub default-generate-usage(&main, |capture) {
	my @candidates = candidates-shown(&main, capture);
	return 'No usage information could be determined' unless @candidates;
	my %options = dynamic-options();
	my $program = program-name();
	my @lines;
	my @keys;
	my %descriptions;

	for @candidates -> $candidate {
		my @required;
		my @optional;
		my @positional;
		for $candidate.signature.params -> $parameter {
			my $key;
			if $parameter.capture {
				next;
			}
			elsif $parameter.named && $parameter.slurpy {
				next if $parameter.usage-name eq '';
				$key = '--<' ~ $parameter.usage-name ~ '>=...';
				@optional.push("[$key]");
			}
			elsif $parameter.named {
				$key = named-text($parameter);
				if $parameter.optional {
					@optional.push("[$key]");
				}
				else {
					@required.push($key);
				}
			}
			else {
				$key = positional-text($parameter);
				@positional.push($key);
			}
			my $description = documentation($parameter);
			if $description ne '' && !(%descriptions{$key}:exists) {
				@keys.push($key);
				%descriptions{$key} = $description ~ default-text($parameter);
			}
		}
		my @parts = $program,;
		if %options<named-anywhere> {
			@parts.append(@positional);
			@parts.append(@required);
			@parts.append(@optional);
		}
		else {
			@parts.append(@required);
			@parts.append(@optional);
			@parts.append(@positional);
		}
		my $description = documentation($candidate);
		@parts.push("-- $description") if $description ne '';
		@lines.push('  ' ~ @parts.join(' '));
	}

	my $usage = "Usage:\n" ~ @lines.join("\n");
	if @keys {
		my $width = @keys.map(*.chars).max + 4;
		$usage ~= "\n  ";
		for @keys -> $key {
			$usage ~= "\n    " ~ $key ~ ' ' x ($width - $key.chars) ~ %descriptions{$key};
		}
	}
	$usage
}

# Running.

# Reads `@args` as the arguments of `&main`; `$*MAIN-SCOPE` is the main
# scope of the program.
my sub default-args-to-capture(&main, @args) {
	my @read = read-arguments(&main, @args, $*MAIN-SCOPE);
	make-capture(@read[0], @read[1])
}

# The return value of `MAIN` is sunk here, and a command line that no
# candidate takes ends the program with the usage message. The call always
# passes `:in-as-argsfiles`, so it has to be taken; nothing here needs it.
sub RUN-MAIN(&main, $mainline, :$in-as-argsfiles, :$scope) is export {
	my $*MAIN-SCOPE = $scope;
	my &*ARGS-TO-CAPTURE = &default-args-to-capture;
	my &*GENERATE-USAGE = &default-generate-usage;
	my $args-to-capture = MAIN-SCOPE-LOOKUP($scope, '&ARGS-TO-CAPTURE');
	my $generate-usage = MAIN-SCOPE-LOOKUP($scope, '&GENERATE-USAGE');
	my $old-usage = MAIN-SCOPE-LOOKUP($scope, '&USAGE');

	rewrite-arguments(dynamic-options());

	my $capture;
	my $chosen;
	my $failed;
	my $usage;
	# The declaration below fetches once, before anything has asked.
	my $declared = False;
	# The text of `$*USAGE` describes every candidate, whatever the arguments.
	my $*USAGE := Proxy.new(
		FETCH => method () {
			$usage = default-generate-usage(&main, |\()) if $declared && !$usage.defined;
			$usage
		},
		STORE => method ($) {
			die "Cannot assign to \$*USAGE. Please create a `sub GENERATE-USAGE \{}` to generate custom usage message";
		});
	$declared = True;

	if $args-to-capture.defined {
		$failed = $args-to-capture(&main, @*ARGS);
		my @candidates = candidates-for(&main, $failed);
		if @candidates {
			$capture = $failed;
			$chosen = @candidates[0];
		}
	}
	else {
		my @read = read-arguments(&main, @*ARGS, $scope);
		my @positional := @read[0];
		my %named := @read[1];
		my %repeated := @read[2];
		$failed = make-capture(@positional, %named);
		unless @read[3] {
			my @found = choose(&main, @positional, %named, %repeated);
			$capture = @found[0];
			$chosen = @found[1];
		}
	}

	if $chosen.defined {
		$failed = $capture;
		# The dispatcher keeps the other candidates within reach of the one
		# it picks, so the choice goes by hand only where it differs.
		my @ordinary = &main.cando($capture);
		if $chosen === @ordinary[0] {
			sink main(|$capture);
		}
		else {
			sink $chosen(|$capture);
		}
		return;
	}

	my $help = so $failed.hash<help>;
	my $status = $help ?? 0 !! 2;
	my $handle = $help ?? $*OUT !! $*ERR;
	if $generate-usage.defined {
		$handle.print($generate-usage(&main, |$failed) ~ "\n");
	}
	elsif $old-usage.defined && !$args-to-capture.defined {
		$old-usage();
	}
	else {
		$handle.print(default-generate-usage(&main, |$failed) ~ "\n");
	}
	exit $status;
}
