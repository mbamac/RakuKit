#!/bin/sh
# fetch-sources.sh - fetch the third-party sources the RakuKit build reads,
# each at a pinned revision, into vendor/ of the project.
#
# Usage: fetch-sources.sh [-c] [-d]
#
#   -c  check only: compare existing checkouts with the pinned revisions,
#       without touching the network or the checkouts
#   -d  include the Raku documentation (large; only for looking things up)
#
# Environment:
#   VENDOR  target directory (default: vendor in the project)
#
# Exit status: 0 - every source is at its pinned revision, 1 - a source is
# missing, modified or could not be fetched, 2 - wrong usage.
#
# Fetching must run outside the Claude Code sandbox: the sandbox blocks writing
# .git/config of a new repository. Checking (-c) works inside it.
#
# The sources are reference material: tests to pass and code to consult. They
# are never edited and nothing is copied from them into RakuKit.

# The script lives one level below the project root, here and in RakuKit.
ROOT=$(cd "$(dirname "$0")/.." && pwd) || exit 2

VENDOR=${VENDOR:-$ROOT/vendor}
CHECK=0
WITH_DOC=0

usage() {
	echo "usage: fetch-sources.sh [-c] [-d]"
}

while getopts cdh OPT
do
	case $OPT in
	c)
		CHECK=1
		;;
	d)
		WITH_DOC=1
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

if [ $# -ne 0 ]
then
	usage >&2
	exit 2
fi

# source NAME URL REVISION - bring VENDOR/NAME to REVISION, or only check it.
# One commit is fetched by its hash: tags and branches can move, a hash cannot.
source_at() {
	NAME=$1
	URL=$2
	REVISION=$3
	DIR=$VENDOR/$NAME

	if [ -d "$DIR/.git" ]
	then
		HEAD=$(git -C "$DIR" rev-parse HEAD 2> /dev/null)
		if [ "$HEAD" = "$REVISION" ]
		then
			echo "ok       $NAME at $REVISION"
			return 0
		fi
		if [ "$CHECK" -eq 1 ]
		then
			echo "WRONG    $NAME at ${HEAD:-no commit}, pinned $REVISION"
			return 1
		fi
		# Tracked files only: running the tests leaves untracked files behind.
		if [ -n "$(git -C "$DIR" status --porcelain --untracked-files=no)" ]
		then
			echo "MODIFIED $NAME has local changes; not moving it to $REVISION"
			return 1
		fi
	else
		if [ "$CHECK" -eq 1 ]
		then
			echo "MISSING  $NAME, pinned $REVISION"
			return 1
		fi
		if [ -e "$DIR" ]
		then
			echo "BLOCKED  $DIR exists and is not a git checkout"
			return 1
		fi
		if ! mkdir -p "$DIR" || ! git -C "$DIR" init -q || ! git -C "$DIR" remote add origin "$URL"
		then
			echo "FAILED   $NAME: cannot create the repository (inside the sandbox?)"
			return 1
		fi
	fi

	if ! git -C "$DIR" fetch -q --depth 1 origin "$REVISION" || ! git -C "$DIR" checkout -q --detach FETCH_HEAD
	then
		echo "FAILED   $NAME: cannot fetch $REVISION from $URL"
		return 1
	fi
	HEAD=$(git -C "$DIR" rev-parse HEAD)
	if [ "$HEAD" != "$REVISION" ]
	then
		echo "WRONG    $NAME at $HEAD after fetching, pinned $REVISION"
		return 1
	fi
	echo "fetched  $NAME at $REVISION"
}

STATUS=0

# Roast "master" as Rakudo 2026.09 was tested against it: the last first-parent
# commit before the release tag was signed.
source_at roast https://github.com/Raku/roast 1f521d7986898e21d2dd55e4e9a0e2cb637496a1 || STATUS=1
# Rakudo, tag 2026.09: t/01-sanity and the place to look up reference behaviour.
source_at rakudo https://github.com/rakudo/rakudo 9a94801c154543573d926e6258e062f3c3782635 || STATUS=1
# NQP, tag 2026.09: t/nqp and t/qregex, the material for the first test levels.
source_at nqp https://github.com/Raku/nqp 35344955adac6f07445308d2f898cf3f6a679828 || STATUS=1
if [ "$WITH_DOC" -eq 1 ]
then
	# Documentation has no releases; this is "main" as read during the research.
	source_at doc https://github.com/Raku/doc 5d041ab6dac91eb310d0ffaf6cc62f14586b16c5 || STATUS=1
fi

exit "$STATUS"
