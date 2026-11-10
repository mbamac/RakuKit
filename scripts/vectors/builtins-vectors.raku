# Reproduces expected values of the RakuKitBuiltins unit tests: string
# succ/pred, numification values and failures, warnings of undefined values,
# bitwise and division edge cases.
# Run: RAKU_LANGUAGE_VERSION=v6.d tools/rakudo/bin/raku scripts/vectors/builtins-vectors.raku 2>&1
sub show($label, &code) {
	my $r = try code();
	if $! { say "$label => DIES: {$!.message.lines[0]}" }
	else { say "$label => {$r.raku} ({$r.^name})" }
}

say '## succ/pred';
for 'a', 'z', 'az', 'zz', 'Zz', 'Az', 'zZ', 'A', 'Z', '0', '9', '99', 'a0', 'a9', 'z9', 'aZ9', 'Zz9', '-9', 'a-', '...9',
	'a.b.c', 'foo.txt', 'ab.cd', '99.9', 'a-z', 'x-1', '', ' ', 'A9', 'Zz.9' -> $s {
	show "succ {$s.raku}", { $s.succ };
	show "pred {$s.raku}", { $s.pred };
}
show 'True.succ', { True.succ };
show 'False.succ', { False.succ };
show 'True.pred', { True.pred };
show 'False.pred', { False.pred };

say '## numify';
for '-NaN', '+NaN', '1.e3', '1e_3', '1_e3', '  12abc ', '1E3', "\x2212" ~ '5', '-0b101', '0_1', 'Inf ', '1e3_0', '1.5e3',
	'9223372036854775807', '-9223372036854775808', '9223372036854775808', '-9223372036854775809', '99999999999999999999',
	'0x1.8', '1.5', '.5', '1/2', '+Inf', '-Inf', '0x7FFFFFFFFFFFFFFF', '0xFFFFFFFFFFFFFFFF', '1e-3', '2.5E-2', '0b', '0d',
	'--1', '+-1', '1e+3', '1e3 ', '0x0a_b' -> $s {
	show "+{$s.raku}", { +$s };
}
for ':16<FF>', '-:16<FF>', '+:16<FF>', ' :2<1_01> ', ':36<Zz>', ':0016<FF>', ':16<F_F>', ':16<1e3>',
	':16<FF.8>', ':10<1E3>', ':16[15,15]' -> $s {
	show "+{$s.raku}", { +$s };
}
for '-NaN', '1.e3', '1e_3', '1_e3', '  12abc ', '--1', '+-1' -> $s {
	my $r = try +$s;
	say "msg {$s.raku} => {($!.message // '').lines[0]}" if $!;
}

say '## undefined values';
show 'Mu.Numeric', { Mu.Numeric };
show 'Any.Numeric', { Any.Numeric };
show 'Cool.Numeric', { Cool.Numeric };
show 'Int.Numeric', { Int.Numeric };
show 'Num.Numeric', { Num.Numeric };
show 'Str.Numeric', { Str.Numeric };
show 'Bool.Numeric', { Bool.Numeric };
show 'Nil.Numeric', { Nil.Numeric };
show '+Int', { +Int };
show '+Nil', { +Nil };
class Foo {}
show 'Foo.new.gist', { Foo.new.gist };
show 'Foo.new.Bool', { Foo.new.Bool };
show 'Foo.new.Numeric', { Foo.new.Numeric };

say '## integer operators';
show '5.7e0 +| 0', { 5.7e0 +| 0 };
show '-5.7e0 +& -1', { -5.7e0 +& -1 };
show 'Inf +| 1', { Inf +| 1 };
show '-Inf +| 1', { -Inf +| 1 };
show 'NaN +| 1', { NaN +| 1 };
show '"7" div 2', { "7" div 2 };
show '7e0 div 2', { 7e0 div 2 };
show '7 div 0', { 7 div 0 };
show '7 mod 0', { 7 mod 0 };
show '5.5e0 mod 2', { 5.5e0 mod 2 };
show '3 +> -2', { 3 +> -2 };
show '-1 +> 100', { -1 +> 100 };
show 'abs(-0e0)', { abs(-0e0) };
show 'abs("-3")', { abs("-3") };
show 'abs(-2.5e0)', { abs(-2.5e0) };
show '(-2) ** 63', { (-2) ** 63 };
show '2 ** 62', { 2 ** 62 };
show '1 +< 62', { 1 +< 62 };
show '1 +< 63', { 1 +< 63 };
show '-1 +< 63', { -1 +< 63 };
show '2e0 ** 3', { 2e0 ** 3 };
show '2 ** 3e0', { 2 ** 3e0 };
show '2e0 ** 63', { 2e0 ** 63 };
show '9223372036854775807 div -1', { 9223372036854775807 div -1 };
show '-9223372036854775808 div -1', { -9223372036854775808 div -1 };
show '-9223372036854775808 mod -1', { -9223372036854775808 mod -1 };
show '-7 mod 3', { -7 mod 3 };
show '7 mod -3', { 7 mod -3 };
show '-7 mod -3', { -7 mod -3 };
show '5 +^ 5', { 5 +^ 5 };
show '-1 +^ 1', { -1 +^ 1 };
show '"12" +| "3"', { "12" +| "3" };
show '1e19 +| 0', { 1e19 +| 0 };

say '## string comparisons';
show "'e\x[301]' eq 'é'", { "e\x[301]" eq 'é' };
show "'é' gt 'f'", { 'é' gt 'f' };
show "'a' lt 'ab'", { 'a' lt 'ab' };
show "'' lt 'a'", { '' lt 'a' };
show "'a' le 'a'", { 'a' le 'a' };
show "'b' ge 'a'", { 'b' ge 'a' };
show "'a' ne 'a'", { 'a' ne 'a' };
show "True eq 'True'", { True eq 'True' };
show "1.5e0 eq '1.5'", { 1.5e0 eq '1.5' };
show "10 lt 9", { 10 lt 9 };
show "'Z' lt 'a'", { 'Z' lt 'a' };
show "~(-0e0)", { ~(-0e0) };
show "~True", { ~True };
show "~42", { ~42 };
show "so Foo", { so Foo };

say '## num forms';
.Str.say for 5e-324, 1.7976931348623157e+308, 9999999999999998e0, -1e16, -0.00012e0, 2e0 ** 63, 12345678901234567e0, 1e16, 9.9e-5, 0.1e0 + 0.2e0, -0e0, 123456789012345e0;
