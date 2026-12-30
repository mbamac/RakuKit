# Exception classes of the core, loaded when the interpreter starts.
#
# A class declared here under the name of a class the interpreter throws
# takes that name over: the interpreter goes on throwing under the name,
# and what a program catches is an instance of the class below, with the
# attributes the place that threw filled in by name.
#
# Rules for a class in this file:
#
# - `Exception` itself is not declared here. Every class names its parent,
#   and a parent stands above its children in the file.
# - An attribute the interpreter fills in is a public scalar attribute
#   named as the language names it (`$.source`), without a type
#   constraint and without a default that the missing value would need.
# - A class the interpreter throws declares no `message`: the text the
#   interpreter gave is what `message` answers. A class that programs
#   make with `.new` gets a `message` built from its attributes; one the
#   interpreter throws too may have it only when every place that throws
#   it fills in the attributes the text is made of, or when its `message`
#   asks for the text the interpreter gave first (`given-message`).
# - A role cannot have a parent yet, so the roles below carry only
#   attributes; every class that does one of them names `Exception`
#   as its parent itself.

# The text the interpreter gave an exception it threw; undefined for one a
# program made with `.new`, whose class then builds the text itself.
my sub given-message($exception) {
	my $given = $exception.Exception::message;
	$given.defined ?? $given !! Str
}

# A text broken at spaces into lines of at most 72 columns, as long messages
# are shown.
my sub wrapped($text) {
	my @lines;
	my $line = '';
	for $text.split(' ') -> $word {
		if $line.chars > 0 && $line.chars + 1 + $word.chars > 72 {
			@lines.push($line);
			$line = $word;
		}
		else {
			$line = $line.chars > 0 ?? $line ~ ' ' ~ $word !! $word;
		}
	}
	@lines.push($line);
	@lines.join("\n")
}

# Roles that group classes and give them common attributes.

role X::Comp {
	has $.pos;
	has $.filename;
	has $.line;
	has $.directive-filename;
	has $.column;
	has @.modules;
	has $.is-compile-time = False;
	has $.pre;
	has $.post;
	has @.highexpect;
}

role X::Syntax does X::Comp {
}

role X::MOP {
}

role X::Trait {
	has $.type;
	has $.subtype;
	has $.declaring;
}

role X::RoleApplier {
}

role X::RoleApplier::Method {
}

role X::Role::Attribute does X::RoleApplier {
}

role X::Control {
}

role X::Pod {
}

# An error the operating system reported, in its words.
role X::OS {
	has $.os-error;
	has $.error-code;
}

role X::IO does X::OS {
}

# A type that cannot be used the way it was asked to (`action`).
role X::BadType {
	has $.type;
}

# Numbers and strings.

class X::Str::Numeric is Exception {
	has $.source;
	has $.pos;
	has $.reason;
}

class X::Buf::AsStr is Exception {
	has $.object;
	has $.method;
}

class X::Numeric::DivideByZero is Exception {
	has $.using;
	has $.details;
	has $.numerator;
}

class X::Numeric::CannotConvert is Exception {
	has $.target;
	has $.reason;
	has $.source;
}

# A complex number where a real one is needed. Every place that throws it
# fills in the three attributes the text is made of.
class X::Numeric::Real is X::Numeric::CannotConvert {
	method message() {
		"Cannot convert $.source to {$.target.^name}: $.reason"
	}
}

class X::Numeric::Confused is Exception {
	has $.num;
	has $.base;
}

class X::Numeric::Overflow is Exception {
}

class X::Numeric::Underflow is Exception {
}

class X::Numeric::Uninitialized is Exception {
	has $.type;
	method message() {
		given-message(self) // "Use of uninitialized value of type {$.type.^name} in numeric context"
	}
}

class X::NoZeroArgMeaning is Exception {
	has $.name;
}

class X::OutOfRange is Exception {
	has $.what = "Argument";
	has $.got = "<unknown>";
	has $.range = "<unknown>";
	has $.comment;
	method message() {
		given-message(self)
			// "$.what out of range. Is: {$.got.gist}, should be in {$.range.gist}"
				~ ($.comment.defined ?? "; $.comment" !! "")
	}
}

# Type checks. The value refused may be `Nil`, which the attribute has to keep.

class X::TypeCheck is Exception {
	has $.operation;
	has $.got is default(Nil);
	has $.expected;
}

class X::TypeCheck::Assignment is X::TypeCheck {
	has $.desc;
	has $.symbol;
}

class X::TypeCheck::Binding is X::TypeCheck {
	has $.symbol;
}

class X::TypeCheck::Binding::Parameter is X::TypeCheck::Binding {
	has $.parameter;
	has $.constraint;
	has $.what;
	has $.omitted;
	method message() {
		my $given = given-message(self);
		return $given if $given.defined;
		my $check = $.what // ($.constraint ?? "Constraint type" !! "Type");
		my $text = "$check check failed in binding to parameter '$.symbol'; expected {$.expected.^name} but got {$.got.^name} ({$.got.raku})";
		$.omitted
			?? $text ~ "\n" ~ wrapped("The parameter is optional and was not passed an argument, so its implicit default value was checked against the constraint. Give the parameter a default value that satisfies the constraint, mark it as required, or make the constraint accept the implicit default.")
			!! $text
	}
}

# The value an attribute starts out with, written in its declaration, of a
# type the attribute does not take.
class X::TypeCheck::Attribute::Default is X::TypeCheck does X::Comp {
	has $.name;
}

