#!/bin/bash
# presubmit.sh build | test: the pinned presubmit's verify_targets task, from the fresh consumer in
# $W/consumer, where xz is a dependency, as the registry's CI runs it.
#
# build: @xz//:lzma and the four programs, which take no flag; then the rendered config.h, copied to
#   $W/config.h.rendered, and a check that xz's registry files came from the pinned commit.
# test: @xz//... with --enable_runfiles. Upstream's 18 C tests must pass everywhere. Off Windows,
#   with which the rest are incompatible, so must its 5 test scripts and the draft's own test of
#   liblzma as a shared library, test_stream_encoder_mt_shared.
# Reads W, BZL and PIN_REGISTRY.
set -euo pipefail
cd "$W/consumer"
# The task must still be what this script runs: its lines, in order, comments left out.
WANT='verify_targets: name: Verify build targets platform: ${{ platform }} bazel: ${{ bazel }} build_targets: - "@xz//:lzma" - "@xz//:lzmadec" - "@xz//:lzmainfo" - "@xz//:xz" - "@xz//:xzdec" test_flags: - "--enable_runfiles" test_targets: - "@xz//..."'
GOT="$(tr -d '\r' < "$W/entry/presubmit.yml" | sed -n '/^  verify_targets:/,/^[a-z]/p' | sed -e '/^[a-z]/d' -e '/^ *#/d' | tr -s ' \n' ' ' | sed 's/^ //; s/ $//')"
[ "$GOT" = "$WANT" ] || { echo "::error::probe: the pinned presubmit's verify_targets is not what this runs: $GOT"; exit 2; }
rc=0
case "${1:-}" in
  build)
    $BZL build @xz//:lzma @xz//:lzmadec @xz//:lzmainfo @xz//:xz @xz//:xzdec 2>&1 | tee "$W/presubmit-build.txt" || rc=$?
    echo "- Presubmit verify_targets, build (:lzma and the four programs): exit $rc" >> "$GITHUB_STEP_SUMMARY"
    [ "$rc" = 0 ] || { echo "::error::the presubmit's build targets: exit $rc"; exit 1; }
    $BZL build @xz//:config_h
    H="$($BZL cquery --output=files @xz//:config_h 2>/dev/null | tr -d '\r')"
    tr -d '\r' < "$H" > "$W/config.h.rendered"
    cat "$W/config.h.rendered"
    python3 -I "$W/probe/registry_origin.py" MODULE.bazel.lock "$PIN_REGISTRY/" xz/5.8.5
    ;;
  test)
    $BZL test --enable_runfiles --nocache_test_results --test_output=errors @xz//... 2>&1 | tee "$W/presubmit-test.txt" || rc=$?
    if [ "$RUNNER_OS" = Windows ]; then N=18; else N=24; fi
    # Bazel 7 may write the canonical name, @@xz~//.
    n=$(tr -d '\r' < "$W/presubmit-test.txt" | grep -cE '^@+xz[~+]?//tests:test_[a-z0-9_]+ +PASSED' || true)
    echo "- Presubmit verify_targets, test (@xz//...): exit $rc; $n of $N tests passed" >> "$GITHUB_STEP_SUMMARY"
    if [ "$rc" != 0 ] || [ "$n" != "$N" ]; then echo "::error::@xz//...: exit $rc, $n of $N passed"; exit 1; fi
    ;;
  *) echo "usage: presubmit.sh build | test"; exit 2 ;;
esac
