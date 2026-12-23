#!/bin/sh
# compare.sh - run Raku scripts in the reference Rakudo and in rakukit, then
# compare standard output and exit status. Standard error is saved next to the
# other results but never compared: diagnostics are free to differ.
#
# Usage: compare.sh [-l] [-q] [-t seconds] [-C dir] [-o dir] script...
#
#   -l          run Rakudo with its legacy front-end (RAKUDO_RAKUAST=0); use it
#               to tell a quirk of the default front-end from language behaviour
#   -q          quiet: no excerpt of the differences
#   -t seconds  time limit for a single run (default 300)
#   -C dir      change to dir first; script paths are then relative to dir
#   -o dir      where results are kept (default: t/compare in the project)
#
# Environment:
#   RAKU     reference interpreter (default: tools/rakudo/bin/raku in the project)
#   RAKUKIT  interpreter under test (default: .build/debug/rakuswift in the project)
#
# Exit status: 0 - every script behaved identically, 1 - at least one differed,
# 2 - wrong usage, missing interpreter or missing script.
#
# Both interpreters get the same script path, working directory and environment,
# an empty standard input and a private HOME, so output that mentions the path
# (TODO diagnostics of the Test module) or the home directory still matches.
# The language version is pinned to 6.d; a "use v6.x" line inside a script wins
# over that. Every run has its own process group; when the time limit passes the
# whole group is stopped (TERM, then KILL), never anything outside it. The same
# happens to a run that needs more memory than RUN_LIMITED_MEMORY allows (see
# run-limited.pl).

# The script lives one level below the project root, here and in RakuKit.
ROOT=$(cd "$(dirname "$0")/.." && pwd) || exit 2

RAKU=${RAKU:-$ROOT/tools/rakudo/bin/raku}
RAKUKIT=${RAKUKIT:-$ROOT/.build/debug/rakuswift}
OUT=$ROOT/t/compare
LIMIT=300
LEGACY=0
QUIET=0
WORKDIR=

usage() {
	echo "usage: compare.sh [-l] [-q] [-t seconds] [-C dir] [-o dir] script..."
}

# Paths given relative to the starting directory must survive -C.
absolute() {
	case $1 in
	/*)
		printf '%s\n' "$1"
		;;
	*/*)
		printf '%s/%s\n' "$PWD" "$1"
		;;
	*)
		command -v "$1" || printf '%s\n' "$1"
		;;
	esac
}

while getopts lqt:C:o:h OPT
do
	case $OPT in
	l)
		LEGACY=1
		;;
	q)
		QUIET=1
		;;
	t)
		LIMIT=$OPTARG
		;;
	C)
		WORKDIR=$OPTARG
		;;
	o)
		OUT=$OPTARG
		;;
	h)
		usage
		exit 0
		;;
	*)
		usage >&2
		exit 2
		;;
	esac
done
shift $((OPTIND - 1))

if [ $# -eq 0 ]
then
	usage >&2
	exit 2
fi

case $LIMIT in
''|*[!0-9]*)
	echo "compare.sh: the time limit must be a number of seconds" >&2
	exit 2
	;;
esac

RAKU=$(absolute "$RAKU")
RAKUKIT=$(absolute "$RAKUKIT")
for TOOL in "$RAKU" "$RAKUKIT"
do
	if [ ! -x "$TOOL" ]
	then
		echo "compare.sh: no interpreter at $TOOL" >&2
		exit 2
	fi
done

mkdir -p "$OUT/home" || exit 2
OUT=$(cd "$OUT" && pwd) || exit 2

if [ -n "$WORKDIR" ]
then
	cd "$WORKDIR" || exit 2
fi

# Rakudo picks its front-end from one variable; set or clear it here so that a
# value inherited from the caller cannot change which front-end answers.
if [ "$LEGACY" -eq 1 ]
then
	RAKUDO_RAKUAST=0
	export RAKUDO_RAKUAST
else
	unset RAKUDO_RAKUAST
fi
RAKU_LANGUAGE_VERSION=v6.d
export RAKU_LANGUAGE_VERSION

# run LABEL DIR INTERPRETER SCRIPT - leaves DIR/LABEL.out, .err and .code.
# run-limited.pl starts the interpreter in its own process group and, when the
# time limit passes, stops the whole group (exit status 142), so processes that
# the script spawned do not outlive it. HOME changes only for the interpreter.
run() {
	perl "$ROOT/scripts/run-limited.pl" "$LIMIT" "$OUT/home" "$3" "$4" \
		> "$2/$1.out" 2> "$2/$1.err" < /dev/null
	echo $? > "$2/$1.code"
}

describe() {
	if [ "$1" -eq 142 ]
	then
		echo "timeout"
	elif [ "$1" -eq 140 ]
	then
		echo "memory limit"
	else
		echo "$1"
	fi
}

TOTAL=0
SAME=0
STATUS=0

for SCRIPT in "$@"
do
	if [ ! -f "$SCRIPT" ]
	then
		echo "compare.sh: no script at $SCRIPT" >&2
		STATUS=2
		continue
	fi
	TOTAL=$((TOTAL + 1))
	DIR=$OUT/$(printf '%s' "$SCRIPT" | tr '/' '_')
	mkdir -p "$DIR" || exit 2

	run rakudo "$DIR" "$RAKU" "$SCRIPT"
	run rakukit "$DIR" "$RAKUKIT" "$SCRIPT"
	WANT=$(cat "$DIR/rakudo.code")
	GOT=$(cat "$DIR/rakukit.code")

	WHAT=
	if ! cmp -s "$DIR/rakudo.out" "$DIR/rakukit.out"
	then
		WHAT="stdout differs"
	fi
	if [ "$WANT" != "$GOT" ]
	then
		WHAT="${WHAT:+$WHAT; }exit $(describe "$WANT") in rakudo, $(describe "$GOT") in rakukit"
	fi

	if [ -z "$WHAT" ]
	then
		SAME=$((SAME + 1))
		echo "ok    $SCRIPT"
		continue
	fi
	if [ "$STATUS" -eq 0 ]
	then
		STATUS=1
	fi
	echo "DIFF  $SCRIPT: $WHAT"
	if [ "$QUIET" -eq 0 ]
	then
		diff "$DIR/rakudo.out" "$DIR/rakukit.out" | head -n 20 | sed 's/^/      /'
		echo "      results: $DIR"
	fi
done

echo "compared $TOTAL: $SAME identical, $((TOTAL - SAME)) different"
exit "$STATUS"
