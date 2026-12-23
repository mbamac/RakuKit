#!/bin/sh
# roast-run.sh - prepare the Roast copy, run test files in rakukit and count
# their TAP output.
#
# Usage: roast-run.sh [-S] [-a] [-t seconds] [-o dir] [-s dir] [-d dir]
#                     [-f dir] [-l file] [-p file] [-h] file-or-stage...
#
#   file-or-stage  a test file (path relative to the Roast root, with or
#                  without .t) or a stage number: the files that the chapter of
#                  that stage in the specification lists
#   -a             every file of spectest.rakukit (the passing ones)
#   -S             include files marked "stress" (a dagger in the stage lists,
#                  a "stress" comment in spectest.rakukit) when files are chosen
#                  by stage or by -a; files named explicitly always run
#   -p file        specification with the stage chapters (default: prompt.md)
#   -t seconds     time limit for a single file (default 300)
#   -o dir         where results are kept (default: t/roast-run in the project)
#   -s dir         Roast source tree (default: vendor/roast)
#   -d dir         prepared copy; files run from its root (default: t/roast)
#   -f dir         marker overlays (default: roast-fudge)
#   -l file        list of passing files, for -a (default: spectest.rakukit)
#
# Environment:
#   RAKUKIT  interpreter under test (default: .build/debug/rakuswift)
#
# A file passes when the interpreter exits with status 0, the plan is met
# exactly and no "not ok" lacks "# TODO". Exit status: 0 - every file passed,
# 1 - at least one failed, 2 - wrong usage, missing interpreter, missing list
# or a failed preparation (for instance an overlay anchor that does not exist).
#
# Every file gets an empty standard input and a private HOME, and runs in its
# own process group. The status of a run stopped by the time limit is 142 and is
# reported as a timeout; the whole group is then stopped (TERM, then KILL), so
# processes that the test spawned do not stay behind. Only processes that this
# script started are ever stopped. A run that needs more memory than
# RUN_LIMITED_MEMORY allows (see run-limited.pl) is stopped with status 140 and
# reported as "memory limit".
#
# When files fail, the last line counts the failures by class: compile (the
# compiler's "===SORRY!===" on standard error and no TAP), execution (nonzero
# exit status without a failed assertion, or the memory limit), assertions or
# plan (a "not ok", a plan that is not met, a missing plan, a bail out) and
# timeout. The prepared
# copy is incremental: an up-to-date copy of Roast is not copied again.

# The script lives one level below the project root.
ROOT=$(cd "$(dirname "$0")/.." && pwd) || exit 2

RAKUKIT=${RAKUKIT:-$ROOT/.build/debug/rakuswift}
SOURCE=$ROOT/vendor/roast
DEST=$ROOT/t/roast
OVERLAYS=$ROOT/roast-fudge
LIST=$ROOT/spectest.rakukit
SPEC=$ROOT/prompt.md
OUT=$ROOT/t/roast-run
LIMIT=300
STRESS=0
ALL=0

usage() {
	echo "usage: roast-run.sh [-S] [-a] [-t seconds] [-o dir] [-s dir] [-d dir] [-f dir] [-l file] [-p file] file-or-stage..."
}

help() {
	echo "roast-run.sh prepares the Roast copy, runs test files in rakukit and counts their TAP."
	echo
	usage
	echo
	sed -n '/^#   file-or-stage/,/^# copy is incremental/p' "$0" | sed 's/^# \{0,1\}//'
}

# Paths given relative to the starting directory must survive cd.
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

if [ "${1:-}" = "--help" ]
then
	help
	exit 0
fi

while getopts Sat:o:s:d:f:l:p:h OPT
do
	case $OPT in
	S)
		STRESS=1
		;;
	a)
		ALL=1
		;;
	t)
		LIMIT=$OPTARG
		;;
	o)
		OUT=$OPTARG
		;;
	s)
		SOURCE=$OPTARG
		;;
	d)
		DEST=$OPTARG
		;;
	f)
		OVERLAYS=$OPTARG
		;;
	l)
		LIST=$OPTARG
		;;
	p)
		SPEC=$OPTARG
		;;
	h)
		help
		exit 0
		;;
	*)
		usage >&2
		exit 2
		;;
	esac
