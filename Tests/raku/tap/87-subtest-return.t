use Test;
plan 2;
my $r = subtest 'passes', { plan 1; ok 1 }; note $r;
subtest 'fails', { plan 1; ok 0 };
