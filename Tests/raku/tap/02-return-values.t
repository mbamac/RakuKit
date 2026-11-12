use Test;
plan 4;
my $r = ok 1; note $r;
$r = ok 0; note $r;
$r = is 1, 1; note $r;
$r = is 1, 2; note $r;
