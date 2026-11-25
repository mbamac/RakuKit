# Source: vendor/nqp/t/nqp/119-lookbehind.t
# License: Artistic 2.0
# Omitted: nothing.
# Changed: the grammars are lexical named regexes (`my token`) and
#   `Grammar.parse('text')` is the anchored match `'text' ~~ /^ <rule> /`,
#   which, like the NQP method, starts at the beginning of the text and does
#   not demand that the whole text is used. `:=` became `=`.
# Expected values come from the semantics of the source (NQP), not from
#   Rakudo. A lookbehind with a subrule, `<?after <&ab>>`, matches the
#   subrule in the normal direction against the text that ends at the
#   current position. Rakudo (both front-ends) instead applies the subrule
#   to the reversed text, so it passes only assertions 6, 11 and 12 and
#   fails 1, 2, 3, 4, 5, 7, 8, 9 and 10 (the same ones, for the same reason,
#   as with the grammar form of the source). The lexical regex is called as
#   `<&ab>`, because `<.ab>` looks for a method. This file is therefore not
#   compared with Rakudo.

use Test;

plan(12);

# Lookbehind is compiled by reversing its pattern and matching against the
# reversed target.  Pattern nodes whose compiled bodies always match
# left-to-right (subrule calls, and zero-width checks other than anchors)
# cannot be reversed that way, so lookbehinds containing them scan for a
# match that ends at the current position instead.

my token ab  { ab }

my token subrule-top { .. <?after <&ab>> .* }
ok( ?('abba' ~~ /^ <subrule-top> /), 'lookbehind calling a subrule matches the text behind');
ok( !('baab' ~~ /^ <subrule-top> /), 'lookbehind calling a subrule fails on other text behind');

my token subrule-neg-top { .. <!after <&ab>> .* }
ok( ?('baab' ~~ /^ <subrule-neg-top> /), 'negated lookbehind with a subrule matches when the subrule cannot end here');
ok( !('abba' ~~ /^ <subrule-neg-top> /), 'negated lookbehind with a subrule fails when the subrule ends here');

my token anchor-top { .* <?after ^ <&ab>> .* }
ok( ?('ab' ~~ /^ <anchor-top> /),  'anchor inside a scanning lookbehind holds at the start of the target');
ok( !('xab' ~~ /^ <anchor-top> /), 'anchor inside a scanning lookbehind fails away from the start');

my token peek-top { ab <?after a <?[b]> b> }
ok( ?('ab' ~~ /^ <peek-top> /), 'zero-width peek inside a lookbehind checks the character ahead');

my token peek-wrong-top { ab <?after a <?[a]> b> }
ok( !('ab' ~~ /^ <peek-wrong-top> /), 'zero-width peek inside a lookbehind does not check the character behind');

my token capture-top { .. <after <&ab>> .* }
my $m = 'abba' ~~ /^ <capture-top> /;
ok( ?$m, 'capturing lookbehind with a subrule matches');
ok( $m<capture-top><after>.defined && $m<capture-top><after>.from == 2 && $m<capture-top><after>.pos == 2, 'capturing lookbehind produces a zero-width match at the current position');

my token flip-top { ... <after a+ b> }
$m = 'aab' ~~ /^ <flip-top> /;
ok( ?$m, 'capturing lookbehind on the flipped-match path matches');
ok( $m<flip-top><after>.defined && $m<flip-top><after>.from == 3 && $m<flip-top><after>.pos == 3, 'flipped-match capturing lookbehind also produces a zero-width match at the current position');
