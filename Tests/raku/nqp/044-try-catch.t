# Source: vendor/nqp/t/nqp/044-try-catch.t
# License: Artistic 2.0
# Expected values come from running the language.
# Omitted (NQP- or VM-specific, no Raku counterpart; the source plans 62
#   assertions, 28 are rewritten below):
#   - nqp::newexception/setmessage/setpayload/getpayload/throw on bare
#     exception objects: 'nqp::setmessage/nqp::getmessage',
#     'nqp::setpayload/nqp::getpayload', 'payload is null when not set',
#     the return values of setmessage/setpayload on a VMException subclass
#     and its payload check (6 assertions);
#   - nqp::handle called directly and with typed control exceptions
#     (nqp::const::CONTROL_*, nqp::setextype, nqp::getextype): the two
#     'calling nqp::handle directly' assertions, the ten 'caught NEXT ...
#     DONE exception' assertions, 'CONTROL block works with ANY' and its
#     getextype assertion, 'nqp::getextype gets the correct type' for WARN
#     (15 assertions);
#   - nqp::throwextype ('throwextype works', 1 assertion);
#   - LABELED handlers: the four 'labeled exception' assertions, the two
#     'caught by CONTROL' assertions for TAKE (6 assertions);
#   - native-typed results of a failed try (`my int $x = try { die }`): in
#     Raku the assignment itself dies with "Cannot unbox a type object
#     (Nil) to int." (5 assertions: native int and str after die, and
#     native int, num and str after a missing method). The Raku
#     counterpart of "no value" is covered by the `Any`-typed assertion;
#   - 'CATCH and CONTROL interaction' (1 assertion): it relies on a TAKE
#     control exception and on where NQP runs a handler that itself dies;
#   - nqp::die_s is not a separate operation in Raku; its assertion uses
#     plain `die` and is kept.
# Changed: `:=` became `=`; nqp::die became `die`; nqp::getmessage($_)
#   became `$_.message`; nqp::rethrow became `.rethrow`; nqp::resume became
#   `.resume`; CATCH blocks use `default`; NQPMu checks became `Nil`/undefined
#   checks; THROW-based CONTROL tests use `warn` (CX::Warn) with `.resume`.
#   The custom exception class (`class Foo is VMException` in the source)
#   is `class Foo is Exception` with its own `custom_stuff` method and a
#   `message` method; the two assertions 'calling method on custom
#   exception' and '.message on custom exception' are kept (the setmessage,
#   setpayload and getpayload assertions of that block are in the omitted
#   list above).
#   The plan is adjusted to the number of remaining assertions.

use Test;

plan(28);

sub oops($msg = "oops!") { # throw an exception
	die $msg;
}

sub oops_s() {
	die "oops_s!";
}


my $msg;
try {
	oops();
	CATCH {
		default {
			$msg = $_.message;
		}
	}
}
is($msg, "oops!", ".message");

my $ok = 1;
try {
	oops();
	$ok = 0;
}
ok($ok, "exceptions exit a try block");

sub foo() {
	try {
		return 1;
	}
	return 0;
}

ok(foo(), "control exceptions are not caught by a try block");

ok((try 1532) == 1532,"statement prefix form works when not throwing an exception");
ok(!(try oops()).defined, "statement prefix form of try works");

{
	CATCH { default { ok(1, "CATCH blocks are invoked when an exception occurs"); } }
	oops();
}


$ok = 1;
sub bar() {
	CATCH { default { $ok = 0; } }
	return 1;
}
bar();
ok($ok, "CATCH blocks ignore control exceptions");

$ok = 1;
{
	{
		{
			{
				oops();
				CATCH { default { $ok = $ok * 2; .rethrow; } }
			}
			CATCH { default { $ok = $ok * 2; .rethrow; } }
		}
		CATCH { default { $ok = $ok * 2; .rethrow; } }
	}
	CATCH { default { ok($ok == 8, "rethrow and multiple exception handlers work") } }
}

$ok = 1;

{
	for 1, 2, 3, 4 {
		$ok = $ok * 2;
		oops();
	}
	CATCH { default { .resume; } }
}

ok($ok == 16, "resuming from resumable exceptions works");

$ok = "";
{
	try {
		oops();
		CATCH {
			default {
				$ok = $_.message;
			}
		}
	}
}

is($ok, "oops!", "combination of both try and CATCH");

{
	CATCH { default { $ok = $_.message } }
	oops_s();
}
is($ok, "oops_s!", "die with a string, second form");


