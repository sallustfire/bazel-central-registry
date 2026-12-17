#!/usr/bin/env bash
# users.sh: build one registry user of the module under test against the pinned draft, beside a
# control that reads the public registry alone, as the "users" job's row asks.
#
# Two kinds of row:
# - dep: a root module with bazel_dep(USER_MODULE, USER_VERSION) and, in the draft only,
#   bazel_dep(DEP, DEP_VERSION), which lifts the user off the version it asks for, as it will be for
#   anyone whose graph also holds a user of DEP_VERSION. USER_TARGETS are built and USER_TESTS run
#   from there.
# - module: the user's own test module, as the registry's presubmit runs its bcr_test_module: the
#   user's source as the draft's registries serve it (fetched by `bazel vendor`), with MODULE_PATH
#   inside it as the root. The draft's copy of that root gets single_version_override(DEP,
#   DEP_VERSION), since the root may already name DEP itself, where a second bazel_dep would be
#   refused. The root's own .bazelrc is kept, and the registries are added to it. USER_SHELL runs in
#   the root first, as the presubmit's shell_commands do.
# A dep row may name ROOT_PATCH, "MODULE VERSION FILE": both roots then apply FILE, a patch that the
# user's own registry entry gives its test module, to MODULE at VERSION by single_version_override,
# as that test module does. An override counts only in the root, so a user that needs one to load
# (aos: protobuf 35.1's crate extension has no lock file, which rules_rust refuses outside the root
# module) can't load as a dependency without it. FILE is a path in the probe's checkout, which the
# job's first step has checked against the user's test module and copied into W/probe.
#
# The draft reads PIN_REGISTRY, then EXTRA_REGISTRIES (space-separated, may be empty), then the
# public registry; the control reads the public registry alone, so it has DEP as users have it today.
# First each root loads (build --nobuild of the targets and tests, which fetches and analyses what
# they need and nothing else: `bazel mod graph` evaluates every module extension in the graph and
# can fail on one that the build never uses). Then the draft must resolve DEP to DEP_VERSION, read
# from the fetched repository's MODULE.bazel (module_version.py), and DEP's registry files must come
# from PIN_REGISTRY (registry_origin.py). Then the build and the tests, and a check that the targets
# reach DEP_LABEL (a label in DEP, without its repository name).
#
# EXPECT=pass: the draft must load, build, pass its tests and reach DEP_LABEL. If it doesn't, the
# control runs the same: a control that passes makes the failure the draft's (DEP's or the pinned
# registry's); one that fails too means DEP_VERSION was not tested on this row. Either way, red.
# EXPECT=own: a failure the user has with today's DEP too. The row passes only if the draft fails
# with a line matching EXPECT_RE and the control fails with a line matching it as well: a control
# that fails for any other reason shows nothing about today's DEP.
#
# CONTROL_DEP_VERSION, if set, is the DEP version the control must be built with, read from the
# public registry: the control's root then names it (a dep row's control gets bazel_dep(DEP,
# CONTROL_DEP_VERSION), last, as the draft gets DEP_VERSION; a module row's control gets
# single_version_override). Without it the control keeps whatever the user asks for, which may be
# older than the public registry's newest. It must differ from DEP_VERSION, and a control that
# doesn't resolve it, or never fetches DEP, makes the row a probe fault (exit 2).
#
# Needs W, BZL, PIN_REGISTRY, DEP, DEP_VERSION, DEP_LABEL, USER_MODULE, USER_VERSION, USER_KIND,
# EXPECT, and the probe's module_version.py and registry_origin.py in W/probe. Exit 0 when the row
# holds, 1 when it doesn't, 2 when the probe itself could not run.
set -uo pipefail