# A value `splice` puts in that is not of the type of the elements.
class X::TypeCheck::Splice is X::TypeCheck does X::Comp {
	has $.action;
	method message() {
		given-message(self)
			// "Type check failed in $.action; expected {$.expected.^name} but got {$.got.^name} ({$.got.^name})"
	}
}

# What a routine gives back against the type after `-->`. The interpreter's
# text shows the value and, for a typed array, adds advice.
class X::TypeCheck::Return is X::TypeCheck {
	method message() {
		given-message(self)
			// "Type check failed for return value; expected {$.expected.^name} but got {$.got.^name} ({$.got.raku})"
	}
}

class X::TypeCheck::Argument is X::TypeCheck {
	has $.protoguilt;
	has @.arguments;
	has $.objname;
	has $.signature;
}

# A type check made while the program compiles, such as the value of a
# typed constant; `operation` names what was checked.
class X::Comp::TypeCheck is X::TypeCheck does X::Comp {
}

class X::Parameter::InvalidConcreteness is Exception {
	has $.expected;
	has $.got;
	has $.routine;
	has $.param;
	has $.should-be-concrete;
	has $.param-is-invocant;
	method message() {
		my $given = given-message(self);
		return $given if $given.defined;
		my $routine = $.routine || '<anon>';
		my $start = $.param-is-invocant
			?? "Invocant of method '$routine' must be"
			!! "Parameter '{$.param || '<anon>'}' of routine '$routine' must be";
		wrapped($.should-be-concrete
			?? "$start an object instance of type '$.expected', not a type object of type '$.got'. Did you forget a '.new'?"
			!! "$start a type object of type '$.expected', not an object instance of type '$.got'. Did you forget a 'multi'?")
	}
}

# A coercion to `target-type` of a value of `from-type`. The interpreter
# gives the message of the subclass it throws, so neither class declares
# one: a `message` here would be inherited in place of that text.
class X::Coerce is Exception {
	has $.target-type;
	has $.from-type;
}

# A coercion that cannot be made; `hint` tells why.
class X::Coerce::Impossible is X::Coerce {
	has $.hint;
}

# Assignment, binding, containers.

class X::Assignment::RO is Exception {
	has $.value;
	method typename() {
		$.value.^name
	}
	method message() {
		given-message(self)
			// "Cannot modify an immutable " ~ ($.value.defined
				?? "{$.value.^name} ({$.value.gist})"
				!! "'{$.value.^name}' type object")
	}
}

# An assignment to a readonly variable that is refused when the program is
# compiled.
class X::Assignment::RO::Comp is Exception does X::Comp {
	has $.variable;
	method message() {
		given-message(self) // "Cannot assign to readonly variable $.variable"
	}
}

class X::Immutable is Exception {
	has $.typename;
	has $.method;
	method message() {
		given-message(self) // "Cannot call '$.method' on an immutable '$.typename'"
	}
}

class X::Bind is Exception {
	has $.target;
	method message() {
		given-message(self) // ($.target.defined
			?? "Cannot bind to $.target"
			!! "Cannot use bind operator with this left-hand side")
	}
}

class X::Bind::Rebind is X::Bind {
	has $.is-type;
}

class X::Bind::NativeType is Exception does X::Comp {
	has $.name;
}

# Binding to a slice whose index is code or `*`; `type` is the type object
# of what was subscripted. Not a kind of `X::Bind`.
class X::Bind::Slice is Exception {
	has $.type;
	method message() {
		"Cannot bind to " ~ $.type.^name ~ " slice"
	}
}

class X::Bind::ZenSlice is X::Bind::Slice {
	method message() {
		"Cannot bind to " ~ $.type.^name ~ " zen slice"
	}
}

# `:delete` on an element that cannot be removed, as in a native array.
class X::Delete is Exception {
	has $.target;
	method message() {
		given-message(self) // ($.target.defined
			?? "Cannot delete from $.target"
			!! "Cannot delete from this left-hand side")
	}
}

# Arrays with a shape. `operation` is what was tried; the dimensions are
# counted in the shape of the array and in the subscript used.
class X::IllegalOnFixedDimensionArray is Exception {
	has $.operation;
	method message() {
		given-message(self) // "Cannot $.operation a fixed-dimension array"
	}
}

class X::NotEnoughDimensions is Exception {
	has $.operation;
	has $.got-dimensions;
	has $.needed-dimensions;
	method message() {
		given-message(self)
			// "Cannot $.operation a $.needed-dimensions dimension array with only $.got-dimensions dimensions"
	}
}

class X::TooManyDimensions is Exception {
	has $.operation;
	has $.got-dimensions;
	has $.needed-dimensions;
	method message() {
		given-message(self)
			// "Cannot $.operation a $.needed-dimensions dimension array with $.got-dimensions dimensions"
	}
}

# `dim` is the first size of a shape that is not above zero.
class X::IllegalDimensionInShape is Exception {
	has $.dim;
	method message() {
		given-message(self)
			// "Illegal dimension in shape: $.dim. All dimensions must be integers bigger than 0"
	}
}

# A value without structure assigned to an array of the shape `shape`.
class X::Assignment::ToShaped is Exception {
	has $.shape;
	method message() {
		given-message(self) // "Assignment to array with shape $.shape must provide structured data"
	}
}

class X::ArrayShapeMismatch is Exception {
	has $.action = "assign";
	has $.source-shape;
	has $.target-shape;
	method message() {
		given-message(self)
			// "Cannot assign an array of shape $.source-shape to an array of shape $.target-shape"
	}
}

class X::Assignment::ArrayShapeMismatch is X::ArrayShapeMismatch {
}

