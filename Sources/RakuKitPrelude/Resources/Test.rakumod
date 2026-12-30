# The test module. It prints TAP on the standard output and the diagnostics
# of a failure on the standard error; inside the scope of a `todo`, and for
# the informative lines of a subtest, the diagnostics go to the standard
# output, so that a TAP consumer can attach them to the test.
#
# The routines marked `is export` are what a program that says `use Test`
# gets; the others are private. Every routine that reports a result is
# marked `test-assertion`: the place printed after a failure is the call of
# the outermost such routine, found by `callframe-of-assertion`.
#
# The module is loaded once per interpreter, and its state outlives a
# program. Its `END` block runs at the end of every program that used it
# and sets the state back, so that the next program starts with no plan,
# no tests and no failures.

unit module Test;

# Thrown by `plan :skip-all` inside a subtest to leave its code.
my class SubtestsSkipped is Exception {
}

# Every variable below has the value it starts with set again by
# `reset-state`; a new one goes there too.
my $planned = 0;
my $no_plan = 1;
my $run = 0;
my $failed = 0;
my $done = 0;
# The tests up to this number are in the scope of a `todo`, and the text
# its lines end with.
my $todo_upto = 0;
my $todo_reason = '';
# Subtest state: the text in front of every line, the nesting depth, the
# `todo` reason of the enclosing test, the number of failures that do not
# count because the subtest is inside a `todo`, and what kind of code the
# subtest runs (`plan :skip-all` needs a routine to leave).
my $indents = '';
my $subtest_level = 0;
my $subtest_todo_reason = '';
my $pseudo_fails = 0;
my $subtest_kind = '';
# The states of the enclosing subtests.
my @saved;
# Set when the program has to end with a fixed exit status.
my $forced = 0;
# The environment variable that makes the first failure fatal; read at the
# first test.
my $env_read = False;
my $die_on_fail = False;
my $die_var = 'PERL6';
# The context `throws-like` evaluates a string in, when `fails-like` is
# the one that was called from the program.
my $throws_context;
# The operators `cmp-ok` finds by name, and the names that are another
# spelling of one of them; tables that are the same for every program, so
# they are not set back.
my %operators;
my %spellings;

# Sets the state back to what a program finds before its first test.
sub reset-state() {
	$planned = 0;
	$no_plan = 1;
	$run = 0;
	$failed = 0;
	$done = 0;
	$todo_upto = 0;
	$todo_reason = '';
	$indents = '';
	$subtest_level = 0;
	$subtest_todo_reason = '';
	$pseudo_fails = 0;
	$subtest_kind = '';
	@saved = ();
	$forced = 0;
	$env_read = False;
	$die_on_fail = False;
	$die_var = 'PERL6';
	$throws_context = Any;
}

sub load-environment() {
	$env_read = True;
	my $value;
	try {
		$value = %*ENV<RAKU_TEST_DIE_ON_FAIL> // %*ENV<PERL6_TEST_DIE_ON_FAIL>;
		$die_var = %*ENV<RAKU_TEST_DIE_ON_FAIL> ?? 'RAKU' !! 'PERL6';
	}
	$die_on_fail = ?$value;
}

sub die-on-fail-enabled() {
	if !$env_read {
		load-environment();
	}
	$die_on_fail;
}

# Writes one diagnostic message, every line of it marked as a comment.
# `$mode` 0 is a message about a test: on the standard output before the
# first test, inside the scope of a `todo` and inside a subtest that is
# inside one, otherwise on the standard error. 1 is a message of the
# program itself, always on the standard error. 2 is an informative line,
# always on the standard output.
sub emit-diag($message, $mode = 0) {
	my $text = ($indents ~ '# ' ~ $message).split("\n").join("\n" ~ $indents ~ '# ');
	my $to_stdout = $mode == 2;
	if $mode == 0 {
		if $subtest_todo_reason || $run <= $todo_upto {
			$to_stdout = True;
		}
	}
	if $to_stdout {
		say($text);
	}
	else {
		note($text);
	}
}

# The text of a value in the form that shows its white space; a value
# without such a form shows as its text.
sub raku-text(Mu $value) {
	my $text = '';
	try {
		$text = $value.raku;
	}
	if $text eq '' {
		$text = $value.Str;
	}
	$text;
}

# The message of an exception, or its text when it has no message.
sub exception-text($error) {
	my $text = '';
	try {
		$text = $error.message;
	}
	if $text eq '' {
		try {
			$text = $error.Str;
		}
	}
	$text;
}

