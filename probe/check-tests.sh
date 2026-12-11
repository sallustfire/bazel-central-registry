#!/bin/bash
# check-tests.sh MODULE LOG EXPECTED SUMMARY TARGETS: checks one `bazel test @MODULE//...` run.
#
#   LOG       what bazel test printed (CRs are dropped)
#   EXPECTED  one line per test of the module, "PACKAGE:NAME PASSED", "PACKAGE:NAME SKIPPED" or
#             "PACKAGE:NAME EXCLUDED" (left out of the run by target pattern)
#   SUMMARY   the exact "Executed ..." line Bazel must print last
#   TARGETS   what `bazel query 'tests(@MODULE//...)'` printed: the module's tests, run or not
#
# Passes only when the module's tests are exactly those in EXPECTED; each test expected to pass
# has one line of its own reading PASSED (not cached, failed, flaky or skipped); the tests
# expected to be skipped have either one line each reading SKIPPED or, as on Bazel releases that
# print no line for a skipped test (11.0.0-pre.20261202.2), no line at all, and none of them ran;
# no other test of the module has a line; and the last "Executed" line is SUMMARY. With no line
# for the skipped tests, the summary's counts and the query's list of tests together show that
# those, and only those, were skipped. A test expected EXCLUDED is still one of the module's tests,
# by the query, but must have no line at all, and the summary doesn't count it.
set -u
module="$1"; log="$2"; expected="$3"; summary="$4"; targets="$5"
tmp="$(mktemp -d)"
# A label of the module, in any spelling Bazel prints: @MODULE//, @@MODULE+//, @@MODULE~//.
labels() {
    tr -d '\r' | awk -v m="$module" '
        { l = $1; if (l !~ /^@@?[A-Za-z0-9_.+~-]*\/\//) next
          r = l; sub(/^@@?/, "", r); sub(/\/\/.*$/, "", r); sub(/[+~]$/, "", r)
          if (r != m) next
          sub(/^[^\/]*\/\//, "", l); $1 = l; print }'
}
labels < "$log" | awk '{ print $1, $2 }' | LC_ALL=C sort > "$tmp/got"
LC_ALL=C sort "$expected" > "$tmp/expected"
grep -v ' EXCLUDED$' "$tmp/expected" > "$tmp/all" || true
grep ' PASSED$' "$tmp/all" > "$tmp/run" || true
nskip=$(grep -c ' SKIPPED$' "$tmp/all" || true)
labels < "$targets" | awk '{ print $1 }' | LC_ALL=C sort > "$tmp/targets"
awk '{ print $1 }' "$tmp/expected" > "$tmp/names"
fail=0
if cmp -s "$tmp/got" "$tmp/all"; then
    echo "$module: each test has its line: $(wc -l < "$tmp/run") PASSED, $nskip SKIPPED"
elif [ "$nskip" -gt 0 ] && cmp -s "$tmp/got" "$tmp/run"; then
    echo "$module: each test that ran has its line, $(wc -l < "$tmp/run") PASSED; Bazel printed no line for the $nskip skipped"
else
    echo "::error::$module: the tests' lines differ from those expected (< expected, > got)"
    diff "$tmp/all" "$tmp/got"; fail=1
fi
if ! cmp -s "$tmp/targets" "$tmp/names"; then
    echo "::error::$module: its tests differ from those expected (< expected, > bazel query)"
    diff "$tmp/names" "$tmp/targets"; fail=1
fi
last="$(tr -d '\r' < "$log" | grep -E '^Executed .* tests?' | tail -1 || true)"
if [ "$last" != "$summary" ]; then
    echo "::error::$module: Bazel's summary reads '$last', not '$summary'"; fail=1
fi
rm -rf "$tmp"
exit "$fail"
