#!/bin/bash
# run.sh: one Windows row of the libyaml 0.2.7 probe. KIND is msvc, mingw-gcc or mingw-llvm; MODE
# is a compilation mode; USE_BAZEL_VERSION picks Bazel. The registry is this commit's own tree,
# served by raw.githubusercontent.com, so the module under test is exactly the branch's.
set -uo pipefail
: "${KIND:?}" "${MODE:?}" "${USE_BAZEL_VERSION:?}"
W="$(cygpath -m "$RUNNER_TEMP")/w"
P="$(cygpath -m "$GITHUB_WORKSPACE")/probe/libyaml"
REG="https://raw.githubusercontent.com/$GITHUB_REPOSITORY/$GITHUB_SHA"
BZL=(bazelisk --nosystem_rc --nohome_rc "--output_user_root=$(cygpath -m "$RUNNER_TEMP")/b")
mkdir -p "$W"
fail=0
check() { # description, condition result (0 = ok)
  if [ "$2" = 0 ]; then echo "- ok: $1" | tee -a "$GITHUB_STEP_SUMMARY"
  else echo "- FAIL: $1" | tee -a "$GITHUB_STEP_SUMMARY"; echo "::error::$1"; fail=1; fi
}

# setup DIR: registry lines, then the toolchain for KIND.
setup() {
  local D="$1"
  {
    echo "common --registry=$REG"
    echo "common --registry=https://bcr.bazel.build"
    echo "common --lockfile_mode=off"
    echo "build --verbose_failures"
    echo "build -c $MODE"
  } > "$D/.bazelrc"
  case "$KIND" in
    msvc) ;;
    mingw-gcc)
      local PV
      PV="$(cd "$D" && "${BZL[@]}" mod graph 2>/dev/null | tr -d '\r' | grep -oE 'platforms@[0-9.]+' | head -1 | cut -d@ -f2)"
      bash "$P/mingw_gcc.sh" wire "$D" "$PV" || return 1
      ;;
    mingw-llvm)
      { echo; cat "$P/llvm_mingw_toolchain.bazel"; } >> "$D/MODULE.bazel"
      {
        echo "common --repo_env=BAZEL_DO_NOT_DETECT_CPP_TOOLCHAIN=1"
        echo "common --platforms=@llvm//platforms:windows_x86_64"
        echo "common --extra_execution_platforms=@llvm//platforms:windows_x86_64"
      } >> "$D/.bazelrc"
      ;;
    *) echo "::error::unknown KIND $KIND"; return 1 ;;
  esac
}

echo "### libyaml 0.2.7: $KIND, Bazel $USE_BAZEL_VERSION, $MODE" >> "$GITHUB_STEP_SUMMARY"
echo "- Bazel: $("${BZL[@]}" version 2>/dev/null | tr -d '\r' | sed -n 's/^Build label: //p')" >> "$GITHUB_STEP_SUMMARY"

# An anonymous consumer, as presubmit runs the module's own task: bazel test @libyaml//...
C="$W/consumer"
mkdir -p "$C"
printf 'bazel_dep(name = "libyaml", version = "0.2.7")\n' > "$C/MODULE.bazel"
: > "$C/BUILD.bazel"
setup "$C" || exit 1
cd "$C" || exit 1
"${BZL[@]}" test --test_output=errors @libyaml//... > "$W/consumer.txt" 2>&1
rc=$?
tr -d '\r' < "$W/consumer.txt" | tail -25
n=$(tr -d '\r' < "$W/consumer.txt" | grep -cE '^@+libyaml[~+]?//tests:test-(version|reader|nesting) +(\(cached\) )?PASSED' || true)
check "@libyaml//... exit $rc, upstream tests $n of 3 passed" "$([ "$rc" = 0 ] && [ "$n" = 3 ]; echo $?)"

# Every upstream program linked to a Windows executable.
EXE="$("${BZL[@]}" info execution_root 2>/dev/null | tr -d '\r')"
"${BZL[@]}" cquery --output=files 'kind("cc_binary", @libyaml//tests:all)' 2> /dev/null | tr -d '\r' > "$W/programs.txt"
m=0
while read -r f; do [ -f "$EXE/$f" ] && case "$f" in *.exe) m=$((m + 1)) ;; esac; done < "$W/programs.txt"
check "upstream programs linked: $m of 11 .exe" "$([ "$m" = 11 ]; echo $?)"

# Round-trip a document: parser test-suite driver into emitter test-suite driver.
prog() { grep -m1 "/$1.exe\$" "$W/programs.txt" | sed "s|^|$EXE/|"; }
printf 'a: [1, {b: c}]\n' > "$W/doc.yaml"
"$(prog run-parser-test-suite)" "$W/doc.yaml" > "$W/events.txt"; prc=$?
"$(prog run-emitter-test-suite)" < "$W/events.txt" > "$W/emitted.txt"; erc=$?
tr -d '\r' < "$W/emitted.txt"
check "parser|emitter round trip exit $prc/$erc, output has 'b: c'" "$([ "$prc" = 0 ] && [ "$erc" = 0 ] && tr -d '\r' < "$W/emitted.txt" | grep -q 'b: c'; echo $?)"

