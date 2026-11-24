# Source: vendor/nqp/t/nqp/026-methodops.t
# License: Artistic 2.0
# Expected values come from running the language.
# Omitted: nothing.
# Changed: `:=` became `=`. TAP is written by hand with say, as in the source.
#   The call `$foo.foo:bar<baz>()` of the source became
#   `$foo."foo:bar<baz>"()`: the quoted form calls the method whose declared
#   name is `foo:bar<baz>`, and the plain form is not used here because the
#   language takes only the part before the colon pair for the method name.

# method ops (just method calls for now)

say('1..5');

class Foo {
	method blarg() {
		'ok 1 # method calls work';
	}
	method blargless() {
		'ok 3 # argument-less method calls work'
	}
	method blast() {
		'ok 4 # string method calls work'
	}

	method foo:bar<baz>() {
		'ok 5 # colonpair named method call work'
	}
}

class Bar {
	method blarg() {
		'not ok 1';
	}
}

sub blarg() {
	'ok 2 # regular subs aren\'t confused with methods';
}

my $foo = Foo.new();

say($foo.blarg());
say(blarg());
say($foo.blargless);
my $t = 'st';
say($foo."bla$t"());
say($foo."foo:bar<baz>"());
