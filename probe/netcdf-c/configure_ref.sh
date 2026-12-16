#!/bin/bash
# configure_ref.sh KIND TARBALL DEPS OUT: upstream netcdf-c 4.10.1's own configure, in a fresh copy of
# the release tarball, on this runner, with the module's switches and the row's compiler. Writes
# OUT/config.h, OUT/netcdf_meta.h and OUT/netcdf_dispatch.h (carriage returns dropped), and keeps
# configure's console output and config.log beside them.
#
# The module's switches as configure flags (the decided defaults, and what the module's graph has):
#   --enable-mmap                      mmap for in-memory files where the probes find mmap and
#                                      MAP_ANONYMOUS (CMake's default; configure's is off). Windows
#                                      has neither, so both sides leave it off there.
#   --with-default-chunk-size=16777216 CMake's 16 MiB (configure's default is 4 MiB).
#   --disable-shared                   the module builds a static library; configure then turns its
#                                      plugins off, as the module has them.
#   --disable-filter-zstd, --disable-filter-blosc, --disable-filter-bz2
#                                      no zstd, blosc or bzip2 in the module's graph. MSYS2's libzip
#                                      and curl bring libzstd and libbz2 onto the runner, which a
#                                      stock configure would find. (configure's bzip2 fallback still
#                                      looks for -lbzip2, which MSYS2 does not ship.)
# Everything else is configure's default: HDF5, DAP2 and DAP4, byte-range, NCZarr with zip, libxml2,
# quantize on; logging, ERANGE fill, S3, parallel I/O off; szip from HDF5's szip (none here).
# Libraries: HDF5 2.3.0 from hdf5_dep.sh and curl, libxml2, libzip and zlib from deps.sh, all under
# DEPS (CPPFLAGS -I DEPS/include, LDFLAGS -L DEPS/lib); xml2-config from the system.
#
# KIND picks the compiler and the shell:
# - gnu (Linux): CC, or gcc, in this shell, with DEPS/lib on LD_LIBRARY_PATH for configure's programs.
# - mingw-gcc (Windows): MSYS2's own GCC (gcc in C:\msys64\mingw64\bin), run as a MinGW user runs it:
#   in MSYS2's bash with MSYSTEM=MINGW64, a login shell, so its profile lays the mingw64 folders
#   first on PATH. configure then reads MSYSTEM and sets ISMSYS, and so REGEDIT (configure.ac,
#   "if test "x$MSYSTEM" != x"): a fact of the build shell, which the module, CMake's MinGW build and
#   a cross configure from Linux leave unset (allowed_differences.json).
# - mingw (Windows): the llvm module's hermetic clang for x86_64-w64-windows-gnu, with the compile and
#   link flags the Bazel row's own actions use (cc_env.py wrote CC_ENV, which this sources: CC,
#   CFLAGS, LDFLAGS), in the same MSYS2 shell. MSYS2's mingw64 folder goes last on PATH, for
#   xml2-config and the DLLs configure's programs load; the compiler sees only the hermetic sysroot
#   and DEPS, not MSYS2's own C library headers.
# configure runs natively on every kind ("checking whether we are cross compiling... no"), so its
# size checks run their programs, as they do for a MinGW user.
#
# Reads W, CC (gnu), CC_ENV (mingw).
set -euo pipefail
[ $# = 4 ] || { echo "usage: configure_ref.sh KIND TARBALL DEPS OUT"; exit 2; }
KIND=$1; TARBALL=$2; DEPS=$3; OUT=$4
[ ! -e "$OUT" ] || { echo "::error::configure_ref.sh: $OUT exists already"; exit 2; }
[ -f "$DEPS/include/H5pubconf.h" ] || { echo "::error::no HDF5 under $DEPS (hdf5_dep.sh)"; exit 1; }
mkdir -p "$OUT/extract"
tar -xzf - -C "$OUT/extract" < "$TARBALL"
[ -x "$OUT/extract/netcdf-c-4.10.1/configure" ] || { echo "::error::no netcdf-c-4.10.1/configure in $TARBALL"; exit 1; }
mv "$OUT/extract/netcdf-c-4.10.1" "$OUT/src"
FLAGS="--enable-mmap --with-default-chunk-size=16777216 --disable-shared --disable-filter-zstd --disable-filter-blosc --disable-filter-bz2"
echo "configure flags: $FLAGS"
rc=0
case "$KIND" in
  gnu)
    (
      cd "$OUT/src"
      export CC="${CC:-gcc}" CPPFLAGS="-I$DEPS/include" LDFLAGS="-L$DEPS/lib" LD_LIBRARY_PATH="$DEPS/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
      # shellcheck disable=SC2086
      ./configure $FLAGS
    ) > "$OUT/configure.txt" 2>&1 || rc=$?
    ;;
  mingw-gcc|mingw)
    MSYS=/c/msys64/usr/bin/bash.exe
    [ -x "$MSYS" ] || { echo "::error::no MSYS2 bash at $MSYS"; exit 1; }
    # PATH takes MSYS2's own form (/d/a/...); the compilers, native Windows programs, take
    # D:/a/... in their flags.
    SRC_U="$(cygpath -u "$OUT/src")"; DEPS_U="$(cygpath -u "$DEPS")"; DEPS_M="$(cygpath -m "$DEPS")"
    # configure's Windows plugin search path ends in %ALLUSERSPROFILE%\hdf5\lib\plugin, as a MinGW
    # user's shell has it. The MSYS2 shell started below saw it empty on the runner, so it is passed
    # in: this shell's value, else Windows' own folder for it (CommonApplicationData).
    AUP="${ALLUSERSPROFILE:-}"; AUP_FROM="this shell"
    if [ -z "$AUP" ]; then
      AUP="$(powershell.exe -NoProfile -Command "[Environment]::GetFolderPath('CommonApplicationData')" | tr -d '\r')"
      AUP_FROM="CommonApplicationData"
    fi
    [ -n "$AUP" ] || { echo "::error::no ALLUSERSPROFILE and no CommonApplicationData folder"; exit 1; }
    echo "ALLUSERSPROFILE for configure: $AUP (from $AUP_FROM)"
    {
      echo "set -e"
      echo "cd '$SRC_U'"
      if [ "$KIND" = mingw-gcc ]; then
        echo "export CC=gcc"
        echo "export PATH='$DEPS_U/bin':\"\$PATH\""
      else
        [ -f "${CC_ENV:-}" ] || { echo "::error::no CC_ENV file '${CC_ENV:-}' (cc_env.py)"; exit 1; }
        cat "$CC_ENV"
        # The hermetic clang first; MSYS2's mingw64 folder last, for xml2-config and DLLs only.
        # The backslash-n is for tr in the written script.
        # shellcheck disable=SC2028
        echo "export PATH='$DEPS_U/bin':\"\$(echo \"\$PATH\" | tr ':' '\\n' | grep -v '^/mingw64/bin\$' | paste -sd:)\":/mingw64/bin"
      fi
      echo "export CPPFLAGS='-I$DEPS_M/include' LDFLAGS=\"\${LDFLAGS:+\$LDFLAGS }-L$DEPS_M/lib\""
      echo "export ALLUSERSPROFILE='$AUP'"
      echo "echo \"MSYSTEM=\$MSYSTEM; CC=\$CC; \$(command -v xml2-config); ALLUSERSPROFILE=\$ALLUSERSPROFILE\""
      echo "./configure $FLAGS"
    } > "$OUT/run-configure.sh"
    cat "$OUT/run-configure.sh"
    # The workflow turns Git Bash's path conversion off (MSYS_NO_PATHCONV, MSYS2_ARG_CONV_EXCL) for
    # Bazel's labels; MSYS2's shell, which configure expects as a MinGW user has it, gets it back.
    env -u MSYS_NO_PATHCONV -u MSYS2_ARG_CONV_EXCL CHERE_INVOKING=1 MSYSTEM=MINGW64 MSYS2_PATH_TYPE=minimal "$MSYS" -lc "bash '$(cygpath -u "$OUT/run-configure.sh")'" \
      > "$OUT/configure.txt" 2>&1 || rc=$?
    ;;
  *) echo "::error::configure_ref.sh: unknown kind $KIND"; exit 2 ;;
esac
cp "$OUT/src/config.log" "$OUT/config.log" 2>/dev/null || true
grep -E '^checking (for gcc|whether the C compiler works|for C compiler version|whether we are cross compiling|build system type|host system type)|^configure: WARNING' "$OUT/configure.txt" | tr -d '\r' | tee "$OUT/compilers.txt" || true
if [ "$rc" != 0 ]; then
  tail -60 "$OUT/configure.txt"
  echo "::error::upstream's configure failed (exit $rc)"
  exit 1
fi
sed -n '/Configuration Summary/,$p' "$OUT/configure.txt" | tr -d '\r' | head -80 > "$OUT/summary.txt" || true
for f in config.h include/netcdf_meta.h include/netcdf_dispatch.h; do
  [ -f "$OUT/src/$f" ] || { echo "::error::configure wrote no $f"; exit 1; }
  tr -d '\r' < "$OUT/src/$f" > "$OUT/$(basename "$f")"
done
grep -q '^checking whether we are cross compiling... no' "$OUT/configure.txt" \
  || { echo "::error::configure did not run natively (cross compiling): its size checks would not run"; exit 1; }
echo "configure_ref.sh: $KIND: $OUT/config.h, $(grep -cE '^#define' "$OUT/config.h") defines"