class X::Cannot::Capture is Exception {
	has $.what;
	method message() {
		"Cannot unpack or Capture `" ~ $.what.gist ~ "`.\n"
			~ "To create a Capture, add parentheses: \\(...)\n"
			~ "If unpacking in a signature, perhaps you needlessly used parentheses? -> (\$x) \{} vs. -> \$x \{}\n"
			~ "or missed `:` in signature unpacking? -> \&c:(Int) \{}"
	}
}

class X::Dynamic::NotFound is Exception {
	has $.name;
}

# A variable of a caller that is not dynamic, asked for through `CALLER::`.
class X::Caller::NotDynamic is Exception {
	has $.symbol;
	has $.package;
	has $.kind;
}

# A dynamic variable used in a scope before its declaration there.
class X::Dynamic::Postdeclaration is Exception does X::Comp {
	has $.symbol;
	method message() {
		given-message(self)
			// "Illegal post-declaration of dynamic variable '$.symbol'. Earlier access must\nbe written as 'CALLERS::<$.symbol>' if that's what you meant."
	}
}

# A dynamic variable named with a package.
class X::Dynamic::Package is Exception does X::Comp {
	has $.symbol;
	method message() {
		given-message(self)
			// "Dynamic variables cannot have package-like names (with '::'), so\n'$.symbol' is not allowed."
	}
}

# `temp` or `let` on a value without a container; `localizer` is the word.
class X::Localizer::NoContainer is Exception {
	has $.localizer;
	method message() {
		given-message(self) // "Can only use '$.localizer' on a container"
	}
}

# A hash initializer with a key and no value. `found` counts the places of
# the keys stored so far and the one value too many; `last` is that value,
# `Mu` when nobody said what it was.
class X::Hash::Store::OddNumber is Exception {
	has $.found;
	has Mu $.last = Mu;
	method message() {
		# Without `found` there is nothing to build the text from: the one
		# who threw it may have given a text of its own.
		unless $!found.defined {
			my $given = given-message(self);
			return $given if $given.defined;
		}
		# A copy in a variable, so that a list shows as one item.
		my Mu $last = $!last;
		my $shown = $!last.WHAT =:= Mu && !$!last.DEFINITE
			?? Str
			!! $!last.DEFINITE || $!last === Nil
				?? $last.raku
				!! "type object '" ~ $!last.^name ~ "'";
		my $text = "Odd number of elements found where hash initializer expected:";
		if $!found == 1 {
			$text ~ "\nOnly saw" ~ ($shown.defined ?? ": $shown" !! " 1 element")
		}
		else {
			$text ~ "\nFound $!found (implicit) elements"
				~ ($shown.defined ?? ":\nLast element seen: $shown" !! "")
		}
	}
}

class X::Pairup::OddNumber is Exception {
	method message() {
		"Odd number of elements found for .pairup()"
	}
}

# Code asked for a value gave one that cannot be used, as the mapper of
# `classify` may.
class X::Invalid::ComputedValue is Exception {
	has $.name;
	has $.method;
	has $.value;
	has $.reason;
	method message() {
		"$.name on $.method computed to $.value, which cannot be used because $.reason"
	}
}

class X::Cannot::Lazy is Exception {
	has $.action;
	has $.what;
	method message() {
		$.what
			?? "Cannot $.action a lazy list onto a $.what"
			!! "Cannot $.action a lazy list"
	}
}

# Thrown by `pop` and `shift` of an empty array, which fill in both
# attributes, and made by programs and the library with `.new`; the
# message is built from the attributes the same way either way.
class X::Cannot::Empty is Exception {
	has $.action;
	has $.what;
	method message() {
		"Cannot $.action from an empty $.what"
	}
}

# `.new` of a type that has no instances to make. The interpreter fills in
# the type, so the text can be made from it.
class X::Cannot::New is Exception {
	has $.class;
	method message() {
		"Cannot make a " ~ $.class.^name ~ " object using .new"
	}
}

# A name looked up while the program runs (`::("Name")`) that names
# nothing. The interpreter fills in the name.
class X::NoSuchSymbol is Exception {
	has $.symbol;
	method message() {
		"No such symbol '$.symbol'"
	}
}

# A sequence operator with values on its left that follow no rule it knows,
# and no code to make the next value.
class X::Sequence::Deduction is Exception {
	has $.from;
	method message() {
		$!from
			?? "Unable to deduce arithmetic or geometric sequence from: $!from\nDid you really mean '..'?"
			!! 'Unable to deduce sequence for some unfathomable reason'
	}
}

# A hyper operator whose sides have different numbers of elements, where
# neither side may be repeated to match the other.
class X::HyperOp::NonDWIM is Exception {
	has $.operator;
	has $.left-elems;
	has $.right-elems;
	has $.recursing;
	method message() {
		"Lists on either side of non-dwimmy hyperop of " ~ $.operator.name
			~ " are not of the same length" ~ ($.recursing ?? " while recursing" !! "")
			~ "\nleft: " ~ $.left-elems ~ " elements, right: " ~ $.right-elems ~ " elements"
	}
}

# A hyper operator with a side that has no end, where that side would have
# to be read to its end; `side` is `left`, `right` or `both`.
class X::HyperOp::Infinite is Exception {
	has $.operator;
	has $.side;
	method message() {
		$.side eq "both"
			?? "Lists on both sides of hyperop of " ~ $.operator.name ~ " are known to be infinite"
			!! "List on " ~ $.side ~ " side of hyperop of " ~ $.operator.name ~ " is known to be infinite"
	}
}

