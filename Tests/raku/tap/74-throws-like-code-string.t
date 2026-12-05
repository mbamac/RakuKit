use Test;
plan 3;
throws-like 'die "boom"', X::AdHoc, 'string code';
throws-like 'die "boom"', X::AdHoc, payload => 'boom';
throws-like '1 1', X::Syntax::Confused, 'syntax error in string';
