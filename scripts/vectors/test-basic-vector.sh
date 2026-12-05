#!/bin/sh
# Reproduces the expected output files of the test of the module `Test`
# (Tests/RakuKitTests/SanityProgramTests.swift, 99-test-basic.t): the standard
# output and the standard error of the reference implementation for the
# program, in Tests/Vectors/sanity/99-test-basic.t.out and .err.
#
# The program is copied into a working directory inside t/ and run there by
# its relative name, so that the lines "# at FILE line N" name it the way the
# test of the tool does. The program says `use lib <lib>`, which makes the
# reference implementation create a directory `lib` in the working directory;
# that is why the working directory is not the directory of the project.
#
# Both front-ends of the reference implementation must agree on the output,
# the standard error and the exit code (0).
#
# Run from anywhere: scripts/vectors/test-basic-vector.sh

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
RAKU="$ROOT/tools/rakudo/bin/raku"
SOURCE="$ROOT/vendor/rakudo/t/01-sanity/99-test-basic.t"
TARGET="$ROOT/Tests/Vectors/sanity"
NAME=99-test-basic.t
LIMIT=60

if [ ! -x "$RAKU" ] || [ ! -f "$SOURCE" ]
then
	echo "test-basic-vector: reference implementation or program not found" >&2
	exit 1
fi

mkdir -p "$ROOT/t" "$TARGET"
WORK=$(mktemp -d "$ROOT/t/test-basic-vector.XXXXXX")
if [ -z "$WORK" ]
then
	echo "test-basic-vector: cannot create a working directory" >&2
	exit 1
fi
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/home"
cp "$SOURCE" "$WORK/$NAME"

cd "$WORK" || exit 1
for FRONTEND in 1 0
do
	HOME="$WORK/home" RAKU_LANGUAGE_VERSION=v6.d RAKUDO_RAKUAST=$FRONTEND \
		perl -e 'alarm shift; exec @ARGV' "$LIMIT" "$RAKU" "$NAME" \
		>"$WORK/out.$FRONTEND" 2>"$WORK/err.$FRONTEND"
	echo $? >"$WORK/code.$FRONTEND"
done

if [ "$(cat "$WORK/code.1")" != 0 ] || [ "$(cat "$WORK/code.0")" != 0 ]
then
	echo "test-basic-vector: non-zero exit code" >&2
	exit 1
fi
if ! cmp -s "$WORK/out.1" "$WORK/out.0" || ! cmp -s "$WORK/err.1" "$WORK/err.0"
then
	echo "test-basic-vector: the front-ends disagree" >&2
	exit 1
fi
cp "$WORK/out.1" "$TARGET/$NAME.out"
cp "$WORK/err.1" "$TARGET/$NAME.err"