# Thrown by `..` for a value that cannot be the end of a range.
class X::Range::InvalidArg is Exception {
	has $.got;
	method message() {
		$.got.^name ~ " objects are not valid endpoints for Ranges"
	}
}

# An index that names no element at all (`Inf`, `NaN`); `aggregate` is
# the subscripted value. Made by programs with `.new`; the message is
# built from the attributes.
class X::Item is Exception {
	has $.aggregate;
	has $.index;
	method message() {
		"Cannot index " ~ $.aggregate.^name ~ " with " ~ $.index
	}
}

# A negative index where only indices from 0 are allowed; `type` is the
# subscripted value or its type. Made by programs with `.new`; the
# message is built from the attributes.
class X::Subscript::Negative is Exception {
	has $.index;
	has $.type;
	method message() {
		"Calculated index (" ~ $.index ~ ") is negative, but " ~ $.type.^name ~ " allows only 0-based indexing"
	}
}

# Thrown by a subscript given adverbs it does not know or cannot combine,
# and made by programs with `.new`. `unexpected` and `nogo` are lists of
# adverb names, `what` names the kind of subscript and `source` the text
# of the subscripted variable. The message is built from the attributes
# and wrapped at 72 columns.
class X::Adverb is Exception {
	has $.what;
	has $.source;
	has $.unexpected;
	has $.nogo;
	method message() {
		# Kept, not read: a sequence of names can be asked for its message
		# again.
		my @unexpected = $.unexpected.defined ?? $.unexpected.cache !! ();
		my @nogo = $.nogo.defined ?? $.nogo.cache !! ();
		my $text = '';
		if @unexpected.elems == 1 {
			$text = "Unexpected adverb '" ~ @unexpected[0] ~ "'";
		}
		elsif @unexpected.elems > 1 {
			$text = @unexpected.elems ~ " unexpected adverbs (" ~ @unexpected.map({ "'" ~ $_ ~ "'" }).join(', ') ~ ")";
		}
		if @nogo.elems > 0 {
			my $combination = "unsupported combination of adverbs (" ~ @nogo.map({ "'" ~ $_ ~ "'" }).join(', ') ~ ")";
			$text = $text.chars > 0 ?? $text ~ " and " ~ $combination !! $combination.tc;
		}
		$text ~= " passed to " ~ $.what ~ " on '" ~ $.source ~ "'.";
		wrapped($text)
	}
}

# Calls, methods, multi dispatch.

class X::Method::NotFound is Exception {
	has $.invocant;
	has $.method;
	has $.typename;
	has $.private;
	has $.addendum;
	has $.in-class-call;
	has $.containerized;
	method message() {
		given-message(self) // "No such method '$.method' for invocant of type '$.typename'"
	}
}

class X::Method::Duplicate is Exception does X::Comp {
	has $.method-type;
	has $.method;
	has $.typename;
}

class X::Method::Private::Permission is Exception does X::Comp {
	has $.method;
	has $.source-package;
	has $.calling-package;
}

class X::Method::Private::Unqualified is Exception does X::Comp {
	has $.method;
}

class X::Method::InvalidQualifier is Exception {
	has $.method;
	has $.invocant;
	has $.qualifier-type;
}

class X::Multi::NoMatch is Exception {
	has $.dispatcher;
	has $.capture;
	method message() {
		given-message(self) // "Cannot resolve the call; none of the signatures matches"
	}
}

class X::Multi::Ambiguous is Exception {
	has $.dispatcher;
	has @.ambiguous;
	has $.capture;
}

class X::NoDispatcher is Exception {
	has $.redispatcher;
	method message() {
		given-message(self) // "$.redispatcher is not in the dynamic scope of a dispatcher"
	}
}

# `unwrap` with something that is no handle of a wrapper still in place.
class X::Routine::Unwrap is Exception {
	method message() {
		given-message(self) // 'Cannot unwrap routine: invalid wrap handle'
	}
}

# Code that only says it is still to be written was run, or an exception
# without a text was asked for one.
class X::StubCode is Exception {
	has $.message;
	method message() {
		$!message // given-message(self) // 'Stub code executed'
	}
}

# Packages declared with `...` and never defined. The interpreter fills in
# their names as one text with spaces between them; `packages` lists them.
class X::Package::Stubbed is Exception does X::Comp {
	has $.packages;
	method packages() {
		$!packages ~~ Str ?? $!packages.words.List !! $!packages
	}
}

class X::Anon::Multi is Exception does X::Comp {
	has $.multiness;
	has $.routine-type = "routine";
	method message() {
		given-message(self) // "An anonymous $.routine-type may not take a $.multiness declarator"
	}
}

class X::NYI is Exception {
	has $.feature;
	has $.did-you-mean;
	has $.workaround;
	method message() {
		given-message(self) // "$.feature not yet implemented. Sorry."
	}
}

class X::Comp::NYI is X::NYI does X::Comp {
}

class X::Obsolete is Exception does X::Comp {
	has $.old;
	has $.replacement;
	has $.when = "in Raku";
}

# `illegal` is the word used where it means nothing, `enclosing` what
# it needs around it: `next` without a loop construct.
class X::ControlFlow is Exception {
	has $.illegal;
	has $.enclosing;
	has $.backtrace;
	# A trace given to the constructor is the place of the word; without
	# one the exception tells where it was thrown, as every other does.
	method backtrace() {
		$!backtrace || self.Exception::backtrace
	}
}

class X::ControlFlow::Return is X::ControlFlow {
	has $.out-of-dynamic-scope;
	method illegal() { 'return' }
	method enclosing() { 'Routine' }
}

