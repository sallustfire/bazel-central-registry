#!/bin/bash
# toolchain.sh KIND ROLE DIR: give the Bazel tree in DIR the row's toolchain, and write the
# probe's settings into DIR/.bazelrc (appended, after a marker line).
#
# KIND: msvc, apple and gnu use Bazel's own C toolchain for the machine and add nothing.
#   clang-cl: Bazel's clang-cl toolchain (@local_config_cc//:cc-toolchain-x64_windows-clang-cl,
#   from rules_cc's cc_configure extension, which takes clang-cl from BAZEL_LLVM), chosen by a
#   platform with the x86_64, windows and clang-cl constraints, //probe_platform:x64_windows-clang-cl.
#   mingw: the llvm module's hermetic clang and lld for x86_64-w64-windows-gnu
#   (llvm_mingw_toolchain.bazel), with Bazel's host C++ toolchain detection off, and the llvm
#   module's Windows platform as target and execution platform.
#   mingw-gcc: Bazel's own MinGW-w64 GCC toolchain (MSYS2's GCC, from BAZEL_SH), the floor row's,
#   wired by mingw_gcc.sh: bazel_tools' cc_configure extension, a platform with x86_64, windows and
#   bazel_tools' mingw constraint as target and execution platform, and -static on every link.
# ROLE: consumer, a fresh module that depends on xz; root, xz's own tree as the root module (the
#   presubmit's bcr_test_module task, module_path ""); dep, xz's tree read by bcr_test/ through
#   local_path_override (no .bazelrc: Bazel reads the root's); test, bcr_test/ itself.
#
# Where they go:
# - clang-cl: the extension's local_config_cc must be visible from the root module, for
#   --extra_toolchains, and the platform names @platforms. consumer and test get platforms 0.0.9
#   (xz's own floor) and the extension; the consumer also gets rules_cc 0.2.9 (xz's floor), which
#   bcr_test/ depends on already, for the extension's file. These lift nothing: xz's own floors
#   are the same. root gets the extension alone, since xz depends on both already and a second
#   bazel_dep of one is an error; dep gets nothing. Each root gets the platform.
#   RULES_CC_FORCE, when set, is the rules_cc that the row requires in place of the floor: the
#   consumer's bazel_dep names it, and root gets a single_version_override to it (xz's MODULE.bazel
#   has a bazel_dep on rules_cc already). test gets none: bcr_test/ asks for 0.2.22 itself, newer
#   than any rules_cc a row requires.
# - mingw: consumer, root and dep get the toolchain lines. test gets only the llvm bazel_dep, for
#   the @llvm platform its .bazelrc names: a second copy of the toolchain tags, beside those of the
#   tree it reads through local_path_override, makes the llvm extension declare each toolchain
#   twice, which Bazel 10.0.0rc4 refuses ("conflicts with existing toolchain rule").
# - mingw-gcc: consumer, root and test get mingw_gcc.sh's lines, after the probe's settings; dep gets
#   nothing, as bcr_test/ is the root module there and names the toolchain itself. mingw_gcc.sh adds a
#   bazel_dep on platforms at PLATFORMS_VERSION where the tree has none (the consumer, bcr_test/), the
#   version the row's graph resolves anyway.
# For root and dep, xz's MODULE.bazel changes here, after layout.sh has checked it is the entry's.
#
# Reads W (the probe's work folder: W/probe holds this file's neighbours), PIN_REGISTRY, and for
# clang-cl BAZEL_LLVM and RULES_CC_FORCE (may be empty), for mingw-gcc PLATFORMS_VERSION, from the
# environment.
set -eu
[ $# = 3 ] || { echo "usage: toolchain.sh KIND ROLE DIR"; exit 2; }
KIND=$1; ROLE=$2; D=$3
case "$KIND" in msvc|apple|gnu|clang-cl|mingw|mingw-gcc) ;; *) echo "::error::toolchain.sh: unknown kind $KIND"; exit 2 ;; esac
case "$ROLE" in consumer|root|dep|test) ;; *) echo "::error::toolchain.sh: unknown role $ROLE"; exit 2 ;; esac
[ -f "$D/MODULE.bazel" ] || { echo "::error::toolchain.sh: no MODULE.bazel in $D"; exit 2; }
M="$D/MODULE.bazel"
EXT='cc_configure = use_extension("@rules_cc//cc:extensions.bzl", "cc_configure_extension")'
USE='use_repo(cc_configure, "local_config_cc")'
PLATFORMS_DEP='bazel_dep(name = "platforms", version = "0.0.9")'
RULES_CC_FORCE="${RULES_CC_FORCE:-}"
if [ -n "$RULES_CC_FORCE" ] && [ "$KIND" != clang-cl ]; then
  echo "::error::toolchain.sh: RULES_CC_FORCE ($RULES_CC_FORCE) is for clang-cl rows only"; exit 2
