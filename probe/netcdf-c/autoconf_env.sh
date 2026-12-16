#!/bin/bash
# autoconf_env.sh VARIANT OUT: build the probe module in autoconf_env/ (a few header, type, function
# and size checks of rules_cc_autoconf 0.35.0) with Bazel's MinGW-w64 GCC toolchain, wired as
# mingw_gcc.sh wires a tree, and record what its checks saw, into OUT:
#   aquery.txt     the CcAutoconfCheck actions' environment, as Bazel gives it (aquery)
#   build.txt      the build, --keep_going, with RULES_CC_AUTOCONF_DEBUG=debug, so that each
#                  check's own compile and link command and output are printed
#   result.h       the rendered presence.h and sizes.h, where they were rendered
#   verdict.txt    one line: matches expected-mingw.h, or how it differs
# VARIANT:
#   released        rules_cc_autoconf as released: mingw_gcc.sh's override taken out again
#   released-path   the same, with C:\msys64\mingw64\bin on the Bazel client's PATH, as in MSYS2's
#                   MINGW64 shell (on Bazel 7 and 8, the default action PATH ends in the client's)
#   action-env      the same as released, with --action_env and --host_action_env PATH naming
#                   C:/msys64/mingw64/bin first: the workaround a user has without a patch
#   toolchain-wins  rules_cc_autoconf_toolchain_wins.patch: the toolchain's variables win, with
#                   no PATH join (does the checker still reach cmd.exe?)
#   fixed           mingw_gcc.sh's wiring unchanged: rules_cc_autoconf-check-env.patch
# The Bazel client runs with every MinGW, MSYS2 and Strawberry folder taken off PATH (the runner
# image has other GCCs there), but for released-path's one, so a check finds GCC's DLLs only where
# the variant puts them. Reads W, BZL, PIN_REGISTRY, PLATFORMS_VERSION, USE_BAZEL_VERSION.
set -euo pipefail
[ $# = 2 ] || { echo "usage: autoconf_env.sh VARIANT OUT"; exit 2; }
V=$1; OUT=$2
P="$W/probe"
D="$W/ae-$V"
rm -rf "$D"; mkdir -p "$D" "$OUT"
cp "$P/autoconf_env/BUILD.bazel" "$P/autoconf_env/presence.h.in" "$P/autoconf_env/sizes.h.in" "$D/"
{
  echo 'module(name = "autoconf_env_probe")'
  echo
  echo 'bazel_dep(name = "rules_cc_autoconf", version = "0.35.0")'
  echo 'bazel_dep(name = "rules_cc", version = "0.2.9")'
} > "$D/MODULE.bazel"
bash "$P/toolchain.sh" mingw-gcc consumer "$D" > /dev/null
python3 -I - "$D/MODULE.bazel" "$V" <<'PY'
import sys
path, v = sys.argv[1], sys.argv[2]
s = open(path).read()
start = s.index("# Added by the CI probe: rules_cc_autoconf's checks")
end = s.index(")\n", start) + 2
if v in ("released", "released-path", "action-env"):
    s = s[:start] + s[end:]
open(path, "w").write(s)
PY
case "$V" in
  released|released-path|fixed) ;;
  action-env)
    { echo; echo "build --action_env=PATH=C:/msys64/mingw64/bin;C:/msys64/usr/bin;C:/msys64/bin;C:/Windows;C:/Windows/System32;C:/Windows/System32/WindowsPowerShell/v1.0"
      echo "build --host_action_env=PATH=C:/msys64/mingw64/bin;C:/msys64/usr/bin;C:/msys64/bin;C:/Windows;C:/Windows/System32;C:/Windows/System32/WindowsPowerShell/v1.0"; } >> "$D/.bazelrc" ;;
  toolchain-wins) cp "$P/autoconf_env/rules_cc_autoconf_toolchain_wins.patch" "$D/probe_platform/rules_cc_autoconf-check-env.patch" ;;
  *) echo "::error::autoconf_env.sh: unknown variant $V"; exit 2 ;;
esac
CLEAN="$(printf '%s' "$PATH" | tr ':' '\n' | grep -viE 'mingw|msys|strawberry' | paste -sd: -)"
[ "$V" != released-path ] || CLEAN="/c/msys64/mingw64/bin:$CLEAN"
{ echo "== $V, Bazel $USE_BAZEL_VERSION"; echo "== MODULE.bazel"; cat "$D/MODULE.bazel"; echo "== .bazelrc"; cat "$D/.bazelrc"; echo "== client PATH"; echo "$CLEAN"; } > "$OUT/setup.txt"
cd "$D"
rc=0
# shellcheck disable=SC2086
env PATH="$CLEAN" $BZL aquery --output=text 'mnemonic("CcAutoconfCheck", //:presence)' > "$OUT/aquery.txt" 2>&1 || rc=$?
EPATH="$(tr -d '\r' < "$OUT/aquery.txt" | sed -n 's/^  Environment: \[\(.*\)\]$/\1/p' | head -1 | tr ',' '\n' | sed -n 's/^ *PATH=//p')"
brc=0
# shellcheck disable=SC2086
env PATH="$CLEAN" $BZL build --keep_going --action_env=RULES_CC_AUTOCONF_DEBUG=debug //:presence_h //:sizes_h > "$OUT/build.txt" 2>&1 || brc=$?
: > "$OUT/result.h"
for t in //:presence_h //:sizes_h; do
  # shellcheck disable=SC2086
  F="$(env PATH="$CLEAN" $BZL cquery --output=files "$t" 2>/dev/null | tr -d '\r')"
  if [ -f "$F" ]; then tr -d '\r' < "$F" >> "$OUT/result.h"; else echo "/* $t: not rendered */" >> "$OUT/result.h"; fi
done
# shellcheck disable=SC2086
env PATH="$CLEAN" $BZL shutdown > /dev/null 2>&1 || true
if diff -u "$P/autoconf_env/expected-mingw.h" "$OUT/result.h" > "$OUT/result.diff"; then
  M="matches what MinGW-w64 has"
else
  M="differs: $(grep -E '^[-+][^-+]' "$OUT/result.diff" | tr '\n' ' ' | cut -c1-300)"
fi
echo "$V: aquery exit $rc; check PATH=${EPATH:-?}; build exit $brc; headers $M" | tee "$OUT/verdict.txt"
