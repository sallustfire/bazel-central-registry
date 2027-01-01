#!/bin/sh
# Runs one of upstream's test scripts as make check runs it: with no arguments, from the tests
# directory of a build tree that holds the programs where Automake builds them, and with srcdir
# set to the source tree's tests directory. The build tree has no config.h, so the script assumes
# every feature is built, as it does under CMake.
#
#   script_test_launcher.sh SCRIPT PROGRAM...
#
# SCRIPT and each PROGRAM are $(rlocationpath)s under TEST_SRCDIR. Each PROGRAM is linked into
# $TEST_TMPDIR/build where Automake puts it (src/xz/xz, tests/decode_byte_by_byte, ...), and the
# script runs in $TEST_TMPDIR/build/tests, where it also writes its temporary files.
#
# Exit status 77 is a skip for Automake. Under Bazel it fails: every feature these scripts look
# for is built here, so a skip means that the test did not run.
set -eu

if test $# -lt 1 || test -z "${TEST_SRCDIR:-}" || test -z "${TEST_TMPDIR:-}"; then
	echo "script_test_launcher.sh: usage: script_test_launcher.sh SCRIPT PROGRAM..., under bazel test" >&2
	exit 1
fi

script=$TEST_SRCDIR/$1
shift
build=$TEST_TMPDIR/build
rm -rf "$build"
mkdir -p "$build/tests"

for program in "$@"; do
	# Drop the repository's own directory: xz+/tests/NAME is tests/NAME. A program of the root
	# package, xz+/NAME, is src/NAME/NAME.
	path=${program#*/}
	case $path in
	*/*) ;;
	*) path=src/$path/$path ;;
	esac
	mkdir -p "$build/${path%/*}"
	ln -s "$TEST_SRCDIR/$program" "$build/$path"
done

srcdir=${script%/*}
export srcdir

cd "$build/tests"
set +e
"$script"
status=$?
set -e

if test "$status" -eq 77; then
	echo "script_test_launcher.sh: ${script##*/} skipped itself (exit status 77), so it did not run" >&2
	exit 1
fi
exit "$status"
