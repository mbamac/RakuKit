use Test;
plan 2;
my $r = lives-ok { 1 }; note $r;
$r = lives-ok { die 'x' }; note $r;
