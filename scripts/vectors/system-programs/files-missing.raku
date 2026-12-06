try { slurp('nope.txt'); say 'no error'; CATCH { default { say .^name; say .message.contains('No such file'); say .message.contains('nope.txt') } } }
my $r = spurt('nodir/x.txt', 'a');
say $r ~~ Failure;
say $r.exception.^name;
say $r.exception.message.starts-with('Failed to open file');
