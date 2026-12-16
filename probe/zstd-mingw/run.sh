#!/bin/bash
# run.sh DIR ROOT
#
# Builds @zstd//:zstd with Bazel's own MinGW-w64 GCC toolchain in a fresh consumer at DIR, then
# shows why a compile fails Bazel's include check, if one does:
# - the consumer's whole build, with --keep_going, so every failing source is listed, not the first;
# - the compile command Bazel gives GCC for lib/dictBuilder/zdict.c (aquery);
# - whether execroot/_main/external/<zstd's repository> is a junction, a symlink or a folder;
# - the same compile run by hand in the execroot, outside Bazel, writing its own .d file, so GCC's
#   dependency list can be read as GCC wrote it: every absolute path in it is printed.
# ROOT is "short" (--output_user_root on RUNNER_TEMP, as the netcdf-c probe runs Bazel) or
# "default" (no --output_user_root: Bazel's own default under the user's profile).
# The environment gives USE_BAZEL_VERSION, ZSTD_VERSION, RULES_CC_VERSION and PLATFORMS_VERSION.
set -uo pipefail
D="$1"; ROOT="$2"
P="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$D"
cat > "$D/MODULE.bazel" <<EOF
module(name = "zstd_mingw_probe")

bazel_dep(name = "zstd", version = "${ZSTD_VERSION:?}")
bazel_dep(name = "rules_cc", version = "${RULES_CC_VERSION:?}")
bazel_dep(name = "platforms", version = "${PLATFORMS_VERSION:?}")
EOF
: > "$D/BUILD.bazel"
printf 'common --registry=https://bcr.bazel.build\n' > "$D/.bazelrc"
bash "$P/mingw_gcc.sh" wire "$D" "$PLATFORMS_VERSION" || exit 1
case "$ROOT" in
  short) BZL=(bazelisk --nosystem_rc --nohome_rc "--output_user_root=$(cygpath -m "$RUNNER_TEMP")/b") ;;
  default) BZL=(bazelisk --nosystem_rc --nohome_rc) ;;
  *) echo "run.sh: ROOT '$ROOT'"; exit 2 ;;
esac
cd "$D" || exit 1
OB="$("${BZL[@]}" info output_base 2>/dev/null | tr -d '\r')"
ER="$("${BZL[@]}" info execution_root 2>/dev/null | tr -d '\r')"
echo "output_base: $OB (${#OB} characters)"
echo "execution_root: $ER"
rc=0
"${BZL[@]}" build --keep_going --announce_rc @zstd//:zstd 2>&1 | tee build.txt || rc=$?
FAILED="$(tr -d '\r' < build.txt | grep -cE '^ERROR: .*absolute path inclusion' || true)"
echo "build exit $rc; compiles failed by the absolute-path check: $FAILED"
echo "== The failing sources and the paths Bazel rejected"
tr -d '\r' < build.txt | grep -E "^ERROR: .*absolute path inclusion|^  '" || echo "(none)"
REPO="$(cd "$OB/external" && ls -d zstd* 2>/dev/null | grep -E '^zstd[~+]' | head -1)"
echo "zstd's repository folder: $REPO"
echo "== aquery: GCC's command for zdict.c"
"${BZL[@]}" aquery --output=text 'mnemonic("CppCompile", @zstd//:zstd)' 2>/dev/null | tr -d '\r' \
  | awk '/^action /{show = ($0 ~ /zdict\.c/)} show && /Command Line:/{c=1} show && c{print} c && /^$/{c=0; show=0}' | head -60
echo "== What execroot/_main/external/$REPO is"
WER="$(cygpath -w "$ER")"
cmd.exe /c "dir /a \"$WER\\external\"" 2>&1 | tr -d '\r' | grep -iE "$REPO|<" | grep -i "$REPO" || echo "(no entry for $REPO in the execroot's external folder)"
fsutil reparsepoint query "$WER\\external\\$REPO" 2>&1 | tr -d '\r' | head -8
echo "== What the output base's external/$REPO is, and where a header in it really lives"
WOB="$(cygpath -w "$OB")"
fsutil reparsepoint query "$WOB\\external\\$REPO" 2>&1 | tr -d '\r' | head -4
powershell.exe -NoProfile -Command "\$i = Get-Item -LiteralPath '$WOB\\external\\$REPO' -Force; 'LinkType: ' + \$i.LinkType; 'Target: ' + (\$i.Target -join ', ')" 2>&1 | tr -d '\r'
RP="$(cd "$ER/external/$REPO/lib/common" 2>/dev/null && pwd -P)"
echo "lib/common through the execroot, every link resolved: $RP (${#RP} characters; by Git Bash's pwd -P)"
echo "== GCC by hand in the execroot: the compile of zdict.c, with -MD"
T="$(cygpath -m "$RUNNER_TEMP")/gcc-by-hand-$ROOT"
mkdir -p "$T"
(
  cd "$ER" || exit 1
  PATH="/c/msys64/mingw64/bin:$PATH" /c/msys64/mingw64/bin/gcc.exe -MD -MF "$T/zdict.d" \
    -iquote "external/$REPO" -isystem "external/$REPO/lib" -isystem "external/$REPO/lib/common" \
    -c "external/$REPO/lib/dictBuilder/zdict.c" -o "$T/zdict.o"
) && {
  N="$(tr -d '\r' < "$T/zdict.d" | tr ' ' '\n' | grep -cE '^[A-Za-z]:[/\\]' || true)"
  echo "GCC wrote $N absolute paths into zdict.d:"
  tr -d '\r' < "$T/zdict.d" | tr ' ' '\n' | grep -E '^[A-Za-z]:[/\\]' || true
  echo "and these relative ones:"
  tr -d '\r' < "$T/zdict.d" | tr ' ' '\n' | grep -E '^external/' || true
} || echo "GCC by hand failed"
exit "$rc"