{
	class Foo is Exception {
		has $.custom_attr;
		method custom_stuff() { "cool stuff" }
		method message() { "a custom exception" }
	}

	my $exception = Foo.new(custom_attr => 'custom');
	$exception.throw;
	CATCH {
		default {
			is($_.custom_stuff, "cool stuff", "calling method on custom exception");
			is($_.message, "a custom exception", ".message on custom exception");
		}
	}
}

my $log = '';

my $ex;
{
	{
		{
			{
				oops();
				CATCH { default { $log = $log ~ "#1"; $ex = $_; } }
			}
			CATCH { default { $log = $log ~ "#2" } }
		}
		$ex.rethrow;
		CATCH { default { $log = $log ~ "#3" } }
	}
	CATCH { default { $log = $log ~ "#4" } }
}
is($log, '#1#3', 'rethrow works from a scope higher then CATCH');

$log = '';
my $ex2;
{
	{
		{
			{
				oops();
				CATCH { default { $log = $log ~ "#1"; $ex2 = $_; } }
			}
			CATCH { default { $log = $log ~ "#2" } }
		}
		{
			$ex.rethrow;
			CATCH { default { $log = $log ~ "#3" } }
		}
	}
	CATCH { default { $log = $log ~ "#4" } }
}

is($log, '#1#3', 'rethrow works from a scope that is not a direct ancestor');

{
	oops();
	CATCH { default { ok(so $_, "exception is true") } }
}

my $value = try { 200 };
ok($value == 200, "returning values from try works");

# regression test for issue #170
my $var = 100; try {die 'okohnoes'; $var};
is($var,100, "variable does get overwriten by bug");

my $result = try {
	my $foo;
	$foo.bar;
}
ok(!$result.defined, "we get an undefined return value from a try that catches a missing method");

my $control_ex;
{
	warn 'fancy payload';
	CONTROL { when CX::Warn { $control_ex = $_; .resume } }
}

is($control_ex.message, 'fancy payload', 'CONTROL block works');
ok($control_ex ~~ CX::Warn, 'CONTROL block gets a CX::Warn for warn');

my $control_called = 0;
my $caught = 0;
{
	CATCH {
		default {
			$caught = 1;
		}
	}
	{
		1.no_such_method;
		CONTROL {
			default {
				$control_called = 1;
			}
		}
	}
}

ok(!$control_called, 'CONTROL not caught');
ok($caught, 'CATCH caught the lowlevel error');

$log = '';
{
	$log = $log ~ '#1';
	oops();
	$log = $log ~ '#2';
	CATCH {
		default {
			$log = $log ~ '#3';
			.resume;
			$log = $log ~ '#4';
		}
	}
}

is($log, '#1#3#2', '.resume continues after the failed statement');

$log = '';
{
	$log = $log ~ '#1';

	warn 'warn';

	$log = $log ~ '#2';
	CONTROL {
		when CX::Warn {
			$log = $log ~ '#3';
			.resume;
			$log = $log ~ '#4';
		}
	}
}

is($log, '#1#3#2', '.resume works with a CONTROL block');

my $*SCOPE = 'outer';
sub scope0() {
	my $*SCOPE = 'scope0';
	die 'foo';
}
sub scope1() {
	my $*SCOPE = 'scope1';
	scope0();
}
sub scope2() {
	my $*SCOPE = 'scope2';
	CATCH {
		default {
			is($*SCOPE, 'scope0', 'we get the contextual from the correct scope');
		}
	}
	scope1();
}

scope2();

{
	my $ex;
	my $log = '';
	{
		{
			{
				{
					warn 'w';
					CONTROL { when CX::Warn { $log = $log ~ "#1"; $ex = $_; } }
				}
				CONTROL { when CX::Warn { $log = $log ~ "#2" } }
			}
			$ex.rethrow;
			CONTROL { when CX::Warn { $log = $log ~ "#3" } }
		}
		CONTROL { when CX::Warn { $log = $log ~ "#4" } }
	}
	is($log, '#1#3', 'rethrow works from a scope higher then CONTROL');
}

{
	my $log = '';
	{
		{
			{
				{
					warn 'w';
					CONTROL { when CX::Warn { $log = $log ~ "#1"; .rethrow; $log = $log ~ "!1" } }
				}
				CONTROL { when CX::Warn { $log = $log ~ "#2"; .rethrow; $log = $log ~ "!2" } }
			}
			CONTROL { when CX::Warn { $log = $log ~ "#3"; .rethrow; $log = $log ~ "!3" } }
		}
		CONTROL { when CX::Warn { $log = $log ~ "#4" } }
	}
	is($log, '#1#2#3#4', 'rethrow in every CONTROL block reaches all the handlers');
}