# The form `.raku` has for a value as a routine parameter holds it: `.raku`
# itself marks a list or a hash held in a scalar with `$`. A junction is
# shown as it is.
sub deep-raku(Mu $value) {
	$value.raku;
}

# The distance of a number from zero. A complex number has no order, so it
# is asked itself; anything else is compared, which takes a text or a type
# object for the number it stands for.
sub abs-of($number) {
	return $number.abs if $number ~~ Complex;
	$number < 0 ?? -$number !! $number;
}

# Reports one test. `$prefix` goes before the description without being
# escaped. The condition is taken as `Mu`, so that a junction is one test
# whose truth is that of the junction, not a test for every value in it.
sub proclaim(Mu $condition, $desc, $prefix) is hidden-from-backtrace {
	my $cond = ?$condition;
	$run = $run + 1;
	my $tap = $indents;
	if !$cond {
		$tap = $tap ~ 'not ';
		if $run > $todo_upto {
			$failed = $failed + 1;
		}
		if $subtest_todo_reason {
			$pseudo_fails = $pseudo_fails + 1;
		}
	}
	# A `#` in the description would hide a following `# TODO`, and a new
	# line would end the test line.
	my $text = '';
	if $desc {
		$text = $desc.Str.split('#').join(' \\#').split("\n").join("\n" ~ $indents ~ '# ');
	}
	$tap = $tap ~ 'ok ' ~ $run ~ ' - ' ~ $prefix ~ $text;
	if $todo_reason && $run <= $todo_upto {
		$tap = $tap ~ $todo_reason;
	}
	elsif !$cond && $subtest_todo_reason {
		$tap = $tap ~ $subtest_todo_reason;
	}
	say($tap);
	if !$cond {
		my $frame = callframe-of-assertion();
		my $place = '<unknown>';
		if $frame.defined {
			$place = $frame.file() ~ ' line ' ~ $frame.line();
		}
		if $text {
			emit-diag("Failed test '" ~ $text ~ "'\nat " ~ $place);
		}
		else {
			emit-diag('Failed test at ' ~ $place);
		}
	}
	# With the fatal-failure variable set, the scope of a `todo` is closed
	# by the routine that decides about the failure.
	if $todo_upto == $run && !die-on-fail-enabled() {
		$todo_reason = '';
	}
	$cond;
}

# Ends the program after a failure when the environment asks for it. A
# failure inside a subtest or a `todo` does not end it.
sub stop-suite() {
	if !$todo_reason && !$subtest_level {
		emit-diag('Test failed. Stopping test suite, because the ' ~ $die_var ~ "_TEST_DIE_ON_FAIL\nenvironmental variable is set to a true value.");
		$forced = 255;
		exit(255);
	}
	if $todo_upto == $run {
		$todo_reason = '';
	}
}

# The last step of every test routine: stops the suite after a failure when
# the environment says so, and passes the result on.
sub finish($ok) {
	if !$ok && die-on-fail-enabled() {
		stop-suite();
	}
	$ok;
}

# Whether `is` sees two values as the same when one of them is exactly of
# type `Mu`, which neither `eq` nor `===` takes: an exact `Mu` matches
# only another exact `Mu`. Answers `Nil` when neither is, so that the
# caller compares them its own way.
sub same-as-mu(Mu $got, Mu $expected) {
	if $expected.WHAT === Mu {
		return $got.WHAT === Mu;
	}
	if $got.WHAT === Mu {
		return False;
	}
	Nil;
}

