#!/bin/bash
# graph_want.sh: print GRAPH_WANT=..., the versions that a fresh consumer of xz 5.8.5 alone must
# resolve on USE_BAZEL_VERSION, as measured on Linux: what each Bazel lifts xz's floors to (rules_cc
# 0.2.9, bazel_skylib 1.8.2, platforms 1.0.0, rules_cc_autoconf 0.33.0, package_metadata 0.0.5,
# rules_shell 0.10.0). A row whose roots require a rules_cc (RULES_CC_FORCE) gets that one, which
# lifts nothing else. Reads USE_BAZEL_VERSION, AUTOCONF_VERSION and RULES_CC_FORCE (may be empty).
set -euo pipefail
SKY=1.8.2
case "$USE_BAZEL_VERSION" in
  7.4.0|7.7.3|8.9.0) RCC=0.2.9 ;;
  9.4.0) RCC=0.2.17 ;;
  10.0.0rc4) RCC=0.2.25; SKY=1.9.0 ;;
  *) echo "::error::no expected graph for Bazel $USE_BAZEL_VERSION" >&2; exit 1 ;;
esac
RCC="${RULES_CC_FORCE:-$RCC}"
echo "GRAPH_WANT=xz@5.8.5 rules_cc@$RCC bazel_skylib@$SKY platforms@1.0.0 rules_cc_autoconf@$AUTOCONF_VERSION package_metadata@0.0.5 rules_shell@0.10.0"
