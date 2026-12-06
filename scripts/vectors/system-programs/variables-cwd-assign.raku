mkdir 'sub';
$*CWD = 'sub';
say $*CWD ~~ IO::Path;
say $*CWD.basename;