# The comparison of `is`, called by the candidates of `is`.
sub check-is(Mu $got, Mu $expected, $desc) {
	my $ok;
	my $mu = same-as-mu($got, $expected);
	if $expected.defined() {
		if $got.defined() {
			my $test = $mu.defined ?? $mu !! $got eq $expected;
			$ok = proclaim($test, $desc, '');
			if !$test {
				# When only the white space differs, show it.
				my $same = False;
				try {
					$same = $got.Str.words.join('') eq $expected.Str.words.join('');
				}
				if $same {
					emit-diag('expected: ' ~ raku-text($expected) ~ "\n     got: " ~ raku-text($got));
				}
				else {
					# A value without a text form, such as a buffer, shows in
					# its `.raku` form.
					my $text = '';
					my $stringy = False;
					try {
						$text = "expected: '" ~ $expected.Str ~ "'\n     got: '" ~ $got.Str ~ "'";
						$stringy = True;
					}
					if !$stringy {
						$text = 'expected: ' ~ raku-text($expected) ~ "\n     got: " ~ raku-text($got);
					}
					emit-diag($text);
				}
			}
		}
		else {
			$ok = proclaim(False, $desc, '');
			emit-diag("expected: '" ~ $expected ~ "'\n     got: (" ~ $got.WHAT.raku() ~ ')');
		}
	}
	else {
		if $got.defined() {
			$ok = proclaim(False, $desc, '');
			emit-diag('expected: (' ~ $expected.WHAT.raku() ~ ")\n     got: '" ~ $got ~ "'");
		}
		else {
			my $test = $mu.defined ?? $mu !! $got === $expected;
			$ok = proclaim($test, $desc, '');
			if !$test {
				emit-diag('expected: (' ~ $expected.WHAT.raku() ~ ")\n     got: (" ~ $got.WHAT.raku() ~ ')');
			}
		}
	}
	finish($ok);
}