fi
RULES_CC_DEP="bazel_dep(name = \"rules_cc\", version = \"${RULES_CC_FORCE:-0.2.9}\")"
RULES_CC_OVERRIDE=""
[ -z "$RULES_CC_FORCE" ] || RULES_CC_OVERRIDE="single_version_override(module_name = \"rules_cc\", version = \"$RULES_CC_FORCE\")"
if [ "$KIND" = clang-cl ]; then
  case "$ROLE" in
    consumer) printf '\n# Added by the CI probe: clang-cl.\n%s\n%s\n%s\n%s\n' "$PLATFORMS_DEP" "$RULES_CC_DEP" "$EXT" "$USE" >> "$M" ;;
    test) printf '\n# Added by the CI probe: clang-cl.\n%s\n%s\n%s\n' "$PLATFORMS_DEP" "$EXT" "$USE" >> "$M" ;;
    root)
      printf '\n# Added by the CI probe: clang-cl.\n%s\n%s\n' "$EXT" "$USE" >> "$M"
      [ -z "$RULES_CC_OVERRIDE" ] || printf '%s\n' "$RULES_CC_OVERRIDE" >> "$M"
      ;;
    dep) ;;
  esac
  if [ "$ROLE" != dep ]; then
    mkdir -p "$D/probe_platform"
    {
      echo '# Added by the CI probe: the platform that selects Bazel'"'"'s clang-cl toolchain.'
      echo 'platform(name = "x64_windows-clang-cl", constraint_values = ["@platforms//cpu:x86_64", "@platforms//os:windows", "@bazel_tools//tools/cpp:clang-cl"])'
    } > "$D/probe_platform/BUILD.bazel"
  fi
elif [ "$KIND" = mingw ]; then
  if [ "$ROLE" = test ]; then
    DEP="$(grep -xE 'bazel_dep\(name = "llvm", version = "[^"]+"\)' "$W/probe/llvm_mingw_toolchain.bazel")" \
      || { echo "::error::toolchain.sh: no llvm bazel_dep line in llvm_mingw_toolchain.bazel"; exit 2; }
    printf '\n%s\n' "$DEP" >> "$M"
  else
    { echo; cat "$W/probe/llvm_mingw_toolchain.bazel"; } >> "$M"
  fi
fi
[ "$ROLE" != dep ] || exit 0
{
  echo
  echo "# Added by the CI probe."
  echo "common --registry=$PIN_REGISTRY"
  echo "common --registry=https://bcr.bazel.build"
  if [ "$ROLE" = consumer ]; then echo "common --lockfile_mode=update"; else echo "common --lockfile_mode=off"; fi
  echo "build --verbose_failures"
  if [ "$KIND" = clang-cl ]; then
    echo "common --extra_toolchains=@local_config_cc//:cc-toolchain-x64_windows-clang-cl"
    echo "common --extra_execution_platforms=//probe_platform:x64_windows-clang-cl"
    echo "common --platforms=//probe_platform:x64_windows-clang-cl"
  elif [ "$KIND" = mingw ]; then
    echo "common --repo_env=BAZEL_DO_NOT_DETECT_CPP_TOOLCHAIN=1"
    echo "common --platforms=@llvm//platforms:windows_x86_64"
    echo "common --extra_execution_platforms=@llvm//platforms:windows_x86_64"
  fi
} >> "$D/.bazelrc"
if [ "$KIND" = mingw-gcc ]; then
  bash "$W/probe/mingw_gcc.sh" wire "$D" "${PLATFORMS_VERSION:?PLATFORMS_VERSION is not set}"
fi
echo "toolchain.sh: $KIND, $ROLE: $D"
