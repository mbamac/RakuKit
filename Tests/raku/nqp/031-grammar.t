# Source: vendor/nqp/t/nqp/031-grammar.t
# License: Artistic 2.0
# Omitted: nothing. The two `if nqp::getcomp('nqp').backend.name eq 'jvm'`
#   branches only skip assertions on another back-end of NQP; the assertions
#   in their `else` branches (3 + 1) are kept unconditionally.
# Changed:
#   - a failed `.parse` returns `Nil` in Raku, not an empty match, so the
#     assertion 'failed match has 0 .chars' became 'failed parse returns
#     Nil' (a `Nil` is compared directly, because assigning it to a scalar
#     variable would reset the variable);
#   - the NQP `parse` does not demand that the whole text is used, the Raku
#     one does, so the grammar NotUniprop takes the rest of the text with
#     `.*` after the captured character ('12' still gives '1');
#   - `<unum=...>` of a text that does not match is `Nil` (the whole parse
#     failed), written as `// ''` to keep the expected empty string;
#   - `:=` became `=`.

use Test;

plan(18);

grammar ABC {
	token TOP { ok ' ' <integer> }
	token integer { \d+ }
	token TOP2 { ok ' ' <int-num> }
	token int-num { \d+ }

	token a-or-b { <[ab]> }

	token not_a_or_b { ^ <- a-or-b>+ $ }

	token only_integer { ^ \d $ }
	token only_L { ^ <:L> $ }
	token only_not_backslash { ^ <-[\]\\]> $ }
}

my $match = ABC.parse('not ok');
ok( !$match, 'parse method works on negative match');

ok( ABC.parse('not ok') === Nil, 'failed parse returns Nil');

$match = ABC.parse('ok 123');
ok( ?$match, 'parse method works on positive match');

ok( $match<integer> == 123, 'captured $<integer>');

$match = ABC.parse('ok 123', :rule<TOP2> );
ok( ?$match, 'parse method works with :rule');

ok( $match<int-num> == 123, 'captured $<int-num>');

ok(?ABC.parse('ccc', :rule<not_a_or_b> ), "<- name-with-hyphen> matches");
ok(!ABC.parse('cac', :rule<not_a_or_b> ), "<- name-with-hyphen> doesn't match");

ok( ?ABC.parse("7\x[308]", :rule<only_integer>), '\d matches a combining character');

ok( ?ABC.parse("a\c[COMBINING DIAERESIS]", :rule<only_L>), '<:L> matches a combining character');
ok( ?ABC.parse("a\c[COMBINING DIAERESIS]", :rule<only_not_backslash>), 'a charclass matches a combining character');

my %args;
%args<arg1> = 123;
%args<arg2> = 456;
grammar G {
	token TOP {
		<foo(|%args, :arg1<678>)>
	}
	token literal {
		foo
	}
	method foo(*%args) {
		ok(%args<arg1> == 678, 'correct named args passed to subrule 1/2');
		ok(%args<arg2> == 456, 'correct named args passed to subrule 2/2');
		self.literal;
	}
}
G.parse('foo');

grammar Uniprop {
	token TOP {
		<unum=:No+:Nl>
	}
}

grammar NotUniprop {
	token TOP {
		<unum=:!No> .*
	}
}

is(Uniprop.parse('½')<unum>, '½', 'uniprop');
is(Uniprop.parse('1')<unum> // '', '', "uniprop - doesn't match");
is(NotUniprop.parse('12')<unum>, '1', 'negated uniprop - matches');
is(NotUniprop.parse('½')<unum> // '', '', "negated uniprop - doesn't match");

is(Uniprop.parse("\c[CUNEIFORM NUMERIC SIGN TWO ASH]")<unum>, "\c[CUNEIFORM NUMERIC SIGN TWO ASH]", 'astral unicode number');
