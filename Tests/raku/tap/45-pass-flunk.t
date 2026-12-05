use Test;
plan 5;
pass 'pass with desc';
pass;
flunk 'flunk with desc';
flunk;
my $r = flunk 'value'; note $r;