SUMMARY="${GITHUB_STEP_SUMMARY:-/dev/null}"
: "${USER_TARGETS:=}" "${USER_TESTS:=}" "${USER_FLAGS:=}" "${USER_SHELL:=}" "${MODULE_PATH:=}"
: "${EXTRA_REGISTRIES:=}" "${EXPECT_RE:=}" "${ROOT_PATCH:=}" "${CONTROL_DEP_VERSION:=}"
read -r -a T <<< "$USER_TARGETS"
read -r -a X <<< "$USER_TESTS"
read -r -a F <<< "$USER_FLAGS"
[ "${#T[@]}" -gt 0 ] || [ "${#X[@]}" -gt 0 ] || { echo "::error::probe: the row names no target and no test"; exit 2; }
case "$USER_KIND" in dep|module) ;; *) echo "::error::probe: USER_KIND is '$USER_KIND'"; exit 2 ;; esac
case "$EXPECT" in pass) ;; own) [ -n "$EXPECT_RE" ] || { echo "::error::probe: EXPECT=own needs EXPECT_RE"; exit 2; } ;; *) echo "::error::probe: EXPECT is '$EXPECT'"; exit 2 ;; esac
[ "$CONTROL_DEP_VERSION" != "$DEP_VERSION" ] || { echo "::error::probe: CONTROL_DEP_VERSION is DEP_VERSION ($DEP_VERSION), so the control compares nothing"; exit 2; }

rcfile() {
  # rcfile DIR draft|control: the registries and settings, after the root's own .bazelrc if it has one.
  {
    if [ -s "$1/.bazelrc" ]; then echo; fi
    if [ "$2" = draft ]; then
      echo "common --registry=$PIN_REGISTRY"
      for r in $EXTRA_REGISTRIES; do echo "common --registry=$r"; done
    fi
    echo "common --registry=https://bcr.bazel.build"
    echo "common --lockfile_mode=update"
    echo "build --verbose_failures"
  } >> "$1/.bazelrc"
}

if [ "$USER_KIND" = dep ]; then
  OVR=""
  if [ -n "$ROOT_PATCH" ]; then
    read -r RM RV RP <<< "$ROOT_PATCH"
    RP="$(basename "$RP")"
    [ -f "$W/probe/$RP" ] || { echo "::error::probe: $RP is not in $W/probe"; exit 2; }
    OVR="single_version_override(module_name = \"$RM\", version = \"$RV\", patches = [\"//:$RP\"], patch_strip = 1)"
  fi
  for d in draft control; do
    R="$W/$d"
    mkdir -p "$R"
    if [ -n "$OVR" ]; then cp "$W/probe/$RP" "$R/"; fi
    {
      echo "module(name = \"${DEP//-/_}_user_$d\")"
      echo
      echo "bazel_dep(name = \"$USER_MODULE\", version = \"$USER_VERSION\")"
      if [ -n "$OVR" ]; then echo "$OVR"; fi
      # Last, so that every other line has the same number in both roots' files.
      if [ "$d" = draft ]; then echo "bazel_dep(name = \"$DEP\", version = \"$DEP_VERSION\")"; fi
      if [ "$d" = control ] && [ -n "$CONTROL_DEP_VERSION" ]; then echo "bazel_dep(name = \"$DEP\", version = \"$CONTROL_DEP_VERSION\")"; fi
    } > "$R/MODULE.bazel"
    touch "$R/BUILD.bazel"
    rcfile "$R" "$d"
  done
  DRAFT="$W/draft"; CONTROL="$W/control"
