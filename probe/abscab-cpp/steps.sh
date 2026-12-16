#!/usr/bin/env bash
# steps.sh STEP: one step of the abscab-cpp probe, as the workflow calls it.
#
# The workflow sets, before any step here: W (the work folder, holding probe/ and entry/), ROW
# (windows, mingw, macos_arm64, macos, linux_x86_64 or linux_arm64), KIND (msvc, gnu, mingw or
# mingw-gcc), MODE (fastbuild or opt), BZL (bazelisk with its startup options), USE_BAZEL_VERSION,
# PIN_REGISTRY (the fork's raw files at the pinned commit), ABSCAB_VERSION, ABSCAB_ARCHIVE_URL,
# ABSCAB_ARCHIVE_SHA256, and GRAPH_WANT; PLATFORMS_VERSION too for mingw-gcc.
#
# Steps and what they gate (exit 1 is a fault of the module or its toolchain, exit 2 a fault of
# the probe itself, so the two are never confused):
#   archive       the source archive from source.json's URL, against its SHA-256
#   suite         the anonymous consumer, as the registry's presubmit writes it (a MODULE.bazel that
#                 names only abscab-cpp), and the module graph it resolves
#   presubmit     the pinned presubmit.yml's tasks for this row and Bazel: "tasks" in the anonymous
#                 consumer, where all 12 of upstream's test cases must pass, and the
#                 bcr_test_module's in its module_path inside the source as the registry serves it
#                 (on the MinGW GCC row with that source as a real folder: see real_path_override.py)
#   origin        abscab-cpp's registry files came from the pinned commit
#   contract      report only: if a test case failed, the same test again with the compiler's
#                 floating-point contraction turned off, to show whether contraction is the cause
#   facts         the toolchain's defaults: whether it fuses a*b+c, in one expression and across
#                 statements, in this row's mode; whether OpenMP is on by default (it must not be:
#                 the module sets no OpenMP flag); the language standard the compiles get
#   openmp        report only: the ways a user turns OpenMP on with this toolchain, each tried:
#                 whether it builds, whether _OPENMP is then defined, and upstream's tests with it
#   vmecpp        a project shaped like vmecpp builds and its three test cases pass
#   layering      clang's layering_check on the module's targets, and a planted violation refused
#   gnu_ld        upstream's tests linked by GNU ld from static archives (Linux x86_64)
#   cxx17         report only, Bazel 7 rows: the suite with C++17 asked for, as a Bazel 7 user must
#   junction      report only, the MinGW GCC row: the test module through local_path_override's
#                 junction, as the registry lays it out, once from a folder whose path is shorter
#                 than external/abscab-cpp~ and once from a longer one, to show why that row doesn't
#                 use the junction
#
# Bash 3.2 throughout: the macOS rows run it under /bin/bash. No mapfile, no associative arrays,
# and every array that may be empty is expanded as ${A[@]+"${A[@]}"}.
set -uo pipefail

STEP="${1:-}"
SUMMARY="${GITHUB_STEP_SUMMARY:-/dev/null}"
# A real Python: on Windows, python3 may be the Store's stand-in, which runs nothing.
if python3 -c 'import sys' > /dev/null 2>&1; then PY=(python3 -I)
elif python -c 'import sys' > /dev/null 2>&1; then PY=(python -I)
else echo "::error::probe: no Python on this runner"; exit 2; fi
ENTRY="$W/entry"
PS="$ENTRY/presubmit.yml"
READ=("${PY[@]}" "$W/probe/presubmit.py" "$PS")

note() { echo "$*" >> "$SUMMARY"; }
die2() { echo "::error::probe: $*"; exit 2; }

# lines NAME FILE: the array NAME gets FILE's lines, CRs dropped (mapfile -t, for Bash 3.2).
lines() {
  eval "$1=()"
  local l
  while IFS= read -r l || [ -n "$l" ]; do
    eval "$1+=(\"\$l\")"
  done < <(tr -d '\r' < "$2")
}

bazel_major() { printf '%s' "${USE_BAZEL_VERSION%%.*}"; }

# The flag that asks this toolchain for C++17 (Bazel 7's toolchains default to C++14).
cxx17_flags() {
  if [ "$KIND" = msvc ]; then echo "--cxxopt=/std:c++17 --host_cxxopt=/std:c++17"
  else echo "--cxxopt=-std=c++17 --host_cxxopt=-std=c++17"; fi
}

# rc_lines: the .bazelrc lines every workspace of the probe gets.
rc_lines() {
  echo "common --registry=$PIN_REGISTRY"
  echo "common --registry=https://bcr.bazel.build"
  echo "common --lockfile_mode=update"
  if [ "$KIND" = mingw ]; then
    # The hermetic toolchain's Windows platform (MinGW-w64 ABI), as target and execution platform.
    # With host C++ detection off, no compiler of the runner's can stand in for it.
    echo "common --repo_env=BAZEL_DO_NOT_DETECT_CPP_TOOLCHAIN=1"
    echo "common --platforms=@llvm//platforms:windows_x86_64"
    echo "common --extra_execution_platforms=@llvm//platforms:windows_x86_64"
  fi
  echo "build --verbose_failures"
  echo "build --compilation_mode=${MODE:-fastbuild}"
  echo "test --test_summary=detailed"
  # Cases are counted from test.xml, which clear_cases removes first, so a test result must never
  # come from the cache: that leaves no test.xml to count.
  echo "test --nocache_test_results"
}

