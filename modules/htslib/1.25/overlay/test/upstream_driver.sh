#!/usr/bin/env bash
# Runs one of upstream's script-driven tests (test.pl, or a .tst file through its shell driver) as
# its Makefile's check target does: from a copy of the source tree's test directory, with the
# programs where the scripts look for them, and the script's own command line. The scripts are
# upstream's, unchanged; this only lays out the tree they expect.
#
#   upstream_driver.sh TESTDIR_FILE [PROGRAM AS]... -- DIR COMMAND [ARG]...
#
# TESTDIR_FILE and each PROGRAM are $(rlocationpath)s under TEST_SRCDIR. The directory holding
# TESTDIR_FILE is copied, as files, to test/ under TEST_TMPDIR, which stands in for the source root:
# the scripts write temporaries beside their inputs, and test.pl finds the tree from its own real
# path. Each PROGRAM is linked at the relative path AS (bgzip, test/test_view, ...). Then COMMAND
# replaces this process in DIR, relative to that root, with TMPDIR set to TEST_TMPDIR, so test.pl's
# temporary directory is in the test's own scratch space too.
set -euo pipefail

if [ $# -lt 4 ] || [ -z "${TEST_SRCDIR:-}" ] || [ -z "${TEST_TMPDIR:-}" ]; then
    echo "usage: $0 TESTDIR_FILE [PROGRAM AS]... -- DIR COMMAND [ARG]... (under bazel test)" >&2
    exit 1
fi

root="$TEST_TMPDIR/source"
rm -rf "$root"
mkdir -p "$root"
cp -RL "$TEST_SRCDIR/$(dirname "$1")" "$root/test"
chmod -R u+w "$root/test"
shift

while [ $# -gt 0 ] && [ "$1" != "--" ]; do
    if [ $# -lt 2 ]; then
        echo "$0: $1 has no AS path" >&2
        exit 1
    fi
    mkdir -p "$(dirname "$root/$2")"
    rm -f "$root/$2"
    ln -s "$TEST_SRCDIR/$1" "$root/$2"
    shift 2
done
if [ $# -lt 3 ]; then
    echo "$0: no -- DIR COMMAND" >&2
    exit 1
fi
shift

cd "$root/$1"
shift
export TMPDIR="$TEST_TMPDIR"
exec "$@"
