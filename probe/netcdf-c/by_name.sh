#!/bin/bash
# by_name.sh STEM COUNT RAN TARGET...: hold a test run against the module's own list of its tests, by
# name. Run in the tree the tests ran in. STEM-test.txt is the output of `bazel test
# --test_summary=detailed TARGET...` (without that flag the newest rolling Bazel leaves skipped tests
# out of its summary). Writes the tests the targets hold to STEM-tests.txt, and what became of each
# (test_results.py) to STEM-results.txt, whose last line is the row's summary.
# COUNT is how many tests there must be, and RAN, a space-separated list, names some that must have
# passed here whatever else is skipped. SKIPPED, from the environment, lists the tests that must be
# skipped on this row, and no other may be.
# Reads W, BZL and SKIPPED (may be empty). Keeps to Bash 3.2 (macOS).
set -euo pipefail
[ $# -ge 4 ] || { echo "usage: by_name.sh STEM COUNT RAN TARGET..."; exit 2; }
STEM=$1; COUNT=$2; RAN=$3; shift 3
echo "tests: FAIL, the module's tests could not be listed" > "$STEM-results.txt"
bash "$W/probe/ask.sh" query "kind('.*_test rule', set($*))" > "$STEM-tests.txt"
# shellcheck disable=SC2086
python3 -I "$W/probe/test_results.py" "$STEM-tests.txt" "$STEM-test.txt" --count "$COUNT" \
  --ran $RAN --skipped ${SKIPPED:-} 2>&1 | tr -d '\r' | tee "$STEM-results.txt"