# workspace DIR NAME [DEP_LINES...]: a root module in DIR that depends on abscab-cpp, wired for the
# row's toolchain.
workspace() {
  local d="$1" name="$2"; shift 2
  mkdir -p "$d"
  {
    echo "module(name = \"$name\")"
    echo
    echo "bazel_dep(name = \"abscab-cpp\", version = \"$ABSCAB_VERSION\")"
    local x
    for x in ${@+"$@"}; do echo "$x"; done
    if [ "$KIND" = mingw ]; then echo; cat "$W/probe/llvm_mingw_toolchain.MODULE.bazel"; fi
  } > "$d/MODULE.bazel"
  [ -f "$d/BUILD.bazel" ] || : > "$d/BUILD.bazel"
  rc_lines > "$d/.bazelrc"
  if [ "$KIND" = mingw-gcc ]; then
    bash "$W/probe/mingw_gcc.sh" wire "$d" "$PLATFORMS_VERSION" > /dev/null || die2 "mingw_gcc.sh wire $d"
  fi
}

# testlogs DIR [FLAGS...]: the bazel-testlogs folder of the workspace in DIR, for those flags.
# bazel info doesn't apply the root module's repository names to label flags, so on the MinGW rows,
# whose .bazelrc names @llvm//platforms, it fails ("Repository '@@llvm' is not defined"). There the
# bazel-testlogs link that the last test command left in DIR names the folder instead.
testlogs() {
  local d="$1"; shift
  local tl
  # shellcheck disable=SC2086 # BZL is bazelisk and its startup options, split on purpose.
  tl="$(cd "$d" && $BZL info ${@+"$@"} bazel-testlogs 2>/dev/null | tr -d '\r')"
  if [ -z "$tl" ] && [ -d "$d/bazel-testlogs" ]; then tl="$d/bazel-testlogs"; fi
  printf '%s\n' "$tl"
}

# clear_cases DIR [FLAGS...]: remove TestAbscab's test.xml before a run, so a run that builds
# nothing can't be counted from an earlier run's file.
clear_cases() {
  local tl; tl="$(testlogs "$@")"
  [ -z "$tl" ] || rm -f "$tl"/external/abscab-cpp*/abscab/TestAbscab/test.xml
}

# cases DIR [FLAGS...]: count upstream's 12 test cases from the last test run in DIR.
cases() {
  local d="$1"; shift
  local tl; tl="$(testlogs "$d" ${@+"$@"})"
  [ -n "$tl" ] || { echo "cases: CAN'T READ: no bazel-testlogs in $d"; return 2; }
  "${PY[@]}" "$W/probe/test_xml.py" "$tl" 'external/abscab-cpp*/abscab' TestAbscab 12
}

# repo_link_kind DIR: whether abscab-cpp's repository in the output base of the workspace in DIR is
# "a real folder", "a link to <kind> <target>" (the target with forward slashes) or "missing".
# Windows' junctions are read with PowerShell, as Git Bash's test -L doesn't see every kind.
repo_link_kind() {
  local ob r t
  ob="$(cd "$1" && $BZL info output_base 2>/dev/null | tr -d '\r')"
  for r in "$ob"/external/abscab-cpp~ "$ob"/external/abscab-cpp+; do
    [ -e "$r" ] || continue
    if [ "${RUNNER_OS:-}" = Windows ]; then
      t="$(powershell.exe -NoProfile -Command "\$i = Get-Item -Force -LiteralPath '$r'; if (\$i.LinkType) { \$i.LinkType + ' ' + (\$i.Target -join ' ') }" 2>&1 | tr -d '\r')"
    elif [ -L "$r" ]; then
      t="symlink $(readlink "$r")"
    else
      t=""
    fi
    if [ -z "$t" ]; then echo "a real folder"; else echo "a link to $t" | tr '\\' '/'; fi
    return 0
  done
  echo "missing"
}

# The source as the registry serves it: the archive, the overlay files source.json lists (each with
# the hash it names), then the patches in order. Laid out once, in $W/bcrsrc.
bcr_source() {
  [ -d "$W/bcrsrc" ] && return 0
  mkdir "$W/bcrsrc" || return 2
  # A relative archive name: Git Bash's tar reads D:/... as a remote host.
  (cd "$W" && tar -xzf source.tar.gz -C bcrsrc --strip-components=1) || return 2
  "${PY[@]}" - "$ENTRY" "$W/bcrsrc" <<'PY' || return 2
import base64, hashlib, json, os, shutil, subprocess, sys
entry, dst = sys.argv[1], sys.argv[2]
src = json.load(open(os.path.join(entry, "source.json")))
def check(path, integrity):
    algo, _, b64 = integrity.partition("-")
    if base64.b64encode(hashlib.new(algo, open(path, "rb").read()).digest()).decode() != b64:
        sys.exit("probe: %s does not have the hash source.json names" % path)
for name, integrity in src.get("overlay", {}).items():
    f = os.path.join(entry, "overlay", name)
    check(f, integrity)
    os.makedirs(os.path.dirname(os.path.join(dst, name)) or dst, exist_ok=True)
    shutil.copyfile(f, os.path.join(dst, name))
    print("overlay:", name)
for name, integrity in src.get("patches", {}).items():
    f = os.path.join(entry, "patches", name)
    check(f, integrity)
    subprocess.run(["git", "-c", "core.autocrlf=false", "apply", "-p%d" % src.get("patch_strip", 0), "--whitespace=nowarn", f],
                   cwd=dst, check=True)
    print("patch:", name)
PY
  cmp "$ENTRY/MODULE.bazel" "$W/bcrsrc/MODULE.bazel" || return 2
}

