use Test;
plan 3;
throws-like { die 'boom' }, X::AdHoc, 'block dies with X::AdHoc';
throws-like { X::AdHoc.new(payload => 'p').throw }, X::AdHoc;
my $zero = 0;
throws-like { (1 div $zero).Int },X::Numeric::DivideByZero, 'division by zero';