class X::Phaser::Multiple is Exception does X::Comp {
	has $.block;
}

# Thrown when the leave actions of one scope throw more than one
# exception; `exceptions` lists them in the order they were thrown.
class X::PhaserExceptions is Exception {
	has @.exceptions;
}

# A `PRE` or `POST` whose condition came out false. `phaser` is the word,
# `condition` the source text of the condition as written after it.
class X::Phaser::PrePost is Exception {
	has $.phaser = 'PRE';
	has $.condition;
}

# Parameters.

class X::Parameter::AfterDefault is Exception does X::Syntax {
	has $.type;
	has $.modifier;
	has $.default;
}

class X::Parameter::Default is Exception does X::Comp {
	has $.how;
	has $.parameter;
}

class X::Parameter::InvalidType is Exception does X::Comp {
	has $.typename;
	has @.suggestions;
}

class X::Parameter::MultipleTypeConstraints is Exception does X::Comp {
	has $.parameter;
}

class X::Parameter::WrongOrder is Exception does X::Comp {
	has $.misplaced;
	has $.parameter;
	has $.after;
}

# A module or a package where the type of a parameter is expected; `type`
# is what was named.
class X::Parameter::BadType is Exception does X::Comp does X::BadType {
	method action() { 'qualify a parameter' }
}

# A `*@` or `*%` parameter with a type; `kind` is `positional` or `named`.
class X::Parameter::TypedSlurpy is Exception does X::Comp {
	has $.kind;
}

# A placeholder variable written in a signature; `type` is `positional` or
# `named`, `right` what to write instead.
class X::Parameter::Placeholder is Exception does X::Comp {
	has $.type;
	has $.parameter;
	has $.right;
}

# A parameter with a twigil that no parameter can have.
class X::Parameter::Twigil is Exception does X::Comp {
	has $.parameter;
	has $.twigil;
}

# Two named parameters that answer to the same name.
class X::Signature::NameClash is Exception does X::Comp {
	has $.name;
}

# A default value that the type of the variable or parameter rejects. The
# value may be `Nil`, which the attribute has to keep.
class X::Parameter::Default::TypeCheck is Exception does X::Comp {
	has $.what = "parameter";
	has $.got is default(Nil);
	has $.expected;
}

# An argument without a container, bound to a parameter that writes to it.
class X::Parameter::RW is Exception {
	has $.got;
	has $.symbol;
}

# Placeholder parameters where no signature can take them. The subclasses
# of `X::Placeholder::Block` name the kind of place.
class X::Signature::Placeholder is Exception does X::Comp {
	has $.placeholder;
}

class X::Placeholder::Block is Exception does X::Comp {
	has $.placeholder;
}

class X::Placeholder::Mainline is X::Placeholder::Block {
}

class X::Placeholder::Attribute is X::Placeholder::Block {
}

# A name used as it is in a block that later makes a placeholder of it;
# `decl` is the kind of the block, empty for a plain one.
class X::Placeholder::NonPlaceholder is Exception does X::Comp {
	has $.variable_name;
	has $.placeholder;
	has $.decl;
}

# Declarations, packages, roles.

class X::Undeclared is Exception does X::Comp {
	has $.what = "Variable";
	has $.symbol;
	has @.suggestions;
}

class X::Undeclared::Symbols is Exception does X::Comp {
	has %.post_types;
	has %.unk_types;
	has %.unk_routines;
	has %.routine_suggestion;
	has %.type_suggestion;
}

class X::Attribute::Undeclared is X::Undeclared {
	has $.package-kind;
	has $.package-name;
}

class X::Attribute::NoPackage is Exception does X::Comp {
	has $.name;
}

class X::Attribute::Required is Exception does X::MOP {
	has $.name;
	# The reason the program gave, or 1 where it gave none.
	has $.why;
	method message() {
		$.why ~~ Str && $.why
			?? "The attribute '$.name' is required because $.why,\nbut you did not provide a value for it."
			!! "The attribute '$.name' is required, but you did not provide a value for it."
	}
}

class X::Redeclaration is Exception does X::Comp {
	has $.symbol;
	has $.postfix = "";
	has $.what = "symbol";
}

class X::Redeclaration::Outer is Exception does X::Comp {
	has $.symbol;
}

class X::Declaration::OurScopeInRole is Exception does X::Comp {
	has $.declaration;
}

class X::Declaration::Scope is Exception does X::Comp {
	has $.scope;
	has $.declaration;
}

# `our multi` and the like.
class X::Declaration::Scope::Multi is X::Declaration::Scope {
	method message() {
		given-message(self) // "Cannot use '$.scope' with individual multi candidates. Please declare an {$.scope}-scoped proto instead"
	}
}

class X::Composition::NotComposable is Exception does X::Comp {
	has $.target-name;
	has $.composer;
}

class X::Mixin::NotComposable is Exception {
	has $.target;
	has $.rolish;
}

class X::Enum::NoValue is Exception {
	has Mu $.type;
	has Mu $.value;
}

class X::PoisonedAlias is Exception does X::Comp {
	has $.alias;
	has $.package-type = 'package';
	has $.package-name;
}

class X::Does::TypeObject is Exception {
	has $.type;
	has %.nameds;
}

class X::NotParametric is Exception {
	has $.type;
}

class X::Inheritance::SelfInherit is Exception does X::Comp {
	has $.name;
}

class X::Inheritance::UnknownParent is Exception {
	has $.child;
	has $.parent;
	has @.suggestions;
}