step_archive() {
  cd "$W" || die2 "no $W"
  curl -fsSL --retry 3 -o source.tar.gz "$ABSCAB_ARCHIVE_URL" || die2 "could not download $ABSCAB_ARCHIVE_URL"
  local sum got
  if command -v sha256sum > /dev/null 2>&1; then sum="sha256sum"
  elif command -v shasum > /dev/null 2>&1; then sum="shasum -a 256"
  else die2 "neither sha256sum nor shasum is on PATH"; fi
  got="$($sum source.tar.gz | cut -d' ' -f1 | tr -d '\r')"
  got="${got#\\}"
  echo "sha256 by $sum: $got"
  [[ "$got" =~ ^[0-9a-f]{64}$ ]] || die2 "$sum gave no digest"
  [ "$got" = "$ABSCAB_ARCHIVE_SHA256" ] || { echo "::error::the archive has sha256 $got, not $ABSCAB_ARCHIVE_SHA256"; exit 1; }
}

step_suite() {
  workspace "$W/suite" abscab_cpp_probe_suite
  cd "$W/suite" || die2 "no suite"
  cat MODULE.bazel .bazelrc
  # shellcheck disable=SC2086
  $BZL mod graph > "$W/graph.txt" 2> "$W/graph.err" || { cat "$W/graph.err"; echo "::error::bazel mod graph failed"; exit 1; }
  grep -oE '(abscab-cpp|googletest|abseil-cpp|rules_cc|platforms|package_metadata|llvm)@[^ ]+' "$W/graph.txt" | sort -u | tr '\n' ' '; echo
  local rc=0
  # shellcheck disable=SC2086 # GRAPH_WANT is a list of name@version words.
  "${PY[@]}" "$W/probe/graph_check.py" "$W/graph.txt" $GRAPH_WANT 2>&1 | tr -d '\r' | tee "$W/graph-check.txt" || rc=$?
  note "- Graph ($GRAPH_WANT): $(sed -n '$p' "$W/graph-check.txt")"
  exit "$rc"
}