done
shift $((OPTIND - 1))

if [ $# -eq 0 ] && [ "$ALL" -eq 0 ]
then
	usage >&2
	exit 2
fi

case $LIMIT in
''|*[!0-9]*)
	echo "roast-run.sh: the time limit must be a number of seconds" >&2
	exit 2
	;;
esac

RAKUKIT=$(absolute "$RAKUKIT")
if [ ! -x "$RAKUKIT" ]
then
	echo "roast-run.sh: no interpreter at $RAKUKIT" >&2
	exit 2
fi

mkdir -p "$OUT/home" || exit 2
OUT=$(cd "$OUT" && pwd) || exit 2

STRESSFLAG=
if [ "$STRESS" -eq 1 ]
then
	STRESSFLAG=--stress
fi

# select_list - paths from the list of passing files, without the "stress"
# ones unless -S. The comment after "#" carries the markers "stress", "slow".
select_list() {
	awk -v STRESS="$STRESS" '
		{
			LINE = $0
			COMMENT = ""
			POS = index(LINE, "#")
			if (POS > 0) {
				COMMENT = substr(LINE, POS + 1)
				LINE = substr(LINE, 1, POS - 1)
			}
			split(LINE, FIELDS)
			if (FIELDS[1] == "") {
				next
			}
			if (STRESS == 0 && COMMENT ~ /(^|[^a-z])stress([^a-z]|$)/) {
				next
			}
			print FIELDS[1]
		}
	' "$LIST"
}

REQUESTED=$OUT/requested.list
: > "$REQUESTED" || exit 2

if [ "$ALL" -eq 1 ]
then
	if [ ! -f "$LIST" ]
	then
		echo "roast-run.sh: no list at $LIST" >&2
		exit 2
	fi
	select_list >> "$REQUESTED"
fi

for ARG in "$@"
do
	case $ARG in
	''|*[!0-9]*)
		printf '%s\n' "${ARG%.t}.t" >> "$REQUESTED"
		;;
	*)
		STAGE=$(awk -v S="$ARG" 'BEGIN { print S + 0 }')
		BEFORE=$(wc -l < "$REQUESTED")
		if ! perl "$ROOT/scripts/roast-stage-files.pl" --prompt "$SPEC" --stage "$STAGE" $STRESSFLAG \
			>> "$REQUESTED"
		then
			echo "roast-run.sh: cannot read the stages from $SPEC" >&2
			exit 2
		fi
		AFTER=$(wc -l < "$REQUESTED")
		if [ "$BEFORE" -eq "$AFTER" ]
		then
			echo "roast-run.sh: no files for stage $STAGE in $SPEC" >&2
			exit 2
		fi
		;;
	esac
done

if [ ! -s "$REQUESTED" ]
then
	echo "roast-run.sh: nothing to run" >&2
	exit 2
fi

MAP=$OUT/prepared.map
if ! perl "$ROOT/scripts/roast-prepare.pl" --source "$SOURCE" --dest "$DEST" \
	--overlays "$OVERLAYS" --files "$REQUESTED" --map > "$MAP"
then
	echo "roast-run.sh: preparation failed" >&2
	exit 2
fi

# A file runs from the root of the copy: encoding tests open files by
# relative path.
cd "$DEST" || exit 2

# Roast does not set the language version; the interpreter's default applies.
# run-limited.pl starts the interpreter in its own process group and, when the
# time limit passes, stops the whole group (exit status 142), so processes that
# a test spawned do not outlive it. HOME changes only for the interpreter.
run() {
	perl "$ROOT/scripts/run-limited.pl" "$LIMIT" "$OUT/home" "$RAKUKIT" "$2" \
		> "$1/out" 2> "$1/err" < /dev/null
	echo $? > "$1/code"
}

