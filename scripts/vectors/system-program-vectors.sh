#!/bin/sh
# Runs the programs of scripts/vectors/system-programs/ in Rakudo (both
# front-ends), each in a directory of its own below t/, and prints what each
# prints. Tests/RakuKitTests/System*ProgramTests.swift hold the same programs
# with the output they expect; this script is how those expectations were
# produced and how to check them again. A program NAME.raku reads the
# standard input from NAME.in when that file is there.
#
# Usage: scripts/vectors/system-program-vectors.sh [name...]
# Without names every program runs. Every run is limited to 60 seconds.

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
PROGRAMS=$ROOT/scripts/vectors/system-programs
WORK=$ROOT/t/agents/test-writer/e12/vectors
RAKU=$ROOT/tools/rakudo/bin/raku
LIMITED=$ROOT/scripts/run-limited.pl

if [ $# -gt 0 ]
then
	NAMES="$*"
else
	NAMES=$(cd "$PROGRAMS" && ls *.raku | sed 's/\.raku$//')
fi

mkdir -p "$WORK/home"

for NAME in $NAMES
do
	for MODE in ast old
	do
		if [ "$MODE" = old ]
		then
			AST=0
		else
			AST=1
		fi
		DIR=$WORK/$NAME-$MODE
		rm -rf "$DIR"
		mkdir -p "$DIR"
		INPUT=/dev/null
		if [ -f "$PROGRAMS/$NAME.in" ]
		then
			INPUT=$PROGRAMS/$NAME.in
		fi
		echo "=== $NAME ($MODE)"
		(
			cd "$DIR" || exit 1
			RAKU_LANGUAGE_VERSION=v6.d RAKUDO_RAKUAST=$AST \
				perl "$LIMITED" 60 "$WORK/home" "$RAKU" "$PROGRAMS/$NAME.raku" < "$INPUT" 2>&1
			echo "exit=$?"
		)
	done
done