# A parent whose body the program has not given yet.
class X::Inheritance::NotComposed is Exception does X::MOP does X::Comp {
	has $.child-name;
	has $.parent-name;
}

# A type no class can have as a parent (`Int:D`, a subset); `parent` is the
# type itself.
class X::Inheritance::Unsupported is Exception does X::Comp {
	has $.child-typename;
	has $.parent;
}

class X::PseudoPackage::InDeclaration is Exception does X::Comp {
	has $.pseudo-package;
	has $.action;
}

class X::Anon::Augment is Exception does X::Comp {
	has $.package-kind;
}

class X::Augment::NoSuchType is Exception does X::Comp {
	has $.package-kind;
	has $.package;
}

class X::Syntax::Augment::WithoutMonkeyTyping is Exception does X::Syntax {
}

class X::Syntax::Augment::Adverb is Exception does X::Syntax {
}

# A role, a module and the like, which take nothing more once declared.
class X::Syntax::Augment::Illegal is Exception does X::Syntax {
	has $.package;
}

class X::Syntax::Type::Adverb is Exception does X::Syntax {
	has $.adverb;
}

class X::InvalidType is Exception does X::Comp {
	has $.typename;
	has @.suggestions;
}

class X::InvalidTypeSmiley is Exception does X::Comp {
	has $.name;
}

class X::Constructor::Positional is Exception {
	has $.type;
	method message() {
		"Default constructor for '" ~ $.type.^name ~ "' only takes named arguments"
	}
}

# `.new` of an enumeration (`Bool.new`). The interpreter throws it with
# `type` filled in and gives the text, wrapped, itself.
class X::Constructor::BadType is Exception does X::BadType {
	method action() { 'be instantiated' }
}

class X::Role::Unresolved is Exception does X::RoleApplier does X::RoleApplier::Method {
}

class X::Role::Unresolved::Multi is X::Role::Unresolved {
}

class X::Role::Unresolved::Method is X::Role::Unresolved {
}

# A `multi` a role only asks for, and the class does not give.
class X::Role::Unimplemented::Multi is Exception does X::RoleApplier does X::RoleApplier::Method {
	has $.method;
	has $.target;
}

class X::Role::Attribute::Exists is Exception does X::Role::Attribute {
	has $.attribute;
	has $.target;
}

class X::Role::Attribute::Conflicts is Exception does X::Role::Attribute {
	has $.from1;
	has $.from2;
	has $.attribute;
	has $.target;
}

class X::Role::Parametric::NoSuchCandidate is Exception {
	has $.role;
	has $.hint;
}

# A statement in the body of a role failed when the role was composed. The
# interpreter gives the message, which quotes the one of `exception`.
class X::Role::Instantiation is Exception {
	has $.role;
	has $.exception;
}

# What is wrong with the `EXPORTHOW` package of a module a program uses. The
# compiler throws all three where the `use` is, and gives the message.
class X::EXPORTHOW::InvalidDirective is Exception does X::Comp {
	has $.directive;
}

class X::EXPORTHOW::NothingToSupersede is Exception does X::Comp {
	has $.declarator;
}

class X::EXPORTHOW::Conflict is Exception does X::Comp {
	has $.directive;
	has $.declarator;
}

class X::Trait::Invalid is Exception does X::Trait {
	has $.name;
	has $.reason;
}

class X::Comp::Trait::Invalid is X::Trait::Invalid does X::Comp {
}

# A trait that a native variable cannot have; `native` is its type, when
# whoever throws knows it.
class X::Trait::NotOnNative is Exception does X::Trait {
	has $.native;
	method message() {
		given-message(self)
			// "Can't use trait '$.type $.subtype' on a native"
				~ ($.native.defined ?? " $.native." !! ".")
	}
}

class X::Comp::Trait::NotOnNative is X::Trait::NotOnNative does X::Comp {
}

class X::Trait::Unknown is Exception does X::Trait {
}

class X::Comp::Trait::Unknown is X::Trait::Unknown does X::Comp {
}

# A trait used on a declaration of a scope it does not apply to;
# `supported` names the scopes it does apply to.
class X::Trait::Scope is Exception does X::Trait {
	has $.scope;
	has $.supported;
}

class X::Comp::Trait::Scope is X::Trait::Scope does X::Comp {
}

# The arguments of a pragma: `name` is the pragma, the other attributes
# what was wrong with what the program wrote after it.
class X::Pragma::MustOneOf is Exception {
	has $.name;
	has $.alternatives;
}

class X::Pragma::CannotWhat is Exception {
	has $.what;
	has $.name;
}

class X::Pragma::UnknownArg is Exception {
	has $.name;
	has $.arg;
}

class X::Pragma::OnlyOne is Exception {
	has $.name;
}

class X::Language::Unsupported is Exception {
	has $.version;
}

class X::UnitScope::MustHaveUnit is Exception does X::Syntax {
	has $.what;
}

class X::UnitScope::Invalid is Exception does X::Syntax {
	has $.what;
	has $.where;
	has $.suggestion = 'Please use the block form.';
}

class X::UnitScope::TooLate is Exception does X::Syntax {
	has $.what;
}

# Compilation.

class X::Comp::Group is Exception {
	has $.panic;
	has @.sorrows;
	has @.worries;
}

class X::Comp::AdHoc is X::AdHoc does X::Comp {
}

# A type in front of a constant with `@` or `%`: the sigil already says
# what the value is.
class X::ParametricConstant is Exception {
}

class X::Comp::BeginTime is Exception does X::Comp {
	has $.use-case;
	has $.exception;
}

