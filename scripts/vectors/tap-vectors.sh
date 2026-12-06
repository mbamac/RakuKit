#!/bin/sh
# Reproduces the files in Tests/raku/tap/: the programs of the Test module
# with the standard output, the standard error and the exit code the
# reference implementation gives them.
#
# usage: scripts/vectors/tap-vectors.sh
#
# Splits scripts/vectors/tap/programs.tap (blocks that start with a line
# "### name") into NN-name.t, runs each as a relative path from the target
# directory under the reference implementation, language version 6.d, with a
# 20 second limit, and writes NN-name.out (standard output), NN-name.err
# (standard error) and NN-name.rc (exit code). The working directory of the
# run is the target directory inside the project, so that the standard error
# shows the relative path of the program, and the directory of the project in
# the standard error is replaced by <PROJECT>; the home directory is a scratch one
# inside t/, so that no cache of precompiled modules lands in the project.
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
RAKU=$ROOT/tools/rakudo/bin/raku
# TAP_VECTORS_TARGET redirects the output, to compare it with the files kept.
TARGET=${TAP_VECTORS_TARGET:-$ROOT/Tests/raku/tap}
SOURCE=$ROOT/scripts/vectors/tap/programs.tap
SCRATCH=$ROOT/t/tap-vectors-home
if [ ! -x "$RAKU" ]
then
	echo "tap-vectors: reference implementation not found: $RAKU" >&2
	exit 2
fi
mkdir -p "$SCRATCH" "$TARGET"
export HOME=$SCRATCH
export RAKU_LANGUAGE_VERSION=v6.d
cd "$TARGET" || exit 2
rm -f [0-9]*-*.t [0-9]*-*.out [0-9]*-*.err [0-9]*-*.rc
awk '
/^### / { N++; F = sprintf("%02d-%s.t", N, substr($0, 5)); next }
N > 0 { print >> F; close(F) }
' "$SOURCE"
for PROGRAM in [0-9]*-*.t
do
	BASE=${PROGRAM%.t}
	perl "$ROOT/scripts/run-limited.pl" 20 "$HOME" "$RAKU" "$PROGRAM" >"$BASE.out" 2>"$BASE.err.raw" </dev/null
	echo $? >"$BASE.rc"
	# The trace of an exception names files of the reference implementation
	# by their full path; the directory of the project is written as a fixed
	# mark, so that no path of a private directory is kept.
	sed "s|$ROOT|<PROJECT>|g" "$BASE.err.raw" >"$BASE.err"
	rm -f "$BASE.err.raw"
done
