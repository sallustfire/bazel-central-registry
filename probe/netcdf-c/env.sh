# shellcheck shell=bash
# env.sh: sourced by the probe's build scripts (bash). Defines:
#   cmake_tools: CMAKE_BIN and NINJA_BIN from PATH (the tools step's pinned CMake and Ninja), with
#     the CMake version checked against CMAKE_VERSION; on Windows NINJA_BIN is a C:/... path with
#     .exe, which cmake.exe reads as a Windows path (path conversion is off in the workflow).
#   msvc_env OUT: Visual Studio's x64 environment, read from vcvars64.bat under BAZEL_VC through
#     cmd.exe, laid into this shell: PATH (cl.exe and link.exe first), INCLUDE, LIB, LIBPATH. Taken
#     from the HDF5 probe's cmake_ref.sh (ci-probe/hdf5-2.3.0-r9), unchanged but for the name.
#   msys2_path: MSYS2's mingw64 folder first on PATH (MSYS2's GCC starts helpers and loads DLLs that
#     only C:\msys64\mingw64\bin holds; mingw_gcc.sh says why).
cmake_tools() {
  CMAKE_BIN="$(command -v cmake)"; NINJA_BIN="$(command -v ninja)"
  if [ "${RUNNER_OS:-}" = Windows ]; then
    NINJA_BIN="$(cygpath -m "$NINJA_BIN")"
    case "$NINJA_BIN" in *.exe) ;; *) NINJA_BIN="$NINJA_BIN.exe" ;; esac
    [ -f "$NINJA_BIN" ] || { echo "::error::no $NINJA_BIN"; return 1; }
  fi
  local got
  got="$("$CMAKE_BIN" --version | sed -n 1p | tr -d '\r')"
  [ "$got" = "cmake version ${CMAKE_VERSION:?}" ] || { echo "::error::cmake on PATH is '$got', not $CMAKE_VERSION"; return 1; }
  echo "cmake: $CMAKE_BIN: $got; ninja: $NINJA_BIN: $("$NINJA_BIN" --version | tr -d '\r')"
}

msvc_env() {
  local out="$1" vc k v
  vc="$(cygpath -u "${BAZEL_VC:?}")"
  [ -f "$vc/Auxiliary/Build/vcvars64.bat" ] || { echo "::error::no vcvars64.bat under $BAZEL_VC"; return 1; }
  printf '@call "%s" >nul\r\n@set\r\n' "$(cygpath -w "$vc/Auxiliary/Build/vcvars64.bat")" > "$out/vcvars.bat"
  cmd.exe /c "$(cygpath -w "$out/vcvars.bat")" > "$out/vcvars.env" || { echo "::error::vcvars64.bat failed"; return 1; }
  while IFS='=' read -r k v; do
    v="${v%$'\r'}"
    case "$k" in
      Path|PATH) PATH="$(cygpath -u -p "$v"):$PATH" ;;
      INCLUDE|LIB|LIBPATH|VCToolsInstallDir|VCToolsVersion|WindowsSdkDir|WindowsSDKVersion|VCINSTALLDIR|VSINSTALLDIR|UCRTVersion|UniversalCRTSdkDir)
        export "$k=$v" ;;
    esac
  done < "$out/vcvars.env"
  export PATH
  command -v cl.exe > /dev/null || { echo "::error::no cl.exe on PATH after vcvars64.bat"; return 1; }
  echo "cl.exe: $(command -v cl.exe); VCToolsVersion ${VCToolsVersion:-?}"
}

msys2_path() {
  PATH="/c/msys64/mingw64/bin:$PATH"
  export PATH
}
