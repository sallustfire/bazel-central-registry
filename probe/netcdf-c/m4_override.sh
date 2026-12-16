#!/bin/bash
# m4_override.sh DIR: give the root module in DIR m4 1.4.21.bcr.8 with m4-uses-msvcrt-check.patch
# over its overlay (a single_version_override with that patch, copied to DIR/probe_m4/), so that
# gnulib's USES_MSVCRT comes from a check compiled for the target and not from a select() on the
# compiler (m4_msvcrt.sh says why). The patch is the whole difference that rules_cc_autoconf's
# converter, with the fix on sallustfire/rules_cc_autoconf's fix/convert-msvcrt-build-time-check,
# makes in m4's autoconf.bzl. This branch's probe only: a registry entry would carry it as a new m4
# version, which is the owner's call. Reads W from the environment.
set -eu
[ $# = 1 ] || { echo "usage: m4_override.sh DIR"; exit 2; }
D=$1
M="$D/MODULE.bazel"
[ -f "$M" ] || { echo "::error::m4_override.sh: no MODULE.bazel in $D"; exit 2; }
mkdir -p "$D/probe_m4"
cp "$W/probe/m4-uses-msvcrt-check.patch" "$D/probe_m4/"
echo '# Added by the CI probe: the patch m4_override.sh applies to m4 1.4.21.bcr.8.' > "$D/probe_m4/BUILD.bazel"
{
  echo
  echo "# Added by the CI probe: m4's USES_MSVCRT from a check compiled for the target"
  echo "# (m4-uses-msvcrt-check.patch; see m4_override.sh)."
  echo "single_version_override("
  echo "    module_name = \"m4\","
  echo "    version = \"1.4.21.bcr.8\","
  echo "    patch_strip = 1,"
  echo "    patches = [\"//probe_m4:m4-uses-msvcrt-check.patch\"],"
  echo ")"
} >> "$M"
echo "m4_override.sh: $D"