else
  # The user's source as the draft's registries serve it: its archive with the entry's patches and
  # overlay. The user's entry is the same in the pinned registry and the public one unless the
  # branch changed it, which the job's first step refuses.
  mkdir -p "$W/fetch"
  printf 'module(name = "user_fetch")\n\nbazel_dep(name = "%s", version = "%s")\n' "$USER_MODULE" "$USER_VERSION" > "$W/fetch/MODULE.bazel"
  touch "$W/fetch/BUILD.bazel"
  rcfile "$W/fetch" draft
  (cd "$W/fetch" && $BZL vendor --vendor_dir="$W/vendor" --repo="@$USER_MODULE") > "$W/vendor.txt" 2>&1 \
    || { tail -40 "$W/vendor.txt"; echo "::error::probe: bazel vendor of $USER_MODULE $USER_VERSION failed"; exit 2; }
  SRC=""
  for s in "$W/vendor/$USER_MODULE+" "$W/vendor/$USER_MODULE~"; do [ -d "$s" ] && SRC="$s"; done
  [ -n "$SRC" ] || { ls -a "$W/vendor"; echo "::error::probe: no $USER_MODULE repository under $W/vendor"; exit 2; }
  # Bazel 7's vendor leaves the source as Bazel 7 fetched it, which is not as the presubmit gets it:
  # - a WORKSPACE file that holds only workspace(name = "<repo>~"), which Bazel 7 writes into every
  #   fetched repository, and which as a root's WORKSPACE fails ("invalid user-provided repo name");
  # - no MODULE.bazel where the source and overlay have none (git, wayland); Bazel 8 and later write
  #   the registry's into the repository. It is written from the pinned registry, which holds the
  #   user's entry as is.
  for wf in WORKSPACE WORKSPACE.bazel; do
    if [ -f "$SRC/$wf" ] && [ "$(grep -vE '^[[:space:]]*(#.*)?$' "$SRC/$wf")" = "workspace(name = \"$(basename "$SRC")\")" ]; then
      rm -f -- "${SRC:?}/${wf:?}"; echo "$USER_MODULE: removed the $wf that Bazel 7 wrote into the fetched repository"
    fi
  done
  if [ ! -f "$SRC/MODULE.bazel" ]; then
    curl -fsSL --retry 3 -o "$SRC/MODULE.bazel" "$PIN_REGISTRY/modules/$USER_MODULE/$USER_VERSION/MODULE.bazel" \
      || { echo "::error::probe: no MODULE.bazel in the vendored $USER_MODULE, and none from $PIN_REGISTRY"; exit 2; }
    echo "$USER_MODULE: MODULE.bazel written from the pinned registry (Bazel 7's vendor leaves it out)"
  fi
  for d in draft control; do
    cp -R "$SRC" "$W/$d-src"
    R="$W/$d-src/${MODULE_PATH:-.}"
    [ -f "$R/MODULE.bazel" ] || { echo "::error::probe: $USER_MODULE has no MODULE.bazel at '$MODULE_PATH'"; exit 2; }
    if [ "$d" = draft ]; then
      { echo; echo "single_version_override(module_name = \"$DEP\", version = \"$DEP_VERSION\")"; } >> "$R/MODULE.bazel"
    elif [ -n "$CONTROL_DEP_VERSION" ]; then
      { echo; echo "single_version_override(module_name = \"$DEP\", version = \"$CONTROL_DEP_VERSION\")"; } >> "$R/MODULE.bazel"
    fi
    rm -f "$R/MODULE.bazel.lock"
    rcfile "$R" "$d"
    if [ -n "$USER_SHELL" ]; then (cd "$R" && bash -c "$USER_SHELL") || { echo "::error::probe: the row's shell commands failed in $d"; exit 2; }; fi
  done
  DRAFT="$W/draft-src/${MODULE_PATH:-.}"; CONTROL="$W/control-src/${MODULE_PATH:-.}"
  echo "== the draft's root: $DRAFT"; cat "$DRAFT/MODULE.bazel"; cat "$DRAFT/.bazelrc"
  if [ -n "$CONTROL_DEP_VERSION" ]; then echo "== the control's root ends: $(tail -1 "$CONTROL/MODULE.bazel")"; fi
fi

