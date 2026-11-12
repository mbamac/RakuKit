use Test;
plan 2;
my $r = dies-ok { die 'x' }; note $r;
$r = dies-ok { 1 }; note $r;
