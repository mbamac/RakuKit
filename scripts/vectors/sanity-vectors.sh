#!/bin/sh
# Reproduces the expected output files of the sanity-program tests
# (Tests/RakuKitTests/SanityProgramTests.swift): the standard output of the
# reference implementation for each sanity program, one file per program in
# Tests/Vectors/sanity/.
#
# Both front-ends of the reference implementation must agree on the output
# and the exit code, and the program must write nothing to its standard
# error; otherwise the script stops without writing that file.
#
# Run from anywhere: scripts/vectors/sanity-vectors.sh

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
RAKU="$ROOT/tools/rakudo/bin/raku"
SOURCES="$ROOT/vendor/rakudo/t/01-sanity"
TARGET="$ROOT/Tests/Vectors/sanity"
PROGRAMS="11-tap.t 01-literals.t 19-say.t 12-counter.t 02-op-math.t 04-op-cmp.t 13-equal.t 03-op-logic.t 14-if.t 05-var.t 06-op-inplace.t 07-op-string.t 15-sub.t 18-simple-multisubs.t 20-defined.t 16-eqv.t 17-isa.t 08-var-array.t 21-try.t 09-end-blocks.t 10-regex.t"
LIMIT=20

WORK=$(mktemp -d "${TMPDIR:-/tmp}/sanity-vectors.XXXXXX")
if [ -z "$WORK" ]
then
	echo "sanity-vectors: cannot create a working directory" >&2
	exit 1
fi
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/home" "$TARGET"

if [ ! -x "$RAKU" ]
then
	echo "sanity-vectors: reference implementation not found: $RAKU" >&2
	exit 1
fi

STATUS=0
for PROGRAM in $PROGRAMS
do
	FILE="$SOURCES/$PROGRAM"
	if [ ! -f "$FILE" ]
	then
		echo "sanity-vectors: missing program: $FILE" >&2
		STATUS=1
		continue
	fi
	for FRONTEND in 1 0
	do
		HOME="$WORK/home" RAKU_LANGUAGE_VERSION=v6.d RAKUDO_RAKUAST=$FRONTEND \
			perl -e 'alarm shift; exec @ARGV' "$LIMIT" "$RAKU" "$FILE" \
			>"$WORK/out.$FRONTEND" 2>"$WORK/err.$FRONTEND"
		echo $? >"$WORK/code.$FRONTEND"
	done
	if [ "$(cat "$WORK/code.1")" != 0 ] || [ "$(cat "$WORK/code.0")" != 0 ]
	then
		echo "sanity-vectors: $PROGRAM: non-zero exit code" >&2
		STATUS=1
		continue
	fi
	if [ -s "$WORK/err.1" ] || [ -s "$WORK/err.0" ]
	then
		echo "sanity-vectors: $PROGRAM: output on the standard error" >&2
		STATUS=1
		continue
	fi
	if ! cmp -s "$WORK/out.1" "$WORK/out.0"
	then
		echo "sanity-vectors: $PROGRAM: the front-ends disagree" >&2
		STATUS=1
		continue
	fi
	cp "$WORK/out.1" "$TARGET/$PROGRAM.out"
done
exit $STATUS
