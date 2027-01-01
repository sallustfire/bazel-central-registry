#!/bin/bash
# rc5_plain.sh: what a plain consumer of xz gets on Bazel 10.0.0rc5. From rc5 on, Bazel's C++ toolchain
# type is rules_cc's own; rules_cc_autoconf, 0.33.0 and the later releases up to 0.40.0, asks for the
# old one, so any module that uses it stops at analysis. Nothing of xz's entry is at fault. This passes
# only if Bazel stops with that very error. Reads W, BZL, KIND and what toolchain.sh reads.
set -euo pipefail
mkdir -p "$W/plain"
cd "$W/plain"
printf 'module(name = "xz_probe_rc5_plain")\n\nbazel_dep(name = "xz", version = "5.8.5")\n' > MODULE.bazel
: > BUILD.bazel
bash "$W/probe/toolchain.sh" "$KIND" consumer .
rc=0
$BZL build --nobuild @xz//:lzma 2>&1 | tr -d '\r' | tee "$W/rc5-plain.txt" || rc=$?
if [ "$rc" = 0 ]; then
  echo "- xz loads on $USE_BAZEL_VERSION, which it was not expected to" >> "$GITHUB_STEP_SUMMARY"
  echo "::error::probe: xz loads on Bazel $USE_BAZEL_VERSION"; exit 1
fi
if ! grep -qF 'toolchain type @@bazel_tools//tools/cpp:toolchain_type was requested but only types [@@rules_cc+//cc:toolchain_type] are configured' "$W/rc5-plain.txt"; then
  echo "- xz does not load on $USE_BAZEL_VERSION, for another reason than the known one" >> "$GITHUB_STEP_SUMMARY"
  echo "::error::probe: Bazel $USE_BAZEL_VERSION stops for another reason than the known one"; exit 1
fi
echo "- xz does not load on $USE_BAZEL_VERSION, as known: rules_cc_autoconf asks for the C++ toolchain type under its old name. Nothing of xz was tested here." >> "$GITHUB_STEP_SUMMARY"