class X::Comp::FailGoal is Exception does X::Comp {
	has $.dba;
	has $.goal;
	has $.line-real;
	has $.filename-real;
}

class X::QuoteWords::Missing::Closer is Exception does X::Comp {
	has $.opener;
	has $.closer;
}

# `**` and `*` (or a second `**`) under one operator, as in `** + *`.
# The text needs no attribute, so the class may give it while the
# compiler throws it too.
class X::HyperWhatever::Multiple is Exception does X::Comp {
	method message() {
		'Multiple HyperWhatevers and Whatevers may not be used together'
	}
}

class X::Eval::NoSuchLang is Exception {
	has $.lang;
	method message() {
		"No compiler available for language '$.lang'"
	}
}

class X::SecurityPolicy is Exception {
}

class X::SecurityPolicy::Eval is X::SecurityPolicy {
	# The compiler throws this class with its message complete, broken
	# into lines as the language shows it; a `message` here would hide it.
	has $.payload = "EVAL is a very dangerous function!!!";
}

class X::Match::Bool is Exception {
	has $.type;
	method message() {
		"Cannot use Bool as Matcher with '" ~ $.type ~ "'.  Did you mean to use \$_ inside a block?"
	}
}

# Modules.

class X::CompUnit::UnsatisfiedDependency is Exception {
	has $.specification;
}

class X::Import::NoSuchTag is Exception {
	has $.source-package;
	has $.tag;
}

# Names asked for in `require Foo <&a>` that the module does not export.
class X::Import::MissingSymbols is Exception {
	has $.from;
	has @.missing;
}

class X::LibEmpty is Exception does X::Comp {
}

# Files, directories and processes.

class X::IO::DoesNotExist is Exception does X::IO {
	has $.path;
	has $.trying;
}

class X::IO::Directory is Exception does X::IO {
	has $.path;
	has $.trying;
	has $.use;
}

class X::IO::Chdir is Exception does X::IO {
	has $.path;
}

class X::IO::Unlink is Exception does X::IO {
	has $.path;
}

class X::IO::Mkdir is Exception does X::IO {
	has $.path;
	has $.mode;
}

class X::IO::Chmod is Exception does X::IO {
	has $.path;
	has $.mode;
}

class X::IO::Rmdir is Exception does X::IO {
	has $.path;
}

class X::IO::Closed is Exception does X::IO {
	has $.trying;
}

class X::Proc::Unsuccessful is Exception {
	has $.proc;
}

# The host of the program did not let it reach the system: `operation`
# names what the program tried, as it wrote it.
class X::RakuKit::Denied is Exception {
	has $.operation;
}

# Syntax errors.

class X::Syntax::Confused is Exception does X::Syntax {
	has $.reason = "Confused";
}

class X::Syntax::Malformed is Exception does X::Syntax {
	has $.what;
}

class X::Syntax::Malformed::Elsif is Exception does X::Syntax {
	has $.what = "else if";
}

class X::Syntax::Missing is Exception does X::Syntax {
	has $.what;
}

class X::Syntax::UnlessElse is Exception does X::Syntax {
	has $.keyword;
}

class X::Syntax::WithoutElse is Exception does X::Syntax {
	has $.keyword;
}

class X::Syntax::BlockGobbled is Exception does X::Syntax {
	has $.what = "";
}

class X::Syntax::KeywordAsFunction is Exception does X::Syntax {
	has $.word;
	has $.needparens;
}

class X::Syntax::NegatedPair is Exception does X::Syntax {
	has $.key;
}

class X::Syntax::Variable::Initializer is Exception does X::Syntax {
	has $.name = "<anon>";
}

class X::Syntax::Variable::Numeric is Exception does X::Syntax {
	has $.what = "variable";
}

# A declaration whose type demands a defined value, without one; `implicit`
# says where a `:D` the program did not write came from.
class X::Syntax::Variable::MissingInitializer is Exception does X::Syntax {
	has $.what;
	has $.type;
	has $.implicit;
	has $.maybe;
}

class X::Syntax::Term::MissingInitializer is Exception does X::Syntax {
}

class X::Syntax::Variable::Twigil is Exception does X::Syntax {
	has $.what = "variable";
	has $.name;
	has $.twigil;
	has $.scope;
	has $.additional = "";
}

# A type inside a list of variables that is declared with a type already.
class X::Syntax::Variable::ConflictingTypes is Exception does X::Comp {
	has $.outer;
	has $.inner;
}

class X::Syntax::Self::WithoutObject is Exception does X::Syntax {
}

class X::Syntax::NoSelf is Exception does X::Syntax {
	has $.variable;
}

# A method called on `self` where the object is not built yet, as `$.x`
# in the signature of `BUILD`.
class X::Syntax::VirtualCall is Exception does X::Syntax {
	has $.call;
}

# Arguments after a method that asks about the object itself, as in
# `$x.WHAT(1)`; `macro` is its name.
class X::Syntax::Argument::MOPMacro is Exception does X::Syntax {
	has $.macro;
}

# A variable of Perl that means nothing here; `identifier-name` is what
# follows the sigil of `$#`.
class X::Syntax::Perl5Var is Exception does X::Syntax {
	has $.name;
	has $.identifier-name;
}

class X::Syntax::Number::IllegalDecimal is Exception does X::Syntax {
}

class X::Syntax::Number::RadixOutOfRange is Exception does X::Syntax {
	has $.radix;
}

class X::Syntax::Number::LiteralType is X::TypeCheck::Assignment does X::Syntax {
	has $.varname;
	has $.vartype;
	has $.value;
	has $.valuetype;
	has $.suggestiontype;
	has $.native;
}