step_presubmit() {
  "${READ[@]}" tasks "$ROW" "$USE_BAZEL_VERSION" > "$W/presubmit-tasks.txt" || die2 "the presubmit could not be read"
  local TASKS t k DIR LOG brc trc fail=0 ran_suite=0
  TASKS=()
  lines TASKS "$W/presubmit-tasks.txt"
  [ "${#TASKS[@]}" -gt 0 ] || die2 "no presubmit task applies to $ROW on Bazel $USE_BAZEL_VERSION"
  echo "presubmit tasks for $ROW on Bazel $USE_BAZEL_VERSION: ${TASKS[*]}"
  note "- Presubmit tasks for $ROW on Bazel $USE_BAZEL_VERSION: ${TASKS[*]}"
  for t in "${TASKS[@]}"; do
    if [ "${t#bcr_test_module/}" != "$t" ]; then
      bcr_source || die2 "could not lay out the module's source"
      DIR="$W/bcrsrc/$("${READ[@]}" module_path | tr -d '\r')"
      [ -f "$DIR/MODULE.bazel" ] || die2 "no MODULE.bazel at the bcr_test_module's module_path"
      if [ ! -f "$DIR/.probe-wired" ]; then
        if [ "$KIND" = mingw-gcc ]; then
          # Before anything builds in the source: the archive is the source as laid out.
          "${PY[@]}" "$W/probe/real_path_override.py" "$DIR/MODULE.bazel" abscab-cpp "$W/bcrsrc" "$W/bcrsrc-real.tar.gz" ||
            die2 "could not give the test module abscab-cpp as a real folder"
        fi
        [ "$KIND" != mingw ] || { echo; cat "$W/probe/llvm_mingw_toolchain.MODULE.bazel"; } >> "$DIR/MODULE.bazel"
        { echo; rc_lines; } >> "$DIR/.bazelrc"
        [ "$KIND" != mingw-gcc ] || bash "$W/probe/mingw_gcc.sh" wire "$DIR" "$PLATFORMS_VERSION" || die2 "wire"
        : > "$DIR/.probe-wired"
        echo "bcr_test_module:"; cat "$DIR/MODULE.bazel" "$DIR/.bazelrc"
      fi
    else
      DIR="$W/suite"
      ran_suite=1
    fi
    local BT TT BF TF EV
    BT=(); TT=(); BF=(); TF=(); EV=()
    for k in build_targets test_targets build_flags test_flags; do
      "${READ[@]}" get "$t" "$k" > "$W/presubmit-$k.txt" || die2 "$t $k could not be read"
    done
    "${READ[@]}" env "$t" > "$W/presubmit-env.txt" || die2 "$t environment could not be read"
    lines BT "$W/presubmit-build_targets.txt"
    lines TT "$W/presubmit-test_targets.txt"
    lines BF "$W/presubmit-build_flags.txt"
    lines TF "$W/presubmit-test_flags.txt"
    lines EV "$W/presubmit-env.txt"
    [ "${#BT[@]}" -gt 0 ] || [ "${#TT[@]}" -gt 0 ] || die2 "$t has no targets"
    LOG="$W/presubmit-${t//\//-}.txt"
    echo "== $t in $DIR: build ${BT[*]:-nothing} (${BF[*]:-no flags}); test ${TT[*]:-nothing} (${TF[*]:-no flags}); env ${EV[*]:-none}" | tee "$LOG"
    brc=0; trc=0
    if [ "${#BT[@]}" -gt 0 ]; then
      # shellcheck disable=SC2086
      (cd "$DIR" && env ${EV[@]+"${EV[@]}"} $BZL build ${BF[@]+"${BF[@]}"} -- "${BT[@]}") 2>&1 | tee -a "$LOG" || brc=$?
    fi
    if [ "${#TT[@]}" -gt 0 ]; then
      [ "$DIR" != "$W/suite" ] || clear_cases "$W/suite" ${TF[@]+"${TF[@]}"}
      # shellcheck disable=SC2086
      (cd "$DIR" && env ${EV[@]+"${EV[@]}"} $BZL test --test_output=errors ${TF[@]+"${TF[@]}"} -- "${TT[@]}") 2>&1 | tee -a "$LOG" || trc=$?
    fi
    note "- presubmit $t: build ${BT[*]:-nothing}: exit $brc; test ${TT[*]:-nothing}: exit $trc"
    if [ "$brc" != 0 ] || [ "$trc" != 0 ]; then echo "::error::presubmit $t: build exit $brc, test exit $trc"; fail=1; fi
    if [ "$DIR" = "$W/suite" ]; then
      cp "$W/presubmit-test_flags.txt" "$W/suite-test-flags.txt"
      cp "$W/presubmit-env.txt" "$W/suite-env.txt"
      local c=0
      cases "$W/suite" ${TF[@]+"${TF[@]}"} 2>&1 | tr -d '\r' | tee "$W/suite-cases.txt" || c=$?
      note "- upstream's test cases: $(sed -n '$p' "$W/suite-cases.txt")"
      [ "$c" = 2 ] && [ "$trc" = 0 ] && die2 "the tests passed but their cases couldn't be counted"
      [ "$c" = 0 ] || fail=1
    else
      if tr -d '\r' < "$LOG" | grep -qE '^//:consumer_test +(\(cached\) )?PASSED'; then
        note "- bcr_test_module: //:consumer_test passed"
      else
        note "- bcr_test_module: //:consumer_test did NOT pass"; fail=1
      fi
      if [ "$KIND" = mingw-gcc ]; then
        # The guard on the layout: Bazel's repository for abscab-cpp must not lead to the laid-out
        # source (Bazel 9 and later may link it into their own repository cache, which is fine).
        local how; how="$(repo_link_kind "$DIR")"
        echo "abscab-cpp's repository in the output base: $how"
        note "- bcr_test_module: abscab-cpp's repository in the output base is $how"
        case "$(printf '%s' "$how" | tr 'A-Z' 'a-z')" in
          missing|*" $(printf '%s' "$W/bcrsrc" | tr 'A-Z' 'a-z')"|*" $(printf '%s' "$W/bcrsrc" | tr 'A-Z' 'a-z')/")
            die2 "the test module's abscab-cpp still leads to the laid-out source: $how" ;;
        esac
      fi
    fi
  done
  [ "$ran_suite" = 1 ] || note "- The presubmit runs no suite on $ROW at Bazel $USE_BAZEL_VERSION (by design: Bazel 7 runs the test module alone)"
  exit "$fail"
}

step_origin() {
  cd "$W/suite" || die2 "no suite"
  "${PY[@]}" "$W/probe/registry_origin.py" MODULE.bazel.lock "$PIN_REGISTRY/" "abscab-cpp/$ABSCAB_VERSION"
}

