#!/bin/bash
# bcr_test.sh: the pinned presubmit's bcr_test_module task, bazel test //... in bcr_test/, where xz
# is a dependency through local_path_override(path = ".."), from a tree laid out afresh. It takes no
# flag. On macOS and Linux it runs once more with layering_check (CC=clang on Linux). Its two tests
# must pass, run here and not from the cache. Reads W, BZL, KIND, RUNNER_OS and what toolchain.sh
# reads. The mingw and mingw-gcc kinds, which the presubmit doesn't name, add --enable_runfiles.
set -euo pipefail
cd "$W"
WANT='run_tests: name: Run test module platform: ${{ platform }} bazel: ${{ bazel }} test_targets: - "//..."'
GOT="$(tr -d '\r' < entry/presubmit.yml | sed -n '/^    run_tests:/,$p' | sed '/^ *#/d' | tr -s ' \n' ' ' | sed 's/^ //; s/ $//')"
[ "$GOT" = "$WANT" ] || { echo "::error::probe: the pinned presubmit's test module task is not what this runs: $GOT"; exit 2; }
grep -qE '^  module_path: bcr_test *$' <(tr -d '\r' < entry/presubmit.yml) || { echo "::error::probe: the pinned presubmit's test module is not bcr_test"; exit 2; }
F=()
case "$KIND" in mingw|mingw-gcc) F=(--enable_runfiles) ;; esac
bash "$W/probe/layout.sh" xz-5.8.5.tar.gz entry bcrtree
bash "$W/probe/toolchain.sh" "$KIND" dep bcrtree
bash "$W/probe/toolchain.sh" "$KIND" test bcrtree/bcr_test
cd bcrtree/bcr_test
cat MODULE.bazel
RE='^//:(threaded_)?round_trip_test +PASSED'
rc=0
$BZL test ${F[@]+"${F[@]}"} --nocache_test_results --test_output=all //... 2>&1 | tee "$W/bcr-test.txt" || rc=$?
n=$(tr -d '\r' < "$W/bcr-test.txt" | grep -cE "$RE" || true)
echo "- bcr_test, bazel test //...: exit $rc; $n of 2 passed" >> "$GITHUB_STEP_SUMMARY"
if [ "$rc" != 0 ] || [ "$n" != 2 ]; then echo "::error::bcr_test: exit $rc, $n of 2 passed"; exit 1; fi
[ "$RUNNER_OS" != Windows ] || exit 0
if [ "$RUNNER_OS" = Linux ]; then
  command -v clang > /dev/null || { echo "::error::no clang on this image for layering_check"; exit 1; }
  export CC=clang
fi
L=(--features=layering_check)
lrc=0
$BZL test "${L[@]}" --nocache_test_results --test_output=errors //... 2>&1 | tee "$W/bcr-test-layering.txt" || lrc=$?
ln=$(tr -d '\r' < "$W/bcr-test-layering.txt" | grep -cE "$RE" || true)
$BZL aquery "${L[@]}" --output=text "mnemonic('CppCompile', deps(//...))" > "$W/bcr-test-layering-aquery.txt" || { echo "::error::probe: aquery of bcr_test failed"; exit 2; }
m=$(grep -c 'fmodules-strict-decluse' "$W/bcr-test-layering-aquery.txt" || true)
echo "- bcr_test with layering_check${CC:+ (CC=$CC)}: exit $lrc, $ln of 2 passed; the flag in $m compile(s)" >> "$GITHUB_STEP_SUMMARY"
if [ "$lrc" != 0 ] || [ "$ln" != 2 ]; then echo "::error::bcr_test with layering_check: exit $lrc, $ln of 2 passed"; exit 1; fi
[ "$m" -gt 0 ] || { echo "::error::layering_check was not applied to any bcr_test compile"; exit 1; }
