#!/usr/bin/env bash
# Runs one of upstream's script-driven tests (test.pl, a shell suite through simple_test_driver.sh,
# an htscodecs .test script, or a program that needs the source tree) as its Makefile's check target
# does: from a copy of the source tree's test directory, with the programs where the scripts look
# for them, and the script's own command line. The scripts are upstream's, unchanged but for the
# module's patches to fqzcomp.test and mock_http_server.py; this only lays out the tree they expect.
#
#  upstream_driver.sh TESTDIR_FILE [PROGRAM AS]... [--into FOLDER FILE...]... -- DIR COMMAND ARG...
#
# TESTDIR_FILE, each PROGRAM and each FILE are $(rlocationpath)s under TEST_SRCDIR. The directory
# holding TESTDIR_FILE, bar this test's own script and launcher, is copied, as files, to the same
# path (test or htscodecs/tests) under TEST_TMPDIR, which stands in for the source root: the
# scripts write temporaries beside their inputs, and test.pl finds the tree from its own real path.
# Each PROGRAM is linked at the relative path AS (bgzip, test/test_view), and each FILE after
# --into is linked into FOLDER under its own name (the library sources that test.pl's test_logging
# reads); a --into list runs to the next --into or the --. Then COMMAND runs in DIR, relative to
# that root, with TMPDIR set to TEST_TMPDIR, so test.pl's temporary directory is in the test's own
# scratch space too.
#
# If SKIP_MESSAGE is set, a line of the command's output that contains it fails the test: a program
# that skips itself when a tool it needs is missing (test_hfile_libcurl without python3) then can't
# pass without running.
set -euo pipefail

if [ $# -lt 4 ] || [ -z "${TEST_SRCDIR:-}" ] || [ -z "${TEST_TMPDIR:-}" ]; then
    echo "usage: $0 TESTDIR_FILE [PROGRAM AS]... -- DIR COMMAND [ARG]... (under bazel test)" >&2
    exit 1
fi

root="$TEST_TMPDIR/source"
rm -rf "$root"
# The rlocationpath's first part names the repository (htslib+, or _main); the rest of its folder
# is the folder's path in the source tree.
dir="$(dirname "$1")"
case "$dir" in
    */*) dest="${dir#*/}" ;;
    *)
        echo "$0: $1 is not in a folder of a repository" >&2
        exit 1
        ;;
esac
mkdir -p "$root/$dest"
src="$TEST_SRCDIR/$dir"
# That folder also holds this test's own script and, on Windows, Bazel's launcher for it beside it,
# <name>.exe. Neither is upstream's, so both stay out. Under MSYS2 they couldn't both be copied:
# its runtime takes <name> to mean <name>.exe, so when cp reaches the launcher first, creating
# <name> next fails with "File exists". On Windows, $0 may separate folders with \ as well as /.
self="${0##*[/\\]}"
entries=()
shopt -s dotglob
for entry in "$src"/*; do
    case "${entry##*/}" in
        "$self" | "$self.exe") ;;
        *) entries+=("${entry##*/}") ;;
    esac
done
shopt -u dotglob
(cd "$src" && cp -RL -- "${entries[@]}" "$root/$dest/")
chmod -R u+w "$root/$dest"
shift

while [ $# -gt 0 ] && [ "$1" != "--" ]; do
    if [ "$1" = "--into" ]; then
        if [ $# -lt 2 ]; then
            echo "$0: --into has no FOLDER" >&2
            exit 1
        fi
        folder="$root/$2"
        shift 2
        mkdir -p "$folder"
        while [ $# -gt 0 ] && [ "${1#--}" = "$1" ]; do
            rm -f "$folder/${1##*/}"
            ln -s "$TEST_SRCDIR/$1" "$folder/${1##*/}"
            shift
        done
        continue
    fi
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
if [ -z "${SKIP_MESSAGE:-}" ]; then
    exec "$@"
fi
log="$TEST_TMPDIR/upstream_driver.log"
set +e
"$@" 2>&1 | tee "$log"
status=${PIPESTATUS[0]}
set -e
if grep -qF -- "$SKIP_MESSAGE" "$log"; then
    echo "$0: the test skipped itself (\"$SKIP_MESSAGE\"), which fails it here" >&2
    exit 1
fi
exit "$status"
