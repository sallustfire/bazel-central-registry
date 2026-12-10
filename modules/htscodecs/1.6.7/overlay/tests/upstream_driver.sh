#!/usr/bin/env bash
# Runs one of upstream's tests/*.test scripts as its check target does: from a copy of the tests
# directory, with the test programs beside the script, srcdir=. exported, and the script run by sh.
# The scripts are upstream's (fqzcomp.test with the module's patch); this only lays out the tree
# they expect and counts the cases they print.
#
#   upstream_driver.sh SCRIPT CASES PATTERN PROGRAM...
#
# SCRIPT and each PROGRAM are $(rlocationpath)s under TEST_SRCDIR. The directory holding SCRIPT is
# copied, as files, to tests/ under TEST_TMPDIR, and each PROGRAM is linked there under its own
# name, where the script calls it (./arith_dynamic, ...). Then SCRIPT runs there, with TMPDIR set
# to TEST_TMPDIR. A script that exits 0 must also have printed exactly CASES lines matching the
# extended regular expression PATTERN: upstream's scripts can pass having run fewer cases than
# they hold, and this turns that into a failure.
set -euo pipefail

if [ $# -lt 4 ] || [ -z "${TEST_SRCDIR:-}" ] || [ -z "${TEST_TMPDIR:-}" ]; then
    echo "usage: $0 SCRIPT CASES PATTERN PROGRAM... (under bazel test)" >&2
    exit 1
fi

script="$1"
cases="$2"
pattern="$3"
shift 3

dir="$TEST_TMPDIR/tests"
rm -rf "$dir"
mkdir -p "$TEST_TMPDIR"
cp -RL "$TEST_SRCDIR/$(dirname "$script")" "$dir"
chmod -R u+w "$dir"
for program in "$@"; do
    rm -f "$dir/$(basename "$program")"
    ln -s "$TEST_SRCDIR/$program" "$dir/$(basename "$program")"
done

cd "$dir"
export srcdir=.
export TMPDIR="$TEST_TMPDIR"
status=0
sh "./$(basename "$script")" | tee "$TEST_TMPDIR/stdout.txt" || status=$?
if [ "$status" -ne 0 ]; then
    exit "$status"
fi
found="$(grep -cE -- "$pattern" "$TEST_TMPDIR/stdout.txt" || true)"
if [ "$found" -ne "$cases" ]; then
    echo "upstream_driver.sh: $(basename "$script") printed $found lines matching '$pattern', not $cases" >&2
    exit 1
fi
echo "upstream_driver.sh: $(basename "$script"): $found cases"
