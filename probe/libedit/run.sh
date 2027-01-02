#!/bin/bash
# run.sh STEP: one step of .github/workflows/libedit-probe.yml, which says what the probe is for.
#
#   machine   Record the machine and its compiler, and get Bazel: exactly the release of the row.
#   prepare   Lay out the draft: a registry with libedit alone, a fresh project that depends on it, and
#             the module's source tree for its test module.
#   build     The presubmit's build targets, and the module graph.
#   header    The generated config.h, and the sources picked with it, against upstream's ./configure.
#   terminal  The terminal library that libedit compiles and links with: the ncurses module's, never the
#             machine's own.
#   test      The presubmit's test targets.
#   module    The presubmit's test module, and the terminal library of its programs.
#   layering  The same with Clang's layering_check, which the presubmit asks for on Ubuntu 24.04.
#
# Every step writes what it saw to $W/log, which the workflow uploads. It reads RUNNER_TEMP, RUNNER_OS,
# GITHUB_PATH and GITHUB_STEP_SUMMARY, as GitHub sets them, and from the workflow LIBEDIT_COMMIT,
# WANT_ARCH, USE_BAZEL_VERSION and the Bazelisk variables. macOS runs it with Bash 3.2.
set -euo pipefail

SRC="$RUNNER_TEMP/src"
W="$RUNNER_TEMP/w"
LOG="$W/log"
VERSION=3.1.20260512
BZL="${BZL:-bazelisk --nosystem_rc --nohome_rc}"
mkdir -p "$LOG"

say() { echo "$1"; echo "- $1" >> "$GITHUB_STEP_SUMMARY"; }
die() { echo "::error::$1"; echo "- **FAIL:** $1" >> "$GITHUB_STEP_SUMMARY"; exit 1; }

# The settings of the project in folder $1. The two projects share the results of their equal build
# actions, but not of their tests.
write_bazelrc() {
  cat > "$1/.bazelrc" <<RC
common --registry=file://$W/registry
common --registry=https://bcr.bazel.build
common --distdir=$W/distdir
common --lockfile_mode=off
common --color=no --curses=no
build --verbose_failures
build --disk_cache=$W/cache
RC
}