class X::Syntax::NonAssociative is Exception does X::Syntax {
	has $.left;
	has $.right;
}

class X::Syntax::NonListAssociative is X::Syntax::NonAssociative {
}

# The name of an operator being declared with fewer or more symbols than
# its category takes; `needs` is how many it takes.
class X::Syntax::AddCategorical::TooFewParts is Exception does X::Syntax {
	has $.category;
	has $.needs;
	method message() {
		given-message(self)
			// "Not enough symbols provided for categorical of type $.category; needs $.needs"
	}
}

class X::Syntax::AddCategorical::TooManyParts is Exception does X::Syntax {
	has $.category;
	has $.needs;
	method message() {
		given-message(self)
			// "Too many symbols provided for categorical of type $.category; needs only $.needs"
	}
}

# Names that cannot add to the language.

class X::Syntax::Extension::TooComplex is Exception does X::Syntax {
	has $.name;
	method message() {
		given-message(self) // "Colon pair value '$.name' too complex to use in name"
	}
}

class X::Syntax::Extension::Category is Exception does X::Syntax {
	has $.category;
	method message() {
		given-message(self) // "Cannot add tokens of category '$.category'"
	}
}

class X::Syntax::Extension::Null is Exception does X::Syntax {
	method message() {
		given-message(self) // "Null operator is not allowed"
	}
}

# An operator that the compiler handles itself; `hint` says what to do
# instead and may be empty.
class X::Syntax::Extension::SpecialForm is Exception does X::Syntax {
	has $.category;
	has $.opname;
	has $.hint;
	method message() {
		given-message(self)
			// "Cannot override $.category operator '$.opname', as it is a special form "
				~ "handled directly by the compiler"
				~ ($.hint ?? "\n$.hint" !! "")
	}
}

class X::Syntax::CannotMeta is Exception does X::Syntax {
	has $.meta;
	has $.operator;
	has $.reason;
	has $.dba;
}

class X::Syntax::ConditionalOperator::PrecedenceTooLoose is Exception does X::Syntax {
	has $.operator;
}

class X::Syntax::ConditionalOperator::SecondPartGobbled is Exception does X::Syntax {
}

class X::Syntax::ConditionalOperator::SecondPartInvalid is Exception does X::Syntax {
	has $.second-part;
}

class X::Syntax::DuplicatedPrefix is Exception does X::Syntax {
	has $.prefixes;
}

class X::Syntax::InfixInTermPosition is Exception does X::Syntax {
	has $.infix;
}

# Thrown by the parser for a colon pair after a term that calls nothing,
# and made by programs with `.new`. The parser fills in `what` with the
# term as written, so the message below says exactly what its text says.
class X::Syntax::Adverb is Exception does X::Syntax {
	has $.what;
	method message() {
		"You can't adverb " ~ $.what
	}
}

# Made by programs with `.new`, and thrown by the parser. The message is
# built from the attributes, so the parser fills them in to say exactly
# what its own text says.
class X::Syntax::Reserved is Exception does X::Syntax {
	has $.reserved;
	has $.instead = '';
	method message() {
		"The $.reserved is reserved$.instead"
	}
}

class X::Syntax::Signature::InvocantMarker is Exception does X::Syntax {
}

class X::Syntax::Signature::InvocantNotAllowed is Exception does X::Syntax {
}

class X::Syntax::Regex::InsignificantWhitespace is Exception does X::Syntax {
}

class X::Syntax::Regex::NonQuantifiable is Exception does X::Syntax {
}

class X::Syntax::Regex::NullRegex is Exception does X::Syntax {
}

class X::Syntax::Regex::SolitaryQuantifier is Exception does X::Syntax {
}

class X::Syntax::Regex::UnrecognizedMetachar is Exception does X::Syntax {
	has $.metachar;
}

class X::Syntax::Regex::Unspace is Exception does X::Syntax {
	has $.char;
}

class X::Syntax::Regex::Unterminated is Exception does X::Syntax {
}

class X::Syntax::Regex::SolitaryBacktrackControl is Exception does X::Syntax {
}

class X::Syntax::Regex::SpacesInBareRange is Exception does X::Syntax {
}

class X::Syntax::Regex::MalformedRange is Exception does X::Syntax {
}

class X::Syntax::Regex::QuantifierValue is Exception does X::Syntax {
	has $.inf;
	has $.non-numeric;
	has $.non-numeric-range;
	has $.empty-range;
}

class X::Syntax::Regex::UnrecognizedModifier is Exception does X::Syntax {
	has $.modifier;
}

class X::Syntax::Comment::Embedded is Exception does X::Syntax {
}

class X::Backslash::NonVariableDollar is Exception does X::Syntax {
}

class X::Backslash::UnrecognizedSequence is Exception does X::Syntax {
	has $.sequence;
	has $.suggestion;
}

# Warnings.

class X::Worry is Exception {
}

class X::Worry::P5 is X::Worry {
}

class X::Worry::P5::LeadingZero is X::Worry::P5 {
	has $.value;
	method message() {
		"Leading 0 has no meaning. If you meant to create an octal number, use '0o' prefix"
			~ "; like, '0o$.value'. If you meant to create a string, please add quotation marks."
	}
}

# A prefix `|` or `~` in front of the left end of a range applies to that end
# only. Under `use fatal` the warning is thrown, as a compile-time error, so
# it carries the place in the source like one. The parser gives the message.
class X::Worry::Precedence::Range is X::Worry does X::Comp {
	has $.action;
}
