# Source: vendor/nqp/t/nqp/024-module.t
# License: Artistic 2.0
# Expected values come from running the language.
# Omitted: nothing.
# Changed: `:=` became `=`. TAP is written by hand with say, as in the source.
#   The calls to `XYZ::foo` and `XYZ::sayfoo` before the module is declared
#   work because `our` subs are installed in the package at compile time,
#   while the module body (the assignment to `our $value`) runs only when
#   control reaches it.

# check module

say('1..3');

XYZ::foo('ok 1');
XYZ::sayfoo();

module XYZ {
	our $value = 'ok 2';
	our sub foo($x) { $value = $x; }
	our sub sayfoo() { say($value // 'ok 1'); }
	sayfoo();
}

XYZ::foo('ok 3');
XYZ::sayfoo();