# Fills the table of the operators `cmp-ok` accepts by name.
sub load-operators() {
	%operators{'=='} = -> $a, $b { $a == $b };
	%operators{'!='} = -> $a, $b { $a != $b };
	%operators{'<'} = -> $a, $b { $a < $b };
	%operators{'>'} = -> $a, $b { $a > $b };
	%operators{'<='} = -> $a, $b { $a <= $b };
	%operators{'>='} = -> $a, $b { $a >= $b };
	%operators{'eq'} = -> $a, $b { $a eq $b };
	%operators{'ne'} = -> $a, $b { $a ne $b };
	%operators{'lt'} = -> $a, $b { $a lt $b };
	%operators{'gt'} = -> $a, $b { $a gt $b };
	%operators{'le'} = -> $a, $b { $a le $b };
	%operators{'ge'} = -> $a, $b { $a ge $b };
	%operators{'~~'} = -> $a, $b { $a ~~ $b };
	%operators{'!~~'} = -> $a, $b { $a !~~ $b };
	%operators{'==='} = -> $a, $b { $a === $b };
	%operators{'eqv'} = -> $a, $b { $a eqv $b };
	# The routine compares identity; only the infix form rejects values
	# that are not in containers.
	%operators{'=:='} = &infix:<=:=>;
	%operators{'+'} = -> $a, $b { $a + $b };
	%operators{'-'} = -> $a, $b { $a - $b };
	%operators{'*'} = -> $a, $b { $a * $b };
	%operators{'/'} = -> $a, $b { $a / $b };
	%operators{'~'} = -> $a, $b { $a ~ $b };
	%operators{'%'} = -> $a, $b { $a % $b };
	%operators{'**'} = -> $a, $b { $a ** $b };
	%operators{'div'} = -> $a, $b { $a div $b };
	%operators{'mod'} = -> $a, $b { $a mod $b };
	# The others are their own routines, whose names are `infix:<…>` or
	# `infix:«…»`. The set operators without an ASCII form stand for the
	# negated ones.
	for &[<=>], &[cmp], &[leg], &[before], &[after], &[=~=],
		&[%%], &[gcd], &[lcm], &[min], &[max], &[minmax], &[x], &[xx],
		&[+&], &[+|], &[+^], &[+<], &[+>], &[~&], &[~|], &[~^], &[?&], &[?|], &[?^],
		&[&], &[|], &[^], &[&&], &[||], &[^^], &[//], &[and], &[or], &[xor],
		&[andthen], &[notandthen], &[orelse],
		&[=>], &[,], &[..], &[^..], &[..^], &[^..^], &[...], &[Z], &[X], &[o],
		&[(elem)], &[∉], &[(cont)], &[∌], &[(<=)], &[⊈], &[(>=)], &[⊉],
		&[(<)], &[⊄], &[(>)], &[⊅], &[(==)], &[≢],
		&[(&)], &[(|)], &[(-)], &[(^)], &[(.)], &[(+)] -> $routine {
		%operators{$routine.name.substr(7, *-1)} = $routine;
	}
	%spellings =
		'≠' => '!=', '≤' => '<=', '≥' => '>=', '≅' => '=~=',
		'−' => '-', '×' => '*', '÷' => '/', '…' => '...', '∘' => 'o',
		'∈' => '(elem)', '∋' => '(cont)', '⊆' => '(<=)', '⊇' => '(>=)',
		'⊂' => '(<)', '⊃' => '(>)', '≡' => '(==)',
		'∩' => '(&)', '∪' => '(|)', '∖' => '(-)', '⊖' => '(^)', '⊍' => '(.)', '⊎' => '(+)';
}

# The name an operator has in the table: its ASCII form when it has one.
sub plain-operator($op) {
	if !%operators.elems {
		load-operators();
	}
	%spellings{$op} // $op;
}

# The routine that stands for the operator with the plain name `$op`, or
# Nil.
sub find-operator($op) {
	if %operators{$op}.defined {
		return %operators{$op};
	}
	Nil;
}

# The name of an infix operator in the form that is shown in a diagnostic:
# an operator with an angle bracket in it is written with the double
# angle quotes.
sub operator-name($op) {
	my $angle = $op.index('<').defined || $op.index('>').defined;
	if $angle {
		return 'infix:«' ~ $op ~ '»';
	}
	'infix:<' ~ $op ~ '>';
}

# The text of a value in a `cmp-ok` diagnostic.
sub stringify(Mu $value is raw) {
	my $text;
	try {
		$text = $value.raku;
	}
	if !$text.defined {
		try {
			$text = $value.gist;
		}
	}
	if !$text.defined {
		$text = '?';
	}
	$text;
}

# The exported test routines follow.

sub plan($count?, :$skip-all) is export {
	if $skip-all.defined {
		say($indents ~ '1..0 # Skipped: ' ~ $skip-all);
		if !$subtest_level {
			exit(0);
		}
		if $subtest_kind ne 'Sub' && $subtest_kind ne 'Method' {
			die 'Must give `subtest` a (Sub) or a (Method) to be able to use `skip-all` plan inside, but you gave a (' ~ $subtest_kind ~ ')';
		}
		# The subtest has zero tests planned, all of them passing.
		$done = 1;
		$failed = 0;
		$planned = 0;
		$run = 0;
		SubtestsSkipped.new.throw;
	}
	if $count ~~ Whatever {
		$no_plan = 1;
	}
	else {
		$planned = $count;
		$no_plan = 0;
		say($indents ~ '1..' ~ $count);
	}
}

sub pass($desc?) is export is test-assertion is hidden-from-backtrace {
	finish(proclaim(True, $desc // '', ''));
}

sub flunk($desc?) is export is test-assertion is hidden-from-backtrace {
	finish(proclaim(False, $desc // '', ''));
}

# The values compared by the routines below are taken as `Mu`: any value
# is accepted, and a junction is one value, not a test for each of its
# values.
multi sub ok(Mu $cond) is export is test-assertion is hidden-from-backtrace {
	finish(proclaim($cond, '', ''));
}

multi sub ok(Mu $cond, $desc) is export is test-assertion is hidden-from-backtrace {
	finish(proclaim($cond, $desc, ''));
}

multi sub nok(Mu $cond) is export is test-assertion is hidden-from-backtrace {
	finish(proclaim(!?$cond, '', ''));
}

multi sub nok(Mu $cond, $desc) is export is test-assertion is hidden-from-backtrace {
	finish(proclaim(!?$cond, $desc, ''));
}

multi sub is(Mu $got, Mu $expected) is export is test-assertion is hidden-from-backtrace {
	check-is($got, $expected, '');
}

multi sub is(Mu $got, Mu $expected, $desc) is export is test-assertion is hidden-from-backtrace {
	check-is($got, $expected, $desc);
}

# The comparison of `isnt`: a defined value is compared as text, an
# undefined one by identity.
sub check-isnt(Mu $got, Mu $expected, $desc) {
	my $ok;
	if $expected.defined() {
		if $got.defined() {
			my $test = $got ne $expected;
			$ok = proclaim($test, $desc, '');
			if !$test {
				emit-diag("expected: anything except '" ~ $expected.raku() ~ "'\n     got: '" ~ $got.raku() ~ "'");
			}
		}
		else {
			$ok = proclaim(True, $desc, '');
		}
	}
	else {
		if $got.defined() {
			$ok = proclaim(True, $desc, '');
		}
		else {
			my $mu = same-as-mu($got, $expected);
			my $test = $mu.defined ?? !$mu !! !($got === $expected);
			$ok = proclaim($test, $desc, '');
			if !$test {
				emit-diag("expected: anything except '" ~ $expected.raku() ~ "'\n     got: '" ~ $got.raku() ~ "'");
			}
		}
	}
	finish($ok);
}

multi sub isnt(Mu $got, Mu $expected) is export is test-assertion is hidden-from-backtrace {
	check-isnt($got, $expected, '');
}

multi sub isnt(Mu $got, Mu $expected, $desc) is export is test-assertion is hidden-from-backtrace {
	check-isnt($got, $expected, $desc);
}

# Both values come as they were given: `=:=` asks for their containers, and
# a list that is held in none is shown without the `$`.
sub cmp-ok(Mu $got is raw, $op, Mu $expected is raw, $desc?) is export is test-assertion is hidden-from-backtrace {
	if $got ~~ Failure {
		# Looking at a failure marks it as handled.
		$got.defined;
	}
	my $matcher;
	my $name = '';
	if $op ~~ Callable {
		$matcher = $op;
		try {
			$name = $matcher.name;
		}
		if !$name {
			$name = $matcher.^name;
		}
	}
	else {
		my $plain = plain-operator($op.Str);
		$matcher = find-operator($plain);
		$name = operator-name($plain);
	}
	my $ok;
	if $matcher.defined {
		$ok = proclaim($matcher($got, $expected), $desc // '', '');
		if !$ok {
			emit-diag('expected: ' ~ stringify($expected) ~ "\n matcher: '" ~ $name ~ "'\n     got: " ~ stringify($got));
		}
	}
	else {
		$ok = proclaim(False, $desc // '', '');
		my $text = "Could not use '" ~ $op.raku() ~ "' as a comparator.";
		if !($op ~~ Callable) {
			$text = $text ~ ' If you are trying to use a meta operator, pass it as a Callable instead of a string: &[' ~ $op ~ ']';
		}
		emit-diag($text);
	}
	finish($ok);
}

# The comparison of `is-approx`: the absolute tolerance, the relative
# one, or both; a tolerance that is not defined is not checked.
sub check-approx($got, $expected, $abs_tol, $rel_tol, $desc) {
	my $abs_ok = True;
	my $rel_ok = True;
	my $abs_got = 0;
	my $rel_got = 0;
	if $abs_tol.defined {
		$abs_got = abs-of($got - $expected);
		$abs_ok = $abs_got <= $abs_tol;
	}
	if $rel_tol.defined {
		my $max = abs-of($got) > abs-of($expected) ?? abs-of($got) !! abs-of($expected);
		if $max {
			$rel_got = abs-of($got - $expected) / $max;
			$rel_ok = $rel_got <= $rel_tol;
		}
	}
	my $ok = proclaim($abs_ok && $rel_ok, $desc, '');
	if !$ok {
		emit-diag("    expected approximately: " ~ $expected ~ "\n                       got: " ~ $got);
		if !$abs_ok {
			emit-diag('maximum absolute tolerance: ' ~ $abs_tol ~ "\nactual absolute difference: " ~ $abs_got);
		}
		if !$rel_ok {
			emit-diag('maximum relative tolerance: ' ~ $rel_tol ~ "\nactual relative difference: " ~ $rel_got);
		}
	}
	finish($ok);
}

# Without a tolerance, a value near zero is compared by the absolute
# difference, any other by the relative one. A numeric third argument is
# the absolute tolerance, the description comes after it.
sub is-approx($got, $expected, $third?, $fourth?, :$rel-tol, :$abs-tol) is export is test-assertion is hidden-from-backtrace {
	if $rel-tol.defined || $abs-tol.defined {
		return check-approx($got, $expected, $abs-tol, $rel-tol, $third // '');
	}
	if $third.defined && $third ~~ Numeric {
		return check-approx($got, $expected, $third, Nil, $fourth // '');
	}
	if abs-of($expected) < 1e-6 {
		return check-approx($got, $expected, 1e-5, Nil, $third // '');
	}
	check-approx($got, $expected, Nil, 1e-6, $third // '');
}

sub is-deeply(Mu $got, Mu $expected, $desc?) is export is test-assertion is hidden-from-backtrace {
	# A sequence is compared as the list it makes; the type object `Seq`
	# has no values and is compared as it is. The type is asked of the
	# value's type object, so that a junction is not taken apart here. The
	# values are bound: an assignment would turn `Nil` into `Any`.
	my $left := $got;
	my $right := $expected;
	if $left.defined && $left.WHAT ~~ Seq {
		$left := $left.cache;
	}
	if $right.defined && $right.WHAT ~~ Seq {
		$right := $right.cache;
	}
	my $test = $left eqv $right;
	my $ok = proclaim($test, $desc // '', '');
	if !$test {
		my $left_text;
		my $right_text;
		try {
			$left_text = deep-raku($left);
		}
		try {
			$right_text = deep-raku($right);
		}
		if $left_text.defined && $right_text.defined {
			emit-diag('expected: ' ~ $right_text ~ "\n     got: " ~ $left_text);
		}
	}
	finish($ok);
}

sub isa-ok(Mu $var, Mu $type, $desc?) is export is test-assertion is hidden-from-backtrace {
	my $text = $desc.defined ?? $desc !! "The object is-a '" ~ $type.raku() ~ "'";
	my $result;
	if $type.defined && $type ~~ Str {
		$result = $var.isa($type);
	}
	elsif $var.WHAT === Junction {
		# A junction is of its own type, not of the types of its values.
		$result = $type.WHAT === Junction || $type.WHAT === Mu;
	}
	else {
		$result = $var ~~ $type.WHAT;
	}
	my $ok = proclaim($result, $text, '');
	if !$ok {
		emit-diag('Actual type: ' ~ $var.^name);
	}
	finish($ok);
}

sub does-ok(Mu $var, Mu $type, $desc?) is export is test-assertion is hidden-from-backtrace {
	my $text = $desc.defined ?? $desc !! "The object does role '" ~ $type.raku() ~ "'";
	my $ok = proclaim($var.does($type), $text, '');
	if !$ok {
		emit-diag('Type: ' ~ $var.^name ~ " doesn't do role " ~ $type.raku());
	}
	finish($ok);
}

sub can-ok(Mu $var, $meth, $desc?) is export is test-assertion is hidden-from-backtrace {
	my $text = $desc;
	if !$desc.defined {
		$text = ($var.defined ?? "An object of type '" !! "The type '") ~ $var.WHAT.raku() ~ "' can do the method '" ~ $meth ~ "'";
	}
	my $can = ?($var.^can($meth));
	if !$can {
		$can = ?($var.can($meth));
	}
	finish(proclaim($can, $text, ''));
}

sub like($got, $expected, $desc?) is export is test-assertion is hidden-from-backtrace {
	my $text = $got.Str;
	my $ok = proclaim(?($text ~~ $expected), $desc // 'text matches ' ~ $expected.raku(), '');
	if !$ok {
		emit-diag('expected a match with: ' ~ $expected.raku() ~ "\n                  got: " ~ $text.raku());
	}
	finish($ok);
}

sub unlike($got, $expected, $desc?) is export is test-assertion is hidden-from-backtrace {
	my $text = $got.Str;
	my $ok = proclaim(!($text ~~ $expected), $desc // 'text does not match ' ~ $expected.raku(), '');
	if !$ok {
		emit-diag('expected no match with: ' ~ $expected.raku() ~ "\n                   got: " ~ $text.raku());
	}
	finish($ok);
}

sub use-ok($code, $desc?) is export is test-assertion is hidden-from-backtrace {
	my $lived = False;
	try {
		EVAL('use ' ~ $code);
		$lived = True;
	}
	my $error = $!;
	my $ok = proclaim($lived, $desc // $code ~ ' module can be use-d ok', '');
	if !$ok {
		emit-diag(exception-text($error));
	}
	finish($ok);
}

multi sub dies-ok($code) is export is hidden-from-backtrace {
	my $died = True;
	try {
		$code();
		$died = False;
	}
	finish(proclaim($died, '', ''));
}

multi sub dies-ok($code, $desc) is export is hidden-from-backtrace {
	my $died = True;
	try {
		$code();
		$died = False;
	}
	finish(proclaim($died, $desc, ''));
}

sub lives-ok($code, $desc?) is export is hidden-from-backtrace {
	my $lived = False;
	try {
		$code();
		$lived = True;
	}
	my $error = $!;
	my $ok = proclaim($lived, $desc // '', '');
	if !$ok {
		emit-diag(exception-text($error));
	}
	finish($ok);
}

# Evaluates the text in the scope of this module and returns the exception
# it threw, or an undefined value.
sub eval-exception($code) {
	my $lived = False;
	try {
		EVAL($code);
		$lived = True;
	}
	if $lived {
		return Any;
	}
	$!;
}

sub eval-dies-ok($code, $desc?) is export is test-assertion is hidden-from-backtrace {
	my $error = eval-exception($code);
	finish(proclaim($error.defined, $desc // '', ''));
}

sub eval-lives-ok($code, $desc?) is export is test-assertion is hidden-from-backtrace {
	my $error = eval-exception($code);
	my $ok = proclaim(!$error.defined, $desc // '', '');
	if !$ok {
		emit-diag('Error: ' ~ exception-text($error));
	}
	finish($ok);
}

# Runs the code with an exit handler that records the status instead of
# ending the program.
sub exits-ok($code, $exit = 0, $desc?) is export is hidden-from-backtrace {
	my $got;
	my $seen = False;
	my &*EXIT = { $seen = True; $got = $_ };
	$code();
	finish(proclaim($seen && $got == $exit, $desc // 'Checking for exit(' ~ $exit ~ ')', ''));
}

multi sub skip() is export is test-assertion is hidden-from-backtrace {
	proclaim(True, '', '# SKIP');
}

multi sub skip($reason) is export is test-assertion is hidden-from-backtrace {
	proclaim(True, $reason, '# SKIP ');
}

multi sub skip($reason, $count) is export is test-assertion is hidden-from-backtrace {
	unless $count ~~ Int {
		die 'skip() was passed a non-integer number of tests.  Did you get the arguments backwards or use a non-integer number?';
	}
	my $i = 1;
	while $i <= $count {
		proclaim(True, $reason, '# SKIP ');
		$i = $i + 1;
	}
}

sub skip-rest($reason = '<unknown>') is export is test-assertion is hidden-from-backtrace {
	if $no_plan {
		die 'A plan is required in order to use skip-rest';
	}
	skip($reason, $planned - $run);
}

# The next `$count` tests are expected to fail. The space in front of the
# marker keeps it out of the description escaping.
multi sub todo($reason) is export {
	$todo_upto = $run + 1;
	$todo_reason = ' # TODO ' ~ $reason;
}

multi sub todo($reason, $count) is export {
	$todo_upto = $run + $count;
	$todo_reason = ' # TODO ' ~ $reason;
}

sub diag($message) is export is hidden-from-backtrace {
	emit-diag($message, 1);
}

sub bail-out($desc?) is export is hidden-from-backtrace {
	say('Bail out!' ~ ($desc ?? ' ' ~ $desc !! ''));
	$done = 1;
	$forced = 255;
	exit(255);
}

# Closes the plan when there was none, and reports a plan that was not met
# and the failed tests. Returns whether everything was in order.
sub done-testing() is export {
	$done = 1;
	if $no_plan {
		$planned = $run;
		say($indents ~ '1..' ~ $planned);
	}
	my $ok = True;
	if ($planned || $run) && $planned != $run {
		emit-diag('You planned ' ~ $planned ~ ($planned == 1 ?? ' test' !! ' tests') ~ ', but ran ' ~ $run);
		$ok = False;
	}
	if $failed && !$subtest_todo_reason {
		emit-diag('You failed ' ~ $failed ~ ($failed == 1 ?? ' test' !! ' tests') ~ ' of ' ~ $run);
		$ok = False;
	}
	$ok;
}

# Runs the code as a test of its own, with its own plan, counters and
# lines indented by four spaces, and reports one test for the whole. The
# arguments are the description and the code, in either order, or a pair.
sub subtest($first, $second?) is export is hidden-from-backtrace {
	my $code;
	my $desc = '';
	if $first ~~ Pair {
		$code = $first.value;
		$desc = $first.key;
	}
	elsif $first ~~ Callable {
		$code = $first;
		if $second.defined {
			$desc = $second;
		}
	}
	else {
		$desc = $first;
		$code = $second;
	}
	emit-diag('Subtest' ~ ($desc ?? ': ' ~ $desc !! ''), 2);
	my $parent_todo = $todo_reason || $subtest_todo_reason;
	@saved.push([$run, $failed, $todo_upto, $todo_reason, $planned, $no_plan, $done, $pseudo_fails, $subtest_todo_reason, $subtest_kind, $indents]);
	$run = 0;
	$failed = 0;
	$todo_upto = 0;
	$todo_reason = '';
	$planned = 0;
	$no_plan = 1;
	$done = 0;
	$pseudo_fails = 0;
	$subtest_todo_reason = $parent_todo;
	$subtest_kind = $code.WHAT.raku();
	$indents = $indents ~ '    ';
	$subtest_level = $subtest_level + 1;
	{
		$code();
		CATCH {
			when SubtestsSkipped {
				$done = 1;
			}
		}
	}
	$subtest_level = $subtest_level - 1;
	if !$done {
		done-testing();
	}
	my $status = $failed == 0 && $planned == $run && $pseudo_fails == 0;
	my $state = @saved.pop;
	$run = $state[0];
	$failed = $state[1];
	$todo_upto = $state[2];
	$todo_reason = $state[3];
	$planned = $state[4];
	$no_plan = $state[5];
	$done = $state[6];
	$pseudo_fails = $state[7];
	$subtest_todo_reason = $state[8];
	$subtest_kind = $state[9];
	$indents = $state[10];
	finish(proclaim($status, $desc, ''));
}

# Refuses a field matcher that is a boolean: the field would be matched
# against the value, which is never what was meant.
sub check-matchers($matchers) {
	for $matchers.kv -> $key, $value {
		if $value.defined && $value ~~ Bool {
			X::Match::Bool.new(:type('.' ~ $key)).throw;
		}
	}
}

sub throws-like($code, $type, $reason?, *%matcher) is export is hidden-from-backtrace {
	check-matchers(%matcher);
	# The context of the program, so that a string sees its variables.
	my $context = $throws_context;
	if !$context.defined {
		$context = CALLER::;
	}
	subtest({
		plan(2 + %matcher.elems);
		my $msg;
		if $code ~~ Callable {
			$msg = 'code dies';
			$code();
		}
		else {
			$msg = "'" ~ $code ~ "' died";
			EVAL($code, context => $context);
		}
		flunk($msg);
		skip('Code did not die, can not check exception', 1 + %matcher.elems);
		CATCH {
			default {
				pass($msg);
				my $ex = $_;
				my $type_ok = $ex ~~ $type;
				if !$type_ok && $type ~~ X::Comp && $ex ~~ X::Comp::Group {
					# Several compile-time problems come in a group; the
					# one that was asked for may be inside.
					my @found;
					try {
						@found.push($ex.panic);
						for $ex.sorrows -> $sorrow {
							@found.push($sorrow);
						}
					}
					for @found -> $nested {
						if !$type_ok && $nested.defined && $nested ~~ $type {
							$ex = $nested;
							$type_ok = True;
						}
					}
				}
				ok($type_ok, 'right exception type (' ~ $type.^name ~ ')');
				if $type_ok {
					for %matcher.kv -> $key, $want {
						# A field may hold `Nil`, which a plain variable drops.
						my $got is default(Nil) = $ex."$key"();
						my $matched = ?($got ~~ $want);
						ok($matched, '.' ~ $key ~ ' matches ' ~ $want.gist());
						if !$matched {
							emit-diag('Expected: ' ~ ($want ~~ Str ?? $want !! $want.raku()) ~ "\nGot:      " ~ $got);
						}
					}
				}
				else {
					emit-diag('Expected: ' ~ $type.^name ~ "\nGot:      " ~ $ex.^name ~ "\nException message: " ~ $ex.message());
					skip('wrong exception type', %matcher.elems);
				}
			}
		}
	}, $reason // 'did we throws-like ' ~ $type.^name ~ '?');
}

sub fails-like($test, $type, $reason?, *%matcher) is export is hidden-from-backtrace {
	check-matchers(%matcher);
	$throws_context = CALLER::;
	my $outcome = subtest(sub {
		plan(2);
		CATCH {
			default {
				my $text = 'expected code to fail but it threw ' ~ $_.^name ~ ' instead';
				flunk($text);
				skip($text);
				return False;
			}
		}
		my $result;
		if $test ~~ Callable {
			$result = $test();
		}
		else {
			$result = EVAL($test);
		}
		isa-ok($result, Failure, 'code returned a Failure');
		throws-like({ if $result ~~ Failure { $result.sink } }, $type, 'Failure threw when sunk', |%matcher);
	}, $reason // 'did we fails-like ' ~ $type.^name ~ '?');
	$throws_context = Any;
	$outcome;
}

# The exit status is the number of failed tests, at most 254, or 255 when
# the plan was not met, or when the program ended by a bail-out or a fatal
# failure. A program with a plan does not have to say `done-testing`.
#
# `exit` leaves this block, so the state is set back for the next program
# before it is called.
END {
	if !$no_plan && !$done {
		done-testing();
	}
	my $status = 0;
	if $forced {
		$status = $forced;
	}
	elsif $failed > 0 {
		$status = $failed < 254 ?? $failed !! 254;
	}
	elsif !$no_plan && ($planned || $run) && $planned != $run {
		$status = 255;
	}
	reset-state();
	if $status {
		exit($status);
	}
}