# Report only. Runs when the suite's cases were counted and one failed.
step_contract() {
  [ -f "$W/suite-cases.txt" ] || { note "- Contraction check: no suite ran on this row"; exit 0; }
  if [ "$(sed -n '$p' "$W/suite-cases.txt" | sed -n 's/^cases: [0-9]* passed, \([0-9]*\) failed.*/\1/p')" = 0 ]; then
    note "- Contraction check: not needed, every case passed"; exit 0
  fi
  local f TF EV
  TF=(); EV=()
  if [ "$KIND" = msvc ]; then
    # cl.exe contracts only under /fp:contract or /fp:fast, and the default /fp:precise is neither.
    note "- Contraction check: not applicable to cl.exe, which contracts only under /fp:contract or /fp:fast"
    grep '^FAILED' "$W/suite-cases.txt" | sed 's/^/  - failed: /' >> "$SUMMARY" || true
    exit 0
  fi
  f="--copt=-ffp-contract=off"
  # The suite task's own flags and environment, then contraction off.
  lines TF "$W/suite-test-flags.txt"
  lines EV "$W/suite-env.txt"
  local rc=0
  # shellcheck disable=SC2086
  clear_cases "$W/suite" ${TF[@]+"${TF[@]}"} $f
  # shellcheck disable=SC2086
  (cd "$W/suite" && env ${EV[@]+"${EV[@]}"} $BZL test --test_output=errors ${TF[@]+"${TF[@]}"} $f -- "@abscab-cpp//abscab:TestAbscab") > "$W/contract-off.txt" 2>&1 || rc=$?
  cases "$W/suite" ${TF[@]+"${TF[@]}"} $f 2>&1 | tr -d '\r' | tee "$W/contract-cases.txt" || true
  note "- Contraction check, the suite again with $f (report only): exit $rc; $(sed -n '$p' "$W/contract-cases.txt")"
  grep '^FAILED' "$W/suite-cases.txt" | sed 's/^/  - before: /' >> "$SUMMARY" || true
  exit 0
}

# lib_compile_args DIR [FLAGS...]: the library's own compile command lines, one argument a line.
lib_compile_args() {
  local d="$1"; shift
  # compiler_param_file off: cl.exe's arguments would otherwise sit in a param file aquery may not list.
  # shellcheck disable=SC2086
  (cd "$d" && $BZL aquery --features=-compiler_param_file --include_param_files --output=jsonproto ${@+"$@"} \
    "mnemonic('CppCompile', @abscab-cpp//abscab:abscab)" 2>/dev/null) > "$W/lib-aquery.json" || return 2
  "${PY[@]}" -c '
import json, sys
acts = json.load(open(sys.argv[1])).get("actions", [])
if not acts:
    sys.exit(2)
for a in acts:
    for x in a.get("arguments", []):
        print(x)
' "$W/lib-aquery.json"
}

