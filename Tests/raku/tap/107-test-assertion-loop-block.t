use Test;
plan 3;
sub each-check(@values) is test-assertion {
	for @values -> $v {
		ok $v, "value $v";
	}
}
each-check((1, 0, 2));
