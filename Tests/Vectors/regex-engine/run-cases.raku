# Prints, for every program in the file given as the first argument, the
# program and the value it gives, the way the regex engine tests expect it
# (`.raku` of the value; a failed match shows as `Any` because the value is
# kept in a variable first). Run with a limit on the time, from a directory
# that may hold a cache of precompiled code:
#
#   cd <scratch directory>
#   HOME=$PWD RAKU_LANGUAGE_VERSION=v6.d timeout 120 raku run-cases.raku cases.txt
use MONKEY-SEE-NO-EVAL;

sub MAIN(Str $file) {
	for $file.IO.lines -> $code {
		next if !$code.trim || $code.starts-with('#');
		my $value = try EVAL $code;
		my $shown = $! ?? "ERR " ~ $!.^name ~ ": " ~ $!.message.lines[0] !! $value.raku;
		say $code, "\t=> ", $shown.subst("\n", '\n', :g);
	}
}
