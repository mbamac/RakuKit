use Test;
plan 2;
my $x = 5;
eval-lives-ok '$x', 'caller variable is not visible';
eval-dies-ok '$x', 'caller variable is not visible, dies';
