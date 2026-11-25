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
#     an Int or a Range, and ranges are outside the NQP level. They return
#     with the Range type;
#   - the two assertions of SeesPos that pass `$¢.pos` as an argument of a
#     subrule call ('a subrule argument sees the current position' and
#     '... the position restored by backtracking'): there is no `$/` in an
#     argument, only the NQP/Rakudo cursor variable `$¢`, so the meaning
#     cannot be kept without it. Subrule arguments return in stage 10;
#   - the `if nqp::getcomp('nqp').backend.name ne 'moar'` branches, which
#     only skip assertions on other back-ends of NQP.
#   The `grammar` declarations and the `.parse` method itself return in
#   stage 10.
# Changed: the grammars are lexical named regexes (`my token`, `my regex`)
#   and `Grammar.parse('text')` is the anchored match
#   `'text' ~~ /^ <rule> /`, which, like the NQP method, starts at the
#   beginning of the text and does not demand that the whole text is used
#   (`~Trimmed.parse('abc', :rule<tail>)` is the prefix 'ab'). `:rule<x>`
#   became the name of the regex in the match. `:=` became `=`;
#   nqp::push became .push; `$¢.pos` became `$/.pos`;
#   nqp::elems($/[0]) became $/[0].elems and nqp::defined
#   became .defined, whose result is printed as 1 or 0 as the source does.

use Test;

plan(23);

my token abc-top { { ok(1, 'basic code assertion'); } }
'abc' ~~ /^ <abc-top> /;

my token bcd-top { $<bcd>=[.*] { is( $<bcd>, 'bcd', 'match in assertion' ); } }
'bcd' ~~ /^ <bcd-top> /;

my token cde-top { \d+ <?{ +$/ < 255}> cde }
ok( ?('123cde' ~~ /^ <cde-top> /),  'passes assertion, match after');
ok( !('1234cde' ~~ /^ <cde-top> /), 'fails assertion');
ok( ?('0cde' ~~ /^ <cde-top> /),    'passes assertion, match after');
ok( !('1234' ~~ /^ <cde-top> /),    'fails assertion');
ok( !('123' ~~ /^ <cde-top> /),     'fails regex after passing assertion');

my token def-top { \d+ <!{ +$/ < 255 }> def }
ok( !('123def' ~~ /^ <def-top> /),  'fails assertion');
ok( ?('1234def' ~~ /^ <def-top> /), 'passes assertion, text after');
ok( !('0def' ~~ /^ <def-top> /),    'fails assertion');
ok( !('1234' ~~ /^ <def-top> /),    'passes assertion, fails text after');
ok( ?('999def' ~~ /^ <def-top> /),  'passes assertion, text after');

# A block quantifier inside a subrule computes its limits when the
# subrule runs. Backtracking into that subrule restarts it, and the
# restarted subrule must honor the same limits.
my $n = 2;
my regex dq-pair { . ** {2} }
my regex dq-top     { (. ** {2})+ n }
my regex dq-lexical { (. ** {$n})+ n }
my regex dq-named   { <dq-pair>+ n }
my regex dq-two     { (x ** {2} . ** {2})+ n }
my regex dq-sep     { (<[a..z]> ** {2} % ',') ',b' }
my regex dq-sepex   { (a **? {2} % ',') $ }
# The captures of the rule called as <$name> inside the anchored match.
sub caps($m, $name) {
	return 'no match' unless $m;
	my $c = $m{$name}[0];
	return ~$c unless $c ~~ Positional;
	my @s;
	for $c { @s.push(~$_) }
	@s.join(",")
}
ok( !('burden' ~~ /^ <dq-top> /),
	'backtracking into a capture keeps the block quantifier exact count');
ok( !('burden' ~~ /^ <dq-lexical> /),
	'backtracking into a capture keeps a lexical block quantifier count');
ok( !('burden' ~~ /^ <dq-named> /),
	'backtracking into a named subrule keeps the block quantifier exact count');
ok( !('xxan' ~~ /^ <dq-two> /),
	'backtracking into a capture keeps the limits of each block quantifier in it');
ok( !('a,b' ~~ /^ <dq-sep> /),
	'backtracking into a capture keeps the block quantifier count with a separator');
is( caps('a,a' ~~ /^ <dq-sepex> /, 'dq-sepex'), 'a,a',
	'frugal block quantifier with a separator counts its first repetition once');

# Backtracking drops captures from the stack, and a code block that runs
# afterwards must see only the captures that remain.
my @seen;
my @empty;
my @alt;
my regex tr-top   { (\w)+ { @seen.push(~$/[0].elems) } bc }
my regex tr-tail  { (\w)+ <?{ my @c = $/[0]; ~@c[@c.elems - 1] eq 'b' }> }
my regex tr-empty { (\w)* { @empty.push(~$/[0].elems) } a }
my regex tr-alt   { [ (a) b | a ] { @alt.push($/[0].defined ?? '1' !! '0') } b }
'abc' ~~ /^ <tr-top> /;
is( @seen.join(','), '3,2,1',
	'a code block sees only the captures left after backtracking');
is( ~('abc' ~~ /^ <tr-tail> /), 'ab',
	'an assertion sees only the captures left after backtracking');
'ab' ~~ /^ <tr-empty> /;
is( @empty.join(','), '2,1,0',
	'a code block sees no captures after backtracking drops them all');
'ab' ~~ /^ <tr-alt> /;
is( @alt.join(','), '1,0',
	'a code block sees no capture after backtracking into another alternative');

# A quantifier limits block runs in the middle of the regex, so it must
# see the position the regex has reached.
my @limits;
my token sp-limits    {
	a ** { @limits.push(~$/.pos); 1 }
	b ** { @limits.push(~$/.pos); 1 }
}
'ab' ~~ /^ <sp-limits> /;
is( @limits.join(','), '0,1',
	'a quantifier limits block sees the current position');
