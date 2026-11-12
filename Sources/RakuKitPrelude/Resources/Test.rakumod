# The test module: plan, ok, is, skip, todo, dies-ok and done-testing. It
# prints TAP on the standard output and the diagnostics of a failure on
# the standard error; inside the scope of a `todo` the diagnostics go to the
# standard output, so that a TAP consumer can attach them to the test.
#
# The routines declared with `our` are what a program that says `use Test`
# gets; the plain `sub`s are private. Optional arguments are separate
# `multi` candidates, one for every argument count.

my $planned = 0;
my $no_plan = 1;
my $run = 0;
my $failed = 0;
my $done = 0;
# The tests up to this number are in the scope of a `todo`, and the text
# its lines end with.
my $todo_upto = 0;
my $todo_reason = '';

# Writes one diagnostic message, every line of it marked as a comment.
# Before the first test and inside the scope of a `todo` the message goes
# to the standard output, which is also where a message about a plan that
# ran no test ends up.
sub emit-diag($message) {
	my $text = ('# ' ~ $message).split("\n").join("\n# ");
	if $run <= $todo_upto {
		say($text);
	}
	else {
		note($text);
	}
}

# The text of a value in the form that shows its white space; a value
# without such a form shows as its text.
sub raku-text($value) {
	my $text = '';
	try {
		$text = $value.raku;
	}
	if $text eq '' {
		$text = $value.Str;
	}
	$text;
}

# Reports one test. `$prefix` goes before the description without being
# escaped. `$depth` is the number of calls between the program and this
# routine: the place of the failure is where the program called the
# routine that was exported.
sub proclaim($cond, $desc, $prefix, $depth) {
	$run = $run + 1;
	my $line = '';
	if !$cond {
		$line = 'not ';
		if $run > $todo_upto {
			$failed = $failed + 1;
		}
	}
	# A `#` in the description would hide a following `# TODO`, and a new
	# line would end the test line.
	my $text = '';
	if $desc {
		$text = $desc.Str.split('#').join(' \\#').split("\n").join("\n# ");
	}
	$line = $line ~ 'ok ' ~ $run ~ ' - ' ~ $prefix ~ $text;
	if $todo_reason && $run <= $todo_upto {
		$line = $line ~ $todo_reason;
	}
	say($line);
	if !$cond {
		my $caller = callframe($depth);
		my $place = $caller.file() ~ ' line ' ~ $caller.line();
		if $text {
			emit-diag("Failed test '" ~ $text ~ "'\nat " ~ $place);
		}
		else {
			emit-diag('Failed test at ' ~ $place);
		}
	}
	if $todo_upto == $run {
		$todo_reason = '';
	}
	?$cond;
}

# The comparison of `is`, called by the candidates of `is`, which stand
# between the program and `proclaim`.
sub check-is($got, $expected, $desc) {
	my $ok;
	if $expected.defined() {
		if $got.defined() {
			my $test = $got eq $expected;
			$ok = proclaim($test, $desc, '', 3);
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
					emit-diag("expected: '" ~ $expected ~ "'\n     got: '" ~ $got ~ "'");
				}
			}
		}
		else {
			$ok = proclaim(False, $desc, '', 3);
			emit-diag("expected: '" ~ $expected ~ "'\n     got: (" ~ $got.WHAT.raku() ~ ')');
		}
	}
	else {
		if $got.defined() {
			$ok = proclaim(False, $desc, '', 3);
			emit-diag('expected: (' ~ $expected.WHAT.raku() ~ ")\n     got: '" ~ $got ~ "'");
		}
		else {
			my $test = $got === $expected;
			$ok = proclaim($test, $desc, '', 3);
			if !$test {
				emit-diag('expected: (' ~ $expected.WHAT.raku() ~ ")\n     got: (" ~ $got.WHAT.raku() ~ ')');
			}
		}
	}
	$ok;
}

our sub plan($count) {
	$planned = $count;
	$no_plan = 0;
	say('1..' ~ $count);
}

our multi sub ok($cond) {
	proclaim($cond, '', '', 2);
}

our multi sub ok($cond, $desc) {
	proclaim($cond, $desc, '', 2);
}

our multi sub is($got, $expected) {
	check-is($got, $expected, '');
}

our multi sub is($got, $expected, $desc) {
	check-is($got, $expected, $desc);
}

our multi sub skip() {
	proclaim(True, '', '# SKIP', 2);
}

our multi sub skip($reason) {
	proclaim(True, $reason, '# SKIP ', 2);
}

our multi sub skip($reason, $count) {
	unless $count ~~ Int {
		die 'skip() was passed a non-integer number of tests.  Did you get the arguments backwards or use a non-integer number?';
	}
	my $i = 1;
	while $i <= $count {
		proclaim(True, $reason, '# SKIP ', 2);
		$i = $i + 1;
	}
}

# The next `$count` tests are expected to fail. The space in front of the
# marker keeps it out of the description escaping.
our multi sub todo($reason) {
	$todo_upto = $run + 1;
	$todo_reason = ' # TODO ' ~ $reason;
}

our multi sub todo($reason, $count) {
	$todo_upto = $run + $count;
	$todo_reason = ' # TODO ' ~ $reason;
}

our multi sub dies-ok($code) {
	my $died = True;
	try {
		$code();
		$died = False;
	}
	proclaim($died, '', '', 2);
}

our multi sub dies-ok($code, $desc) {
	my $died = True;
	try {
		$code();
		$died = False;
	}
	proclaim($died, $desc, '', 2);
}

# Closes the plan when there was none, and reports a plan that was not met
# and the failed tests. Returns whether everything was in order.
our sub done-testing() {
	$done = 1;
	if $no_plan {
		$planned = $run;
		say('1..' ~ $planned);
	}
	my $ok = True;
	if ($planned || $run) && $planned != $run {
		emit-diag('You planned ' ~ $planned ~ ($planned == 1 ?? ' test' !! ' tests') ~ ', but ran ' ~ $run);
		$ok = False;
	}
	if $failed {
		emit-diag('You failed ' ~ $failed ~ ($failed == 1 ?? ' test' !! ' tests') ~ ' of ' ~ $run);
		$ok = False;
	}
	$ok;
}

# The exit status is the number of failed tests, at most 254, or 255 when
# the plan was not met. A program with a plan does not have to say
# `done-testing`.
END {
	if !$no_plan && !$done {
		done-testing();
	}
	if $failed > 0 {
		exit($failed < 254 ?? $failed !! 254);
	}
	if !$no_plan && ($planned || $run) && $planned != $run {
		exit(255);
	}
}