# The library's compiles: the toolchain KIND names, YAML_DECLARE_STATIC on each, and
# _CRT_SECURE_NO_WARNINGS on each under MSVC and on none under MinGW.
"${BZL[@]}" aquery --features=-compiler_param_file --include_param_files --output=text \
  'mnemonic("CppCompile", @libyaml//:yaml)' > "$W/aquery.txt" 2>/dev/null
tr -d '\r' < "$W/aquery.txt" > "$W/aquery.lf"
nc=$(grep -c 'Mnemonic: CppCompile' "$W/aquery.lf" || true)
nd=$(grep -c 'YAML_DECLARE_STATIC' "$W/aquery.lf" || true)
ncrt=$(grep -c '_CRT_SECURE_NO_WARNINGS' "$W/aquery.lf" || true)
case "$KIND" in
  msvc) tool=$(grep -ciE 'cl\.exe' "$W/aquery.lf" || true); wcrt=$nc ;;
  mingw-gcc) tool=$(grep -ciE 'mingw64[/\\\\]bin[/\\\\]gcc' "$W/aquery.lf" || true); wcrt=0 ;;
  mingw-llvm) tool=$(grep -ciE 'llvm[^ ]*[/\\\\]bin[/\\\\]clang' "$W/aquery.lf" || true); wcrt=0 ;;
esac
# The first compile's defines, to show where each one comes from.
DEFS="$(awk '/Mnemonic: CppCompile/{n++} n==1' "$W/aquery.lf" | grep -oE '[/-]D[A-Za-z_0-9=]+' | tr '\n' ' ')"
echo "::notice::first library compile defines: $DEFS"
echo "- first compile's defines: \`$DEFS\`" >> "$GITHUB_STEP_SUMMARY"
check "library compiles $nc; toolchain $KIND seen in $tool lines; YAML_DECLARE_STATIC $nd; _CRT_SECURE_NO_WARNINGS $ncrt (want $wcrt, or twice that where the toolchain sets it too)" \
  "$([ "$nc" = 8 ] && [ "$tool" -gt 0 ] && [ "$nd" = "$nc" ] && { [ "$ncrt" = "$wcrt" ] || [ "$ncrt" = $((2 * wcrt)) ]; }; echo $?)"

# The bcr_test_module, from the fetched module tree, as presubmit runs it.
OB="$("${BZL[@]}" info output_base 2>/dev/null | tr -d '\r')"
R=""
for d in "$OB/external/libyaml+" "$OB/external/libyaml~"; do [ -d "$d" ] && R="$d"; done
mkdir -p "$W/mod"
cp -rL "$R/." "$W/mod/"
# Bazel's MinGW-w64 GCC toolchain rejects a local_path_override outside the output base: GCC
# reports the overridden sources by their resolved absolute paths. So that row takes libyaml from
# the registry, as a real MinGW consumer would.
if [ "$KIND" = mingw-gcc ]; then
  python3 -I - "$W/mod/bcr_test/MODULE.bazel" <<'PY'
import re, sys
p = sys.argv[1]
s = open(p).read()
s = s.replace('bazel_dep(name = "libyaml")', 'bazel_dep(name = "libyaml", version = "0.2.7")', 1)
s = re.sub(r'\nlocal_path_override\([^)]*\)\n', '\n', s)
assert 'local_path_override' not in s and 'version = "0.2.7"' in s, s
open(p, "w").write(s)
PY
  [ $? = 0 ] || exit 1
  echo "- bcr_test takes libyaml 0.2.7 from the registry (no local_path_override)" >> "$GITHUB_STEP_SUMMARY"
fi
setup "$W/mod/bcr_test" || exit 1
cd "$W/mod/bcr_test" || exit 1
"${BZL[@]}" test --test_output=errors //... > "$W/bcr_test.txt" 2>&1
rc=$?
tr -d '\r' < "$W/bcr_test.txt" | tail -10
n=$(tr -d '\r' < "$W/bcr_test.txt" | grep -cE '^//:consumer_test +(\(cached\) )?PASSED' || true)
[ "$rc" = 0 ] || echo "::error::bcr_test output: $(tr -d '\r' < "$W/bcr_test.txt" | grep -E 'ERROR|error|undefined|cannot|FAILED|fatal' | head -8 | cut -c1-300 | tr '\n' '|')"
check "bcr_test //... exit $rc, consumer_test passed: $n of 1" "$([ "$rc" = 0 ] && [ "$n" = 1 ]; echo $?)"

exit $fail
