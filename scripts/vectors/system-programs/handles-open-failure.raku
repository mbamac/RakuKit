my $o = open 'nope.txt';
say $o ~~ Failure;
say $o.exception.^name;
say $o.exception.message.starts-with('Failed to open file');
mkdir 'sub';
my $d = open 'sub', :w;
say $d ~~ Failure;
say $d.exception.^name;
