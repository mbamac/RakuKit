# Source: vendor/nqp/t/nqp/034-rxcodeblock.t
# License: Artistic 2.0
# Omitted (the source plans 30 assertions, 23 are rewritten below):
#   - 'getting stuff from nqp::getlex "$¢" works' (1 assertion): it reads
#     a capture through nqp::getlex, which is NQP specific; the capture
#     inside a code block is already checked by the 'match in assertion'
#     assertion;
#   - the four assertions of DynQuant whose block quantifier returns a
#     [min, max] pair (`** {[2,3]}`, `**? {[1,2]}`, `**? {[1,3]}` and the
#     one with a separator): in Raku the limits of a block quantifier are
#     an Int or a Range, and ranges are outside the NQP level;
#   - the two assertions of SeesPos that pass `$¢.pos` as an argument of a
#     subrule call ('a subrule argument sees the current position' and
#     '... the position restored by backtracking'): Rakudo (both front-ends)
#     gives `Nil` for the position in the argument of a subrule call, so the
#     expected values '1,2' and '3,2' cannot be checked there;
#   - the `if nqp::getcomp('nqp').backend.name ne 'moar'` branches, which
#     only skip assertions on other back-ends of NQP (the assertions in the
#     `else` branches are kept).
# Changed: the grammars are `grammar` declarations again and `parse` is the
#   grammar method, as in the source. Raku's `parse` demands that the whole
#   text is used, so `Trimmed.parse('abc', :rule<tail>)`, whose result is the
#   prefix 'ab', is `.subparse`. `:=` became `=`; nqp::push became .push;
#   `$¢.pos` became `$/.pos`; nqp::elems($/[0]) became $/[0].elems and
#   nqp::defined became .defined, whose result is printed as 1 or 0 as the
#   source does. The assertion 'a quantifier limits block sees the current
#   position' reads the limits through `:rule<limits>`.

use Test;

plan(23);

grammar ABC {
	token TOP { { ok(1, 'basic code assertion'); } }
}
ABC.parse('abc');

grammar BCD {
	token TOP { $<bcd>=[.*] { is( $<bcd>, 'bcd', 'match in assertion' ); } }
}
BCD.parse('bcd');

grammar CDE {
	token TOP { \d+ <?{ +$/ < 255}> cde }
}
ok( ?CDE.parse('123cde'),  'passes assertion, match after');
ok( !CDE.parse('1234cde'), 'fails assertion');
ok( ?CDE.parse('0cde'),    'passes assertion, match after');
ok( !CDE.parse('1234'),    'fails assertion');
ok( !CDE.parse('123'),     'fails regex after passing assertion');

grammar DEF {
	token TOP { \d+ <!{ +$/ < 255 }> def }
}
ok( !DEF.parse('123def'),  'fails assertion');
ok( ?DEF.parse('1234def'), 'passes assertion, text after');
ok( !DEF.parse('0def'),    'fails assertion');
ok( !DEF.parse('1234'),    'passes assertion, fails text after');
ok( ?DEF.parse('999def'),  'passes assertion, text after');

# A block quantifier inside a subrule computes its limits when the
# subrule runs. Backtracking into that subrule restarts it, and the
# restarted subrule must honor the same limits.
my $n = 2;
grammar DynQuant {
	regex TOP     { (. ** {2})+ n }
	regex lexical { (. ** {$n})+ n }
	regex named   { <pair>+ n }
	regex pair    { . ** {2} }
	regex two     { (x ** {2} . ** {2})+ n }
	regex sep     { (<[a..z]> ** {2} % ',') ',b' }
	regex sepex   { (a **? {2} % ',') $ }
}
sub caps($m) {
	return 'no match' unless $m;
	my $c = $m[0];
	return ~$c unless $c ~~ Positional;
	my @s;
	for $c { @s.push(~$_) }
	@s.join(",")
}
ok( !DynQuant.parse('burden'),
	'backtracking into a capture keeps the block quantifier exact count');
ok( !DynQuant.parse('burden', :rule<lexical>),
	'backtracking into a capture keeps a lexical block quantifier count');
ok( !DynQuant.parse('burden', :rule<named>),
	'backtracking into a named subrule keeps the block quantifier exact count');
ok( !DynQuant.parse('xxan', :rule<two>),
	'backtracking into a capture keeps the limits of each block quantifier in it');
ok( !DynQuant.parse('a,b', :rule<sep>),
	'backtracking into a capture keeps the block quantifier count with a separator');
is( caps(DynQuant.parse('a,a', :rule<sepex>)), 'a,a',
	'frugal block quantifier with a separator counts its first repetition once');

# Backtracking drops captures from the stack, and a code block that runs
# afterwards must see only the captures that remain.
my @seen;
my @empty;
my @alt;
grammar Trimmed {
	regex TOP   { (\w)+ { @seen.push(~$/[0].elems) } bc }
	regex tail  { (\w)+ <?{ my @c = $/[0]; ~@c[@c.elems - 1] eq 'b' }> }
	regex empty { (\w)* { @empty.push(~$/[0].elems) } a }
	regex alt   { [ (a) b | a ] { @alt.push($/[0].defined ?? '1' !! '0') } b }
}
Trimmed.parse('abc');
is( @seen.join(','), '3,2,1',
	'a code block sees only the captures left after backtracking');
is( ~Trimmed.subparse('abc', :rule<tail>), 'ab',
	'an assertion sees only the captures left after backtracking');
Trimmed.parse('ab', :rule<empty>);
is( @empty.join(','), '2,1,0',
	'a code block sees no captures after backtracking drops them all');
Trimmed.parse('ab', :rule<alt>);
is( @alt.join(','), '1,0',
	'a code block sees no capture after backtracking into another alternative');

# A quantifier limits block runs in the middle of the regex, so it must
# see the position the regex has reached.
my @limits;
grammar SeesPos {
	token limits    {
		a ** { @limits.push(~$/.pos); 1 }
		b ** { @limits.push(~$/.pos); 1 }
	}
}
SeesPos.parse('ab', :rule<limits>);
is( @limits.join(','), '0,1',
	'a quantifier limits block sees the current position');
