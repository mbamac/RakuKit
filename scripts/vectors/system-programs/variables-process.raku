say $*EXECUTABLE ~~ IO::Path;
say $*EXECUTABLE.is-absolute;
say $*EXECUTABLE-NAME eq $*EXECUTABLE.basename;
say $*TMPDIR ~~ IO::Path;
say $*TMPDIR.d;
say $*PROGRAM-NAME ~~ Str;
say $*PROGRAM ~~ IO::Path;
