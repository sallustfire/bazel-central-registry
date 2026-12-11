#!/usr/bin/env bash
# Runs upstream's test.pl as its Makefile's check target does: from a copy of the source tree's
# test directory, with the programs where the script looks for them, and the Makefile's command
# line. test.pl is upstream's, unchanged; this only lays out the tree it expects.
#
#   upstream_driver.sh TESTDIR_FILE [PROGRAM AS]... -- DIR COMMAND [ARG]...
#
# TESTDIR_FILE and each PROGRAM are $(rlocationpath)s under TEST_SRCDIR. The directory holding
# TESTDIR_FILE, bar this test's own script and launcher, is copied, as files, to test/ under
# TEST_TMPDIR, which stands in for the source root: test.pl finds the tree, and the bcftools beside
# it, from its own real path, and some cases write beside their inputs. Each PROGRAM is linked at
# the relative path AS. Each file named in BCFTOOLS_TEST_PLUGINS (space-separated $(rlocationpath)s)
# is linked into plugins/, where test.pl points BCFTOOLS_PLUGINS. Then COMMAND replaces this process
# in DIR, relative to that root, with TMPDIR set to TEST_TMPDIR, so test.pl's temporary directory is
# in the test's own scratch space.
set -euo pipefail

if [ $# -lt 4 ] || [ -z "${TEST_SRCDIR:-}" ] || [ -z "${TEST_TMPDIR:-}" ]; then
    echo "usage: $0 TESTDIR_FILE [PROGRAM AS]... -- DIR COMMAND [ARG]... (under bazel test)" >&2
    exit 1
fi

root="$TEST_TMPDIR/source"
rm -rf "$root"
mkdir -p "$root/test"
src="$TEST_SRCDIR/$(dirname "$1")"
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
(cd "$src" && cp -RL -- "${entries[@]}" "$root/test/")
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

for plugin in ${BCFTOOLS_TEST_PLUGINS:-}; do
    mkdir -p "$root/plugins"
    ln -s "$TEST_SRCDIR/$plugin" "$root/plugins/"
done
unset BCFTOOLS_TEST_PLUGINS

cd "$root/$1"
shift
export TMPDIR="$TEST_TMPDIR"
exec "$@"
