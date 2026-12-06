say spurt('c.txt', 'x', :createonly);
my $c = spurt('c.txt', 'y', :createonly);
say $c ~~ Failure;
say $c.exception.^name;
say slurp('c.txt');