load() {
  local r=0
  (cd "$1" && $BZL build --nobuild --keep_going ${F[@]+"${F[@]}"} ${T[@]+"${T[@]}"} ${X[@]+"${X[@]}"}) > "$W/load-$2.txt" 2>&1 || r=$?
  return $r
}
build() {
  local r=0
  (cd "$1" && $BZL build --keep_going ${F[@]+"${F[@]}"} ${T[@]+"${T[@]}"} ${X[@]+"${X[@]}"}) > "$W/build-$2.txt" 2>&1 || r=$?
  return $r
}
tests() {
  local r=0
  [ "${#X[@]}" -gt 0 ] || return 0
  (cd "$1" && $BZL test ${F[@]+"${F[@]}"} --test_output=errors --test_timeout=3600 "${X[@]}") > "$W/test-$2.txt" 2>&1 || r=$?
  return $r
}
# run ROOT NAME: load, build and test; prints the stage that failed, or "passed".
run() {
  if ! load "$1" "$2"; then echo "load (exit 1)"; return 1; fi
  if ! build "$1" "$2"; then echo "build"; return 1; fi
  if ! tests "$1" "$2"; then echo "tests"; return 1; fi
  echo "passed"
}
executed() { tr -d '\r' < "$1" 2>/dev/null | grep -oE 'Executed [0-9]+ out of [0-9]+ tests?: .*' | sed -n 1p || true; }

WHAT="${T[*]}${X[*]:+; tests ${X[*]}}"
echo "### $USER_MODULE $USER_VERSION ($USER_KIND${MODULE_PATH:+ at $MODULE_PATH}) against $DEP $DEP_VERSION" >> "$SUMMARY"

DSTAGE="$(run "$DRAFT" draft)"; drc=$?
echo "draft: $DSTAGE"
for f in load build test; do [ -f "$W/$f-draft.txt" ] && { echo "::group::draft $f"; tail -60 "$W/$f-draft.txt"; echo "::endgroup::"; }; done

if [ "$drc" = 0 ]; then
  OB="$(cd "$DRAFT" && $BZL info output_base 2>/dev/null | tr -d '\r')" || { echo "::error::probe: bazel info output_base failed"; exit 2; }
  CAN=""
  for c in "$DEP+" "$DEP~"; do [ -f "$OB/external/$c/MODULE.bazel" ] && CAN="$c"; done
  [ -n "$CAN" ] || { echo "::error::$WHAT fetched no $DEP repository: it doesn't reach $DEP"; echo "- FAILED: $WHAT builds, but fetches no $DEP" >> "$SUMMARY"; exit 1; }
  vrc=0
  python3 -I "$W/probe/module_version.py" "$OB" "$CAN" "$DEP_VERSION" 2>&1 | tee "$W/versions.txt" || vrc=$?
  python3 -I "$W/probe/registry_origin.py" "$DRAFT/MODULE.bazel.lock" "$PIN_REGISTRY/" "$DEP/$DEP_VERSION" 2>&1 | tee -a "$W/versions.txt" || vrc=$?
  Q="somepath($(printf '%s + ' ${T[@]+"${T[@]}"} ${X[@]+"${X[@]}"} | sed 's/ + $//'), @@$CAN$DEP_LABEL)"
  (cd "$DRAFT" && $BZL cquery ${F[@]+"${F[@]}"} "$Q" 2>/dev/null) | tr -d '\r' | tee "$W/somepath.txt"
  # cquery prints the label by its apparent name where the root sees DEP (@libexpat//:libexpat), else
  # by its canonical one (@@libexpat+//:libexpat; @libexpat~//:libexpat on Bazel 7).
  P=0; grep -E "^@@?${DEP}[+~]?${DEP_LABEL} " "$W/somepath.txt" > /dev/null && P=1
  echo "- draft: loads, builds${X[*]:+, tests pass ($(executed "$W/test-draft.txt"))}; $(sed -n 1p "$W/versions.txt"); $([ $P = 1 ] && echo "reaches $DEP_LABEL" || echo "does NOT reach $DEP_LABEL")" >> "$SUMMARY"
  [ "$vrc" = 0 ] || { echo "::error::the draft did not resolve $DEP $DEP_VERSION from the pinned registry"; exit 1; }
  [ "$P" = 1 ] || { echo "::error::$WHAT doesn't reach $DEP_LABEL"; exit 1; }
  if [ "$EXPECT" = own ]; then echo "::error::expected the draft to fail (${EXPECT_RE}), and it passed"; exit 1; fi
  exit 0
fi

