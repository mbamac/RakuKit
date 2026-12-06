say $*PROGRAM-NAME;
say $*PROGRAM.Str;
say $*PROGRAM ~~ IO::Path;
say $*PROGRAM.basename;
say $*PROGRAM.parent.Str;
$*PROGRAM-NAME = 'renamed';
say $*PROGRAM-NAME;
say $*PROGRAM.Str;
