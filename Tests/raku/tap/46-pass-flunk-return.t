use Test;
plan 2;
my $r = pass 'p'; note $r;
$r = flunk 'f'; note $r;