# The draft failed: the same with the control.
CSTAGE="$(run "$CONTROL" control)"; crc=$?
echo "control: $CSTAGE"
for f in load build test; do [ -f "$W/$f-control.txt" ] && { echo "::group::control $f"; tail -60 "$W/$f-control.txt"; echo "::endgroup::"; }; done
COB="$( (cd "$CONTROL" && $BZL info output_base 2>/dev/null) | tr -d '\r' || true)"
CV=""
for c in "$DEP+" "$DEP~"; do [ -f "$COB/external/$c/MODULE.bazel" ] && CV="$(python3 -I "$W/probe/module_version.py" "$COB" "$c" 2>&1 | sed -n 1p)"; done
echo "control resolved: ${CV:-$DEP not fetched}"
case "$CV" in *"@$DEP_VERSION") echo "::error::probe: the control resolved $DEP $DEP_VERSION, so it compares nothing"; exit 2 ;; esac
if [ -n "$CONTROL_DEP_VERSION" ]; then
  case "$CV" in
    *"@$CONTROL_DEP_VERSION") ;;
    *) echo "::error::probe: the control was to build with $DEP $CONTROL_DEP_VERSION, and resolved ${CV:-no $DEP at all}"; exit 2 ;;
  esac
fi
FIRST="$(cat "$W"/load-draft.txt "$W"/build-draft.txt "$W"/test-draft.txt 2>/dev/null | tr -d '\r' | grep -E '^ERROR: |error:' | sed -n 1p | cut -c1-300 || true)"

if [ "$EXPECT" = own ]; then
  M="$(cat "$W"/load-draft.txt "$W"/build-draft.txt "$W"/test-draft.txt 2>/dev/null | tr -d '\r' | grep -oE "$EXPECT_RE" | sort -u | sed -n 1,3p | tr '\n' ';' || true)"
  CM="$(cat "$W"/load-control.txt "$W"/build-control.txt "$W"/test-control.txt 2>/dev/null | tr -d '\r' | grep -oE "$EXPECT_RE" | sort -u | sed -n 1,3p | tr '\n' ';' || true)"
  CFIRST="$(cat "$W"/load-control.txt "$W"/build-control.txt "$W"/test-control.txt 2>/dev/null | tr -d '\r' | grep -E '^ERROR: |error:' | sed -n 1p | cut -c1-300 || true)"
  echo "draft matched: ${M:-nothing}"
  echo "control matched: ${CM:-nothing}"
  echo "- expected failure: draft fails at $DSTAGE (${M:-no line matching the expected error}); control (${CV:-?}) $([ "$crc" = 0 ] && echo passes || echo "fails at $CSTAGE (${CM:-no line matching the expected error})")" >> "$SUMMARY"
  [ -n "$M" ] || { echo "::error::the draft failed, but not with the expected error ($EXPECT_RE): $FIRST"; exit 1; }
  [ "$crc" != 0 ] || { echo "::error::the control passes, so this failure is the draft's: $FIRST"; exit 1; }
  [ -n "$CM" ] || { echo "::error::the control failed, but not with the expected error ($EXPECT_RE), so today's $DEP is not shown to fail the same way: $CFIRST"; exit 1; }
  exit 0
fi
if [ "$crc" = 0 ]; then
  echo "- FAILED: $WHAT fails at $DSTAGE with $DEP $DEP_VERSION and the pinned registry, and passes with the public registry alone (${CV:-?}): $DEP $DEP_VERSION's fault, or the pinned registry's. $FIRST" >> "$SUMMARY"
  echo "::error::$USER_MODULE passes with today's $DEP and fails with $DEP_VERSION from the pinned registry: $FIRST"
  exit 1
fi
echo "- NOT TESTED: fails at $DSTAGE with $DEP $DEP_VERSION, and at $CSTAGE with today's $DEP (${CV:-?}), so nothing is shown about $DEP_VERSION. $FIRST" >> "$SUMMARY"
echo "::error::$USER_MODULE fails with today's $DEP too: $DEP_VERSION not tested on this row"
exit 1
