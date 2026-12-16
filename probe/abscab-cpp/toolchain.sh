#!/usr/bin/env bash
# toolchain.sh KIND ARCH: record the runner and its toolchain, fix Bazel's version, and write to
# $GITHUB_ENV what every later step needs: KIND, BZL, GRAPH_WANT, and on Windows BAZEL_SH (and
# BAZEL_VC for cl.exe). KIND is msvc, gnu, mingw or mingw-gcc; ARCH is what uname -m must say.
set -euo pipefail
KIND="$1"; ARCH="$2"
ENV_OUT="${GITHUB_ENV:-/dev/null}"
echo "Runner image: ${ImageOS:-?} ${ImageVersion:-?}"
BZL="bazelisk --nosystem_rc --nohome_rc"
case "${RUNNER_OS:-$(uname -s)}" in
  Windows)
    if [ -x /c/msys64/usr/bin/bash.exe ]; then SH='C:\msys64\usr\bin\bash.exe'; else SH='C:\Program Files\Git\usr\bin\bash.exe'; fi
    [ "$KIND" != mingw-gcc ] || [ "$SH" = 'C:\msys64\usr\bin\bash.exe' ] || { echo "::error::no MSYS2 at C:\\msys64, which Bazel's MinGW toolchain needs"; exit 1; }
    echo "BAZEL_SH=$SH" >> "$ENV_OUT"
    echo "BAZEL_SH: $SH"
    if [ "$KIND" = msvc ]; then
      VSWHERE="/c/Program Files (x86)/Microsoft Visual Studio/Installer/vswhere.exe"
      VS="$("$VSWHERE" -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath | tr -d '\r')"
      [ -n "$VS" ] || { echo "::error::no Visual Studio with the C++ x64 tools"; exit 1; }
      echo "BAZEL_VC=$VS\\VC" >> "$ENV_OUT"
      echo "Visual Studio: $VS ($("$VSWHERE" -latest -products '*' -property catalog_productDisplayVersion | tr -d '\r'))"
      ls "$VS/VC/Tools/MSVC" || true
    fi
    # A short output root, for Windows' path limits.
    BZL="$BZL --output_user_root=$(cygpath -m "$RUNNER_TEMP")/b"
    ;;
  macOS|Darwin)
    sw_vers; xcode-select -p; cc --version | sed -n 1p
    echo "Shell for steps: $BASH_VERSION"
    ;;
  *)
    sed -n 's/^PRETTY_NAME=//p' /etc/os-release; cc --version | sed -n 1p; ld.bfd --version 2>&1 | sed -n 1p || true
    command -v clang > /dev/null && clang --version | sed -n 1p
    # A pinned Bazelisk release, checked, ahead of any on PATH (older Arm images had none).
    case "$(uname -m)" in
      aarch64) A=linux-arm64; SUM="$BAZELISK_SHA256_LINUX_ARM64" ;;
      x86_64) A=linux-amd64; SUM="$BAZELISK_SHA256_LINUX_AMD64" ;;
      *) echo "::error::unknown machine $(uname -m)"; exit 1 ;;
    esac
    mkdir -p "$W/bin"
    curl -fsSL --retry 3 -o "$W/bin/bazelisk" "https://github.com/bazelbuild/bazelisk/releases/download/$BAZELISK_VERSION/bazelisk-$A"
    GOT="$(sha256sum "$W/bin/bazelisk" | cut -d' ' -f1)"
    [ "$GOT" = "$SUM" ] || { echo "::error::bazelisk-$A has SHA-256 $GOT, not $SUM"; exit 1; }
    chmod +x "$W/bin/bazelisk"
    export PATH="$W/bin:$PATH"
    echo "$W/bin" >> "${GITHUB_PATH:-/dev/null}"
    ;;
esac
# A runner label that ever gave another kind of machine would pass every other step.
[ "$(uname -m)" = "$ARCH" ] || { echo "::error::expected a $ARCH machine, got $(uname -m)"; exit 1; }
command -v bazelisk > /dev/null || { echo "::error::no bazelisk on this image"; exit 1; }
BL="$(bazelisk version 2>/dev/null | sed -n 's/^Build label: //p' | tr -d '\r')"
[ "$BL" = "$USE_BAZEL_VERSION" ] || { echo "::error::Bazel '$BL', expected $USE_BAZEL_VERSION"; exit 1; }
echo "Bazel $BL"
# What a fresh consumer that names only abscab-cpp must resolve, measured on Linux at the pin (the
# draft's floors file): googletest stays at the module's floor; Bazel's own modules lift rules_cc.
case "$BL" in
  7.2.1) RCC=0.2.8 ;;
  9.3.3) RCC=0.2.17 ;;
  10.0.0rc4) RCC=0.2.25 ;;
  *) echo "::error::no expected graph for Bazel $BL"; exit 1 ;;
esac
WANT="abscab-cpp@$ABSCAB_VERSION googletest@1.17.0.bcr.2 rules_cc@$RCC platforms@1.0.0 package_metadata@0.0.5"
# The llvm module lifts rules_cc and platforms, so they are only shown there.
[ "$KIND" != mingw ] || WANT="abscab-cpp@$ABSCAB_VERSION googletest@1.17.0.bcr.2 ${LLVM_MODULE:-llvm@} rules_cc@ platforms@ package_metadata@"
{
  echo "KIND=$KIND"
  echo "BZL=$BZL"
  echo "GRAPH_WANT=$WANT"
} >> "$ENV_OUT"
{
  echo "### abscab-cpp $ABSCAB_VERSION: ${ROW:-?}, $KIND, Bazel $BL, ${MODE:-fastbuild}"
  echo "- Registry commit: \`$ABSCAB_REGISTRY_COMMIT\`; runner image ${ImageOS:-?} ${ImageVersion:-?}"
} >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