# run_tests LOGNAME WORD... -- TEST...: bazel test WORD..., after which exactly the tests named must
# have run and passed. detailed, since the newest Bazel leaves skipped tests out of the short summary.
run_tests() {
  local log="$LOG/$1.txt" words=() rc=0 passed=0 total t
  shift
  while [ "$1" != -- ]; do words+=("$1"); shift; done
  shift
  # shellcheck disable=SC2086 # BZL is a command and its options.
  $BZL test --nocache_test_results --keep_going --test_output=all --test_summary=detailed "${words[@]}" 2>&1 | tee "$log" || rc=$?
  for t in "$@"; do
    if grep -E "^(@+libedit[+~]?)?//[^ ]*:$t +PASSED" "$log" > /dev/null; then passed=$((passed + 1)); else echo "::error::$t did not pass"; fi
  done
  total=$(grep -cE '^@*[^ ]*//[^ ]*:[^ ]+ +\(?(cached\) )?(PASSED|FAILED|FLAKY|TIMEOUT|SKIPPED|INCOMPLETE|NO STATUS)' "$log" || true)
  say "bazel test ${words[*]}: exit $rc, $passed of $# passed"
  if [ "$rc" != 0 ] || [ "$passed" != $# ] || [ "$total" != $# ]; then
    die "bazel test ${words[*]}: exit $rc, $passed of $# passed, $total reported"
  fi
}

# file_of LABEL: the file that LABEL builds, relative to the project.
file_of() {
  # shellcheck disable=SC2086
  $BZL cquery --output=files "$1" 2> "$LOG/cquery-stderr.txt" || { cat "$LOG/cquery-stderr.txt" >&2; return 1; }
}

# The shared libraries that FILE needs: on Linux the paths they resolve to, all the way down, on macOS the
# names that FILE itself records.
needed() {
  if [ "$RUNNER_OS" = macOS ]; then otool -L "$1" | sed 1d | awk '{ print $1 }'; else ldd "$1" | awk '$2 == "=>" { print $3 }'; fi
}

# check_terminal LABEL: LABEL's program or shared library has the terminal functions from the ncurses
# module. Its own code or a library that Bazel built must define tgetent, and it may need no curses,
# termcap, libedit or readline library from the machine.
check_terminal() {
  local file libs lib from="" bad=""
  file="$(file_of "$1")" || die "bazel names no file for $1"
  [ -f "$file" ] || die "$1: no file '$file'"
  libs="$(needed "$file")"
  { echo "== $1: $file"; echo "$libs"; } >> "$LOG/terminal-libraries.txt"
  for lib in "$file" $libs; do
    case "$lib" in
      # macOS keeps its own libraries' files out of sight; any that Bazel built are not absolute there.
      "$file" | */bazel-out/*)
        if nm "$lib" 2>> "$LOG/nm-stderr.txt" | grep -E ' [Tt] _?tgetent$' > /dev/null; then from="$from $(basename "$lib")"; fi ;;
      /*)
        if basename "$lib" | grep -E '^lib(n?curses|tinfo|termcap|termlib|edit|readline)' > /dev/null; then bad="$bad $lib"; fi ;;
      not) die "$1: a shared library that it needs is not found" ;;
    esac
  done
  [ -z "$bad" ] || die "$1 uses the machine's own$bad"
  [ -n "$from" ] || die "$1: nothing that Bazel built defines tgetent"
  say "$1: tgetent is in$from, and no terminal library of the machine is used"
}

machine() {
  {
    echo "Runner image: ${ImageOS:-none} ${ImageVersion:-}"
    if [ "$RUNNER_OS" = macOS ]; then sw_vers; xcodebuild -version; xcrun --show-sdk-version; else cat /etc/os-release; ldd --version 2>&1 | sed -n 1p; fi
    uname -srm
    cc --version
    ld -v 2>&1 || true
  } | tee "$LOG/machine.txt"
  [ "$(uname -m)" = "$WANT_ARCH" ] || die "expected a $WANT_ARCH machine, got $(uname -m)"
  # The macOS images bring Bazelisk. On Linux it is this release, checked by its hash.
  if [ "$RUNNER_OS" = Linux ]; then
    case "$WANT_ARCH" in aarch64) a=arm64; sum="$BAZELISK_SHA256_LINUX_ARM64" ;; *) a=amd64; sum="$BAZELISK_SHA256_LINUX_AMD64" ;; esac
    mkdir -p "$W/bin"
    curl -fsSL --retry 3 -o "$W/bin/bazelisk" "https://github.com/bazelbuild/bazelisk/releases/download/$BAZELISK_VERSION/bazelisk-linux-$a"
    echo "$sum  $W/bin/bazelisk" | sha256sum -c - || die "bazelisk-linux-$a has another hash"
    chmod +x "$W/bin/bazelisk"
    echo "$W/bin" >> "$GITHUB_PATH"
    PATH="$W/bin:$PATH"
  fi
  # shellcheck disable=SC2086
  label="$(cd "$W" && $BZL version | sed -n 's/^Build label: //p')"
  [ "$label" = "$USE_BAZEL_VERSION" ] || die "Bazel '$label', expected $USE_BAZEL_VERSION"
  say "Bazel $label, $(uname -sm), $(cc --version | sed -n 1p)"
}

prepare() {
  local entry="$W/registry/modules/libedit/$VERSION"
  # This commit is the draft's child, and adds only the probe.
  [ "$(git -C "$SRC" rev-parse HEAD^)" = "$LIBEDIT_COMMIT" ] || die "this commit does not sit on $LIBEDIT_COMMIT"
  more="$(git -C "$SRC" diff --no-renames --name-only HEAD^ HEAD | grep -vE '^(probe/libedit/|\.github/workflows/libedit-probe\.yml$)' || true)"
  [ -z "$more" ] || die "this commit changes more than the probe: $more"
  mkdir -p "$W/registry" "$W/distdir" "$W/module" "$W/stock" "$W/consumer"
  # A registry with libedit alone, so that every other module comes from the public one.
  git -C "$SRC" archive "$LIBEDIT_COMMIT" bazel_registry.json modules/libedit | tar -xf - -C "$W/registry"

  # Upstream's archive, downloaded once: it comes from one person's own site.
  url="$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["url"])' "$entry/source.json")"
  archive="$W/distdir/$(basename "$url")"
  curl -fsSL --retry 3 --retry-delay 10 -o "$archive" "$url"
  # Bazel checks these hashes too, but not those of the files that the test module is laid out from.
  python3 -I - "$entry" "$archive" <<'PY' || die "the archive or the overlay files are not what source.json names"
import base64, hashlib, json, os, sys

entry, archive = sys.argv[1:]
source = json.load(open(os.path.join(entry, "source.json")))
overlay = os.path.join(entry, "overlay")
want = {os.path.join(overlay, name): value for name, value in source["overlay"].items()}
want[archive] = source["integrity"]
files = {os.path.join(folder, name) for folder, _, names in os.walk(overlay) for name in names} | {archive}
bad = files ^ set(want)
for path in sorted(files & set(want)):
    with open(path, "rb") as f:
        got = "sha256-" + base64.b64encode(hashlib.sha256(f.read()).digest()).decode()
    if got != want[path]:
        bad.add(path)
print("%d files against source.json, %d wrong: %s" % (len(files | set(want)), len(bad), " ".join(sorted(bad))))
sys.exit(1 if bad else 0)
PY
  tar -xzf "$archive" -C "$W/stock" --strip-components=1
  tar -xzf "$archive" -C "$W/module" --strip-components=1
  cp -R "$entry/overlay/." "$W/module/"

  printf 'module(name = "libedit_probe")\n\nbazel_dep(name = "libedit", version = "%s")\n' "$VERSION" > "$W/consumer/MODULE.bazel"
  : > "$W/consumer/BUILD.bazel"
  write_bazelrc "$W/consumer"
  write_bazelrc "$W/module/bcr_test"
  say "libedit $VERSION at \`$LIBEDIT_COMMIT\`"
}

build() {
  local rc=0
  cd "$W/consumer"
  # shellcheck disable=SC2086
  $BZL build --keep_going @libedit//... 2>&1 | tee "$LOG/build.txt" || rc=$?
  say "bazel build @libedit//...: exit $rc"
  # shellcheck disable=SC2086
  $BZL mod graph > "$LOG/graph.txt" 2> "$LOG/graph-stderr.txt" || cat "$LOG/graph-stderr.txt"
  say "Modules: $(grep -oE '(gawk|ncurses|package_metadata|rules_cc|rules_cc_autoconf)@[^ ]+' "$LOG/graph.txt" | sort -u | tr '\n' ' ')"
  [ "$rc" = 0 ] || die "bazel build @libedit//...: exit $rc"
}

header() {
  local rc=0 library
  cd "$W/consumer"
  library="$(file_of @libedit//:libedit | grep '\.a$')" || die "bazel names no static library for @libedit//:libedit"
  cp "$(file_of @libedit//:config_h)" "$LOG/config.h" || die "bazel made no config.h"
  cat "$LOG/config.h"
  # The compiler that Bazel chose, and its flags, for a later read.
  # shellcheck disable=SC2086
  $BZL aquery 'mnemonic("CppCompile", @libedit//:libedit)' > "$LOG/compile-commands.txt" 2> "$LOG/aquery-stderr.txt" \
    || { cat "$LOG/aquery-stderr.txt"; die "bazel aquery of the library's compiles failed"; }
  (cd "$W/stock" && ./configure > "$LOG/configure.txt" 2>&1) || { tail -40 "$LOG/configure.txt"; die "upstream's ./configure failed"; }
  cp "$W/stock/config.h" "$LOG/config.h.configure"
  cp "$W/stock/config.log" "$LOG/configure-config.log"
  python3 -I "$SRC/probe/libedit/config_diff.py" "$LOG/config.h" "$library" "$W/stock" 2>&1 | tee "$LOG/config-diff.txt" || rc=$?
  say "$(sed -n '$p' "$LOG/config-diff.txt")"
  [ "$rc" = 0 ] || die "the generated config.h or the sources differ from upstream's ./configure"
}

terminal() {
  local headers ours theirs links
  cd "$W/consumer"
  # -H makes the compiler name each header that terminal.c reads.
  # shellcheck disable=SC2086
  $BZL build '--per_file_copt=src/terminal\.c@-H' @libedit//:libedit > "$LOG/terminal-headers.txt" 2>&1 \
    || { cat "$LOG/terminal-headers.txt"; die "terminal.c does not compile with -H"; }
  headers="$(sed -nE 's/^\.+ +//p' "$LOG/terminal-headers.txt" | tr -d '\r' | sort -u | grep -E '(^|/)(n?curses(_dll)?|term|termcap|term_entry|unctrl)\.h$' || true)"
  echo "$headers"
  ours="$(echo "$headers" | grep -E '^[^/].*external/ncurses[+~]?[^/]*/' || true)"
  theirs="$(echo "$headers" | grep -vE '^[^/].*external/ncurses[+~]?[^/]*/' || true)"
  [ -z "$theirs" ] || die "terminal.c reads terminal headers from outside the ncurses module: $(echo "$theirs" | tr '\n' ' ')"
  for h in curses.h termcap.h; do
    echo "$ours" | grep -E "/$h\$" > /dev/null || die "terminal.c does not read the ncurses module's $h"
  done
  say "terminal.c reads $(echo "$ours" | tr '\n' ' ')"

  # What the linker is given for a program: the module's library, and no -lncurses or the like.
  # shellcheck disable=SC2086
  $BZL aquery --include_param_files 'mnemonic("CppLink", @libedit//examples:tc1)' > "$LOG/link-command.txt" 2> "$LOG/aquery-stderr.txt" \
    || { cat "$LOG/aquery-stderr.txt"; die "bazel aquery of a program's link failed"; }
  links="$(grep -oE "[^][ ,'\"()]*(curses|tinfo|termcap|termlib)[^][ ,'\"()]*" "$LOG/link-command.txt" | sed 's,[^/]*\.o$,*.o,' | sort -u || true)"
  echo "$links"
  if echo "$links" | grep -E '(^|,)-l|^/' > /dev/null; then die "tc1's link names a terminal library of the machine: $(echo "$links" | tr '\n' ' ')"; fi
  for t in tc1 wtc1 readline_prompt; do check_terminal "@libedit//examples:$t"; done
}

module() {
  cd "$W/module/bcr_test"
  run_tests module //... -- line_editor_test line_editor_cc_test shared_library_test
  for t in line_editor_test line_editor_cc_test edit_shared; do check_terminal "//:$t"; done
}

layering() {
  cd "$W/module/bcr_test"
  export CC=clang
  clang --version | tee "$LOG/clang.txt"
  run_tests layering --features=layering_check //... -- line_editor_test line_editor_cc_test shared_library_test
  # shellcheck disable=SC2086
  $BZL aquery --features=layering_check 'mnemonic("CppCompile", deps(//:line_editor_test))' > "$LOG/layering-commands.txt" 2> "$LOG/aquery-stderr.txt" \
    || { cat "$LOG/aquery-stderr.txt"; die "bazel aquery of the layering check failed"; }
  grep -F fmodules-strict-decluse "$LOG/layering-commands.txt" > /dev/null || die "layering_check was not applied"
}

case "${1:-}" in
  machine | prepare | build | header | terminal | module | layering) "$1" ;;
  test)
    cd "$W/consumer"
    run_tests test @libedit//... -- tc1_test wtc1_test readline_prompt_test
    ;;
  *) echo "usage: run.sh machine|prepare|build|header|terminal|test|module|layering"; exit 2 ;;
esac