facts_workspace() {
  [ -d "$W/facts" ] && return 0
  mkdir -p "$W/facts"
  cp "$W"/probe/facts/* "$W/facts/"
  workspace "$W/facts" abscab_cpp_probe_facts 'bazel_dep(name = "rules_cc", version = "0.0.10")'
}

# run_report TARGET [FLAGS...]: build and run one of the facts programs; prints its output.
run_report() {
  local tgt="$1"; shift
  # shellcheck disable=SC2086
  (cd "$W/facts" && $BZL run --ui_event_filters=-info,-stdout,-stderr --noshow_progress ${@+"$@"} "//:$tgt") 2>&1 | tr -d '\r'
}

step_facts() {
  facts_workspace
  local fail=0 out args std opt
  out="$(run_report contract_report)" || { echo "$out"; echo "::error::contract_report did not run"; exit 1; }
  echo "$out"
  note "- Contraction, $MODE: $(printf '%s\n' "$out" | grep '^contract_report:' | sed 's/^contract_report: //')"
  out="$(run_report openmp_report)" || { echo "$out"; echo "::error::openmp_report did not run"; exit 1; }
  echo "$out"
  note "- OpenMP by default: $(printf '%s\n' "$out" | grep '^openmp_report: _OPENMP' | sed 's/^openmp_report: //')"
  printf '%s\n' "$out" | grep -q '^openmp_report: _OPENMP is not defined' || { echo "::error::OpenMP is on with no flag asked for"; fail=1; }
  # The library's compile as the presubmit's own consumer gets it.
  args="$(lib_compile_args "$W/suite" | tr -d '\r')" || die2 "aquery listed no compile of the library"
  printf '%s\n' "$args" > "$W/lib-compile-args.txt"
  if printf '%s\n' "$args" | grep -qiE '^(-f|/)openmp'; then echo "::error::the library's compile turns OpenMP on"; fail=1; fi
  std="$(printf '%s\n' "$args" | grep -E '^(-std=|/std:)' | sort -u | tr '\n' ' ')"
  opt="$(printf '%s\n' "$args" | grep -E '^(-O[0-9sgz]?|/O[12dx])$' | sort -u | tr '\n' ' ')"
  note "- The library's compile in the anonymous consumer: standard ${std:-none named, so the compiler default}; optimisation ${opt:-none named}; no OpenMP flag: $([ $fail = 0 ] && echo yes || echo NO)"
  exit "$fail"
}

# One way to turn OpenMP on: its name and flags. Report only.
openmp_try() {
  local name="$1"; shift
  local extra rc out def tc
  extra=()
  # shellcheck disable=SC2207 # two flags, no spaces inside either
  [ "$(bazel_major)" != 7 ] || extra=($(cxx17_flags))
  out="$(run_report openmp_report "$@" ${extra[@]+"${extra[@]}"})"; rc=$?
  printf '%s\n' "$out" > "$W/openmp-$(printf '%s' "$name" | tr -c 'A-Za-z0-9' '_').txt"
  if [ "$rc" != 0 ]; then
    def="did not build or run (exit $rc): $(printf '%s\n' "$out" | grep -m1 -iE 'error|unsupported|not found|cannot' | cut -c1-200)"
    note "- OpenMP via $name ($*): $def"
    return 0
  fi
  def="$(printf '%s\n' "$out" | grep '^openmp_report: _OPENMP' | sed 's/^openmp_report: //')"
  tc=0
  clear_cases "$W/facts" "$@" ${extra[@]+"${extra[@]}"}
  # shellcheck disable=SC2086
  (cd "$W/facts" && $BZL test --test_output=errors "$@" ${extra[@]+"${extra[@]}"} -- "@abscab-cpp//abscab:TestAbscab") > "$W/openmp-test.txt" 2>&1 || tc=$?
  local counted; counted="$(cases "$W/facts" "$@" ${extra[@]+"${extra[@]}"} 2>&1 | tr -d '\r' | sed -n '$p')"
  note "- OpenMP via $name ($*): builds; $def; upstream's tests with it: exit $tc, $counted"
}

# libomp_bottle: prints the Homebrew bottle tag for this Mac and exits 0 when Homebrew has a
# prebuilt libomp for it; otherwise prints why not and exits 1.
libomp_bottle() {
  local tag
  tag="$(HOMEBREW_NO_AUTO_UPDATE=1 brew ruby -e 'print Utils::Bottles.tag.to_s' 2>/dev/null | tr -d '\r')"
  [ -n "$tag" ] || { echo "Homebrew did not name this Mac's bottle tag"; return 1; }
  HOMEBREW_NO_AUTO_UPDATE=1 brew info --json=v2 libomp > "$W/brew-libomp-info.json" 2>/dev/null ||
    { echo "brew info libomp failed"; return 1; }
  "${PY[@]}" - "$W/brew-libomp-info.json" "$tag" <<'PY_BOTTLE'
import json, sys
info, tag = json.load(open(sys.argv[1])), sys.argv[2]
files = ((info.get("formulae") or [{}])[0].get("bottle") or {}).get("stable", {}).get("files", {})
if tag in files or "all" in files:
    print(tag)
else:
    print("Homebrew has no prebuilt libomp for %s (it has %s), so it is not built from source here"
          % (tag, ", ".join(sorted(files)) or "none"))
    sys.exit(1)
PY_BOTTLE
}

step_openmp() {
  facts_workspace
  case "$KIND" in
    msvc)
      openmp_try "cl.exe /openmp" --copt=/openmp
      openmp_try "cl.exe /openmp:llvm" --copt=/openmp:llvm
      ;;
    gnu)
      # vmecpp's own flags, from its .bazelrc.
      openmp_try "vmecpp's flags" --copt=-fopenmp --linkopt=-lgomp
      openmp_try "-fopenmp to compile and link" --copt=-fopenmp --linkopt=-fopenmp
      if [ "$(uname -s)" = Darwin ]; then
        local p="" why="Homebrew is not on this runner"
        if command -v brew > /dev/null 2>&1; then
          p="$(brew --prefix libomp 2>/dev/null || true)"
          if [ -z "$p" ] || [ ! -f "$p/include/omp.h" ]; then
            p=""
            # A prebuilt libomp only. Where Homebrew has none for this macOS (the Intel image of the
            # first run), it builds cmake and libomp from source, which outlasts the step.
            why="$(libomp_bottle)" && {
              HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK=1 \
                brew install --quiet --force-bottle libomp > "$W/brew-libomp.txt" 2>&1 || true
              p="$(brew --prefix libomp 2>/dev/null || true)"
              why="the prebuilt libomp ($why) did not install: $(grep -m1 -iE 'error|warning' "$W/brew-libomp.txt" | cut -c1-160)"
            }
          fi
        fi
        if [ -n "$p" ] && [ -f "$p/include/omp.h" ]; then
          note "- Homebrew libomp: $(brew list --versions libomp 2>/dev/null)"
          # The include folder goes in through the toolchain's own configuration (BAZEL_CXXOPTS,
          # whose default -std=c++17 it replaces, so that is named too), so Bazel counts it as a
          # built-in one: an -I to it in copts would be refused as an include from outside the build.
          openmp_try "Apple clang with Homebrew's libomp" "--repo_env=BAZEL_CXXOPTS=-std=c++17:-I$p/include" \
            --copt=-Xpreprocessor --copt=-fopenmp "--linkopt=-L$p/lib" --linkopt=-lomp
        else
          note "- OpenMP via Homebrew's libomp: not tried: $why"
        fi
      fi
      ;;
    mingw|mingw-gcc)
      openmp_try "-fopenmp to compile and link" --copt=-fopenmp --linkopt=-fopenmp
      ;;
    *) die2 "unknown KIND $KIND" ;;
  esac
  exit 0
}

step_vmecpp() {
  local d="$W/vmecpp" std
  mkdir -p "$d"
  cp -r "$W/probe/vmecpp_shaped/." "$d/"
  # vmecpp compiles C++20.
  if [ "$KIND" = msvc ]; then std="/std:c++20"; else std="-std=c++20"; fi
  { rc_lines; echo "build --cxxopt=$std --host_cxxopt=$std"; } > "$d/.bazelrc"
  cat "$d/MODULE.bazel" "$d/.bazelrc"
  local rc=0 tl
  # shellcheck disable=SC2086
  (cd "$d" && $BZL test --test_output=errors //...) 2>&1 | tee "$W/vmecpp.txt" || rc=$?
  (cd "$d" && $BZL mod graph 2>/dev/null) | grep -oE '(abscab-cpp|googletest|abseil-cpp|rules_cc)@[^ ]+' | sort -u | tr '\n' ' ' > "$W/vmecpp-graph.txt"
  tl="$(testlogs "$d")"
  local c=0
  "${PY[@]}" "$W/probe/test_xml.py" "$tl" app field_test 3 2>&1 | tr -d '\r' | tee "$W/vmecpp-cases.txt" || c=$?
  note "- vmecpp-shaped project (C++20; $(cat "$W/vmecpp-graph.txt")): exit $rc; $(sed -n '$p' "$W/vmecpp-cases.txt")"
  [ "$rc" = 0 ] && [ "$c" = 0 ]
}

step_layering() {
  facts_workspace
  if [ "$(uname -s)" = Linux ]; then
    command -v clang > /dev/null || die2 "no clang on this image"
    export CC=clang
  fi
  local L rc=0 m prc=0 P
  L=(--features=layering_check)
  clear_cases "$W/suite" "${L[@]}"
  # shellcheck disable=SC2086
  (cd "$W/suite" && $BZL test "${L[@]}" --test_output=errors -- "@abscab-cpp//...") 2>&1 | tee "$W/layering.txt" || rc=$?
  local c=0
  cases "$W/suite" "${L[@]}" 2>&1 | tr -d '\r' | tee "$W/layering-cases.txt" || c=$?
  # shellcheck disable=SC2086
  (cd "$W/suite" && $BZL aquery "${L[@]}" --output=text "mnemonic('CppCompile', @abscab-cpp//abscab:all + @abscab-cpp//test_util:all)") > "$W/layering-aquery.txt" 2>&1
  m=$(grep -c 'fmodules-strict-decluse' "$W/layering-aquery.txt" || true)
  local n; n=$(grep -c 'Mnemonic: CppCompile' "$W/layering-aquery.txt" || true)
  # shellcheck disable=SC2086
  (cd "$W/facts" && $BZL build "${L[@]}" //:planted_layering) > "$W/layering-planted.txt" 2>&1 || prc=$?
  if grep -qE "does not depend on a module exporting '[^']*abscab\.hh'" "$W/layering-planted.txt"; then P=refused; else P="NOT refused"; fi
  note "- layering_check${CC:+ (CC=$CC)}: exit $rc, $(sed -n '$p' "$W/layering-cases.txt"); the check in $m of $n compile(s); planted violation $P (exit $prc)"
  [ "$rc" = 0 ] && [ "$c" = 0 ] || exit 1
  [ "$n" -gt 0 ] && [ "$m" = "$n" ] || { echo "::error::layering_check was applied to $m of $n compiles"; exit 1; }
  [ "$prc" != 0 ] && [ "$P" = refused ] || { echo "::error::the planted violation was not refused"; tail -20 "$W/layering-planted.txt"; exit 1; }
}

step_gnu_ld() {
  # The auto-configured toolchain links with lld or gold when the image has them, and with
  # start-end-lib, which GNU ld lacks. So: GNU ld named last, start-end-lib off, static archives.
  local F rc=0 c=0
  F=(--linkopt=-fuse-ld=bfd --features=-supports_start_end_lib --dynamic_mode=off)
  clear_cases "$W/suite" "${F[@]}"
  # shellcheck disable=SC2086
  (cd "$W/suite" && $BZL test "${F[@]}" --test_output=errors -- "@abscab-cpp//...") 2>&1 | tee "$W/gnu-ld.txt" || rc=$?
  cases "$W/suite" "${F[@]}" 2>&1 | tr -d '\r' | tee "$W/gnu-ld-cases.txt" || c=$?
  local ER bin cm g d lastld
  ER="$(cd "$W/suite" && $BZL info "${F[@]}" execution_root 2>/dev/null)"
  bin="$(cd "$W/suite" && $BZL cquery "${F[@]}" --output=files "@abscab-cpp//abscab:TestAbscab" 2>/dev/null | sed -n 1p)"
  [ -n "$bin" ] && [ -f "$ER/$bin" ] || die2 "no test binary listed"
  cm="$(readelf -p .comment "$ER/$bin" | grep -oE 'Linker: .*' || true)"
  g="$(readelf -S -W "$ER/$bin" | grep -c 'gnu.gold-version' || true)"
  d="$(readelf -d "$ER/$bin" | grep -E 'NEEDED.*(abscab|gtest|test_util)' || true)"
  (cd "$W/suite" && $BZL aquery "${F[@]}" --output=jsonproto "mnemonic('CppLink', @abscab-cpp//abscab:TestAbscab)" 2>/dev/null) > "$W/gnu-ld-aquery.json"
  lastld="$("${PY[@]}" -c '
import json, sys
acts = json.load(open(sys.argv[1])).get("actions", [])
ld = [x for a in acts for x in a.get("arguments", []) if x.startswith("-fuse-ld=")]
print(ld[-1] if ld else "none")
' "$W/gnu-ld-aquery.json")"
  note "- GNU ld, static: exit $rc, $(sed -n '$p' "$W/gnu-ld-cases.txt"); last linker flag $lastld; lld mark: ${cm:-none}; gold note: $g; NEEDED of the module's own: ${d:-none}"
  [ "$rc" = 0 ] && [ "$c" = 0 ] || exit 1
  [ "$lastld" = "-fuse-ld=bfd" ] && [ -z "$cm" ] && [ "$g" = 0 ] && [ -z "$d" ] || { echo "::error::GNU ld did not link the test as asked"; exit 1; }
}

# Report only: what a Bazel 7 user who asks for C++17 gets.
step_cxx17() {
  [ "$(bazel_major)" = 7 ] || { note "- C++17 suite: not a Bazel 7 row"; exit 0; }
  local f rc=0
  f="$(cxx17_flags)"
  # shellcheck disable=SC2086
  clear_cases "$W/suite" $f
  # shellcheck disable=SC2086
  (cd "$W/suite" && $BZL test --test_output=errors $f -- "@abscab-cpp//...") > "$W/cxx17.txt" 2>&1 || rc=$?
  # shellcheck disable=SC2086
  cases "$W/suite" $f 2>&1 | tr -d '\r' | tee "$W/cxx17-cases.txt" || true
  note "- Bazel 7 with $f (report only; the presubmit runs no suite here): exit $rc; $(sed -n '$p' "$W/cxx17-cases.txt")"
  exit 0
}

# Report only, for the MinGW GCC row. The test module as the registry lays it out, with abscab-cpp
# through local_path_override(path = ".."), which Bazel on Windows makes a junction from
# external/abscab-cpp~ to that folder. GCC there swaps each non-system path it opens for the fully
# resolved one whenever that is shorter (libcpp's find_file_in_dir), so with the folder at a path
# shorter than external/abscab-cpp~ the module's files come back as absolute paths outside the
# execution root, which Bazel refuses; at a longer path they stay relative. Both run here, each from
# a fresh copy of the source as laid out, so the row shows the cause rather than only avoiding it.
step_junction() {
  local short long d rc v
  short="$W/j"
  long="$W/junction-target-longer-than-external-abscab-cpp"
  [ -f "$W/bcrsrc-real.tar.gz" ] || die2 "the presubmit step packed no source"
  for d in "$short" "$long"; do
    rm -rf "$d"; mkdir -p "$d"
    (cd "$d" && tar -xzf ../"$(basename "$W/bcrsrc-real.tar.gz")") || die2 "could not unpack the source in $d"
    v="$d/$("${READ[@]}" module_path | tr -d '\r')"
    [ -f "$v/MODULE.bazel" ] || die2 "no test module in $d"
    tr -d '\r' < "$v/MODULE.bazel" | grep -q 'local_path_override' || die2 "the copy in $d has no local_path_override"
    { echo; rc_lines; } >> "$v/.bazelrc"
    bash "$W/probe/mingw_gcc.sh" wire "$v" "$PLATFORMS_VERSION" > /dev/null || die2 "wire $v"
    rc=0
    # shellcheck disable=SC2086
    (cd "$v" && $BZL test --test_output=errors //...) > "$d.txt" 2>&1 || rc=$?
    echo "== the test module through the junction to $d (${#d} characters): exit $rc"
    tr -d '\r' < "$d.txt" | grep -E "ERROR|absolute path|^  '|consumer_test +(PASSED|FAILED)" | head -12
    echo "abscab-cpp's repository: $(repo_link_kind "$v")"
    if [ "$rc" = 0 ] && tr -d '\r' < "$d.txt" | grep -qE '^//:consumer_test +PASSED'; then
      note "- Report only: the test module through the junction to a folder of ${#d} characters (external/abscab-cpp~ has 20): //:consumer_test passed"
    else
      note "- Report only: the test module through the junction to a folder of ${#d} characters (external/abscab-cpp~ has 20): exit $rc, $(tr -d '\r' < "$d.txt" | grep -E "^  '[A-Za-z]:/" | tr -d " '" | tr '\n' ' ')$(tr -d '\r' < "$d.txt" | grep -m1 -E 'ERROR' | cut -c1-160)"
    fi
    (cd "$v" && $BZL shutdown) > /dev/null 2>&1 || true
  done
  exit 0
}

case "$STEP" in
  archive|suite|presubmit|origin|contract|facts|openmp|vmecpp|layering|gnu_ld|cxx17|junction) "step_$STEP" ;;
  *) die2 "unknown step '$STEP'" ;;
esac