# tap DIR - prints "plan ok not-ok todo bail" counted from DIR/out; the plan is
# -1 when there is none. Only lines in column 0 count: subtests are indented.
tap() {
	awk '
		BEGIN { PLAN = -1; OK = 0; BAD = 0; TODO = 0; BAIL = 0 }
		/^1\.\.[0-9]+/ { PLAN = substr($0, 4) + 0 }
		/^ok [0-9]+/ { OK++ }
		/^not ok [0-9]+/ {
			if (toupper($0) ~ /#[ \t]*TODO/) {
				TODO++
			} else {
				BAD++
			}
		}
		/^Bail out!/ { BAIL = 1 }
		END { print PLAN, OK, BAD, TODO, BAIL }
	' "$1/out"
}

TAB=$(printf '\t')
TOTAL=0
PASSED=0
TESTS=0
TODOS=0
N_COMPILE=0
N_EXEC=0
N_ASSERT=0
N_TIMEOUT=0

while IFS=$TAB read -r TEST RUNFILE
do
	TOTAL=$((TOTAL + 1))
	DIR=$OUT/$(printf '%s' "$TEST" | tr '/' '_')
	mkdir -p "$DIR" || exit 2

	run "$DIR" "$RUNFILE"
	CODE=$(cat "$DIR/code")
	set -- $(tap "$DIR")
	PLAN=$1
	OKS=$2
	BAD=$3
	TODO=$4
	BAIL=$5
	RAN=$((OKS + BAD + TODO))

	WHAT=
	if [ "$CODE" -eq 142 ]
	then
		WHAT=timeout
	elif [ "$CODE" -eq 140 ]
	then
		WHAT="memory limit"
	else
		if [ "$CODE" -ne 0 ]
		then
			WHAT="exit $CODE"
		fi
		if [ "$PLAN" -lt 0 ]
		then
			WHAT="${WHAT:+$WHAT; }no plan"
		elif [ "$PLAN" -ne "$RAN" ]
		then
			WHAT="${WHAT:+$WHAT; }planned $PLAN, ran $RAN"
		fi
		if [ "$BAD" -gt 0 ]
		then
			WHAT="${WHAT:+$WHAT; }$BAD not ok"
		fi
		if [ "$BAIL" -eq 1 ]
		then
			WHAT="${WHAT:+$WHAT; }bail out"
		fi
	fi

	if [ -z "$WHAT" ]
	then
		PASSED=$((PASSED + 1))
		TESTS=$((TESTS + RAN))
		TODOS=$((TODOS + TODO))
		echo "ok    $TEST ($RAN tests, $TODO todo)"
	else
		# Class of the failure: a stopped run; a program that did not compile
		# (the compiler's banner and no TAP at all); a program that ended
		# abnormally without a failed assertion; the rest are assertions and plans.
		if [ "$CODE" -eq 142 ]
		then
			N_TIMEOUT=$((N_TIMEOUT + 1))
		elif [ "$CODE" -eq 140 ]
		then
			N_EXEC=$((N_EXEC + 1))
		elif [ "$PLAN" -lt 0 ] && [ "$RAN" -eq 0 ] && grep -q '===SORRY!===' "$DIR/err"
		then
			N_COMPILE=$((N_COMPILE + 1))
			WHAT="compile error ($WHAT)"
		elif [ "$CODE" -ne 0 ] && [ "$BAD" -eq 0 ]
		then
			N_EXEC=$((N_EXEC + 1))
		else
			N_ASSERT=$((N_ASSERT + 1))
		fi
		echo "FAIL  $TEST: $WHAT"
		echo "      results: $DIR"
	fi
done < "$MAP"

echo "ran $TOTAL: $PASSED passed, $((TOTAL - PASSED)) failed; $TESTS tests, $TODOS todo"
if [ "$PASSED" -ne "$TOTAL" ]
then
	echo "failures: $N_COMPILE compile, $N_EXEC execution, $N_ASSERT assertions or plan, $N_TIMEOUT timeout"
fi
if [ "$TOTAL" -gt 0 ] && [ "$PASSED" -eq "$TOTAL" ]
then
	exit 0
fi
exit 1
