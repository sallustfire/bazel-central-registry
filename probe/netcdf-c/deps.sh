#!/bin/bash
# deps.sh KIND DEPS: the libraries netcdf-c's own configure or CMake looks for, besides HDF5
# (hdf5_dep.sh): curl, libxml2, libzip and zlib, the four the module's graph brings (curl 8.23.0,
# libxml2 2.15.4, libzip 1.12.1, zlib from HDF5's graph). Their versions don't need to match the
# graph's: netcdf-c's checks ask only whether each library is there (and, for curl, which options it
# has, which the module states from curl's floor, 7.66, as every curl since has them). What counts is
# that each is found, as the module's graph has each, so configure and CMake turn on the same
# features the module builds (DAP2 and DAP4 with curl, libxml2, NCZarr's zip store).
#
# KIND:
# - gnu (Linux, a rehearsal off Windows): the system's packages, which must be installed already
#   (libcurl4-openssl-dev, libxml2-dev, libzip-dev, zlib1g-dev); checked through pkg-config.
# - mingw-gcc, mingw (Windows): MSYS2's mingw64 packages, installed with pacman, which checks each
#   package's signature, and its make, diffutils and m4 for configure's own steps (netcdf-c's
#   configure stops with "Cannot find m4 utility" without m4, which the runner's MSYS2 lacks). On
#   mingw-gcc, MSYS2's GCC sees them where they are (/mingw64/include, /mingw64/lib), as for any
#   MSYS2 user. On mingw,
#   the hermetic clang must not see /mingw64/include, which holds MSYS2's own C library headers, not
#   the hermetic sysroot's: so the four libraries' own headers and import libraries are copied into
#   DEPS/include and DEPS/lib (beside HDF5's), and the compiler is given only those.
# - msvc (Windows): vcpkg's x64-windows ports, built from source by the runner's vcpkg
#   (VCPKG_INSTALLATION_ROOT) into W/vcpkg; libzip with its core feature only, so that no bzip2 or
#   zstd comes with it (the module's graph has neither). Writes VCPKG_TREE to GITHUB_ENV.
# Prints each library's version and writes them to DEPS/versions.txt.
# Reads W, GITHUB_ENV (msvc), VCPKG_INSTALLATION_ROOT (msvc).
set -euo pipefail
[ $# = 2 ] || { echo "usage: deps.sh KIND DEPS"; exit 2; }
KIND=$1; DEPS=$2
mkdir -p "$DEPS/include" "$DEPS/lib" "$DEPS/bin"
case "$KIND" in
  gnu)
    for p in libcurl libxml-2.0 libzip zlib; do
      v="$(pkg-config --modversion "$p")" || { echo "::error::no $p (pkg-config)"; exit 1; }
      echo "$p $v"
    done | tee "$DEPS/versions.txt"
    ;;
  mingw-gcc|mingw)
    MSYS=/c/msys64/usr/bin/bash.exe
    [ -x "$MSYS" ] || { echo "::error::no MSYS2 bash at $MSYS"; exit 1; }
    PKGS="mingw-w64-x86_64-curl mingw-w64-x86_64-libxml2 mingw-w64-x86_64-libzip mingw-w64-x86_64-zlib make diffutils m4"
    # As mingw_gcc.sh installs MSYS2's GCC: pacman in MSYS2's own login shell, three tries.
    ok=0
    for i in 1 2 3; do
      if env CHERE_INVOKING=1 MSYSTEM=MSYS "$MSYS" -lc "pacman -S --noconfirm --needed --noprogressbar $PKGS" >> "$DEPS/pacman.txt" 2>&1; then ok=1; break; fi
      echo "pacman failed (try $i of 3)"; sleep 20
    done
    [ "$ok" = 1 ] || { tail -30 "$DEPS/pacman.txt"; echo "::error::pacman could not install $PKGS"; exit 1; }
    env CHERE_INVOKING=1 MSYSTEM=MSYS "$MSYS" -lc "pacman -Q $PKGS" | tr -d '\r' | tee "$DEPS/versions.txt"
    M=/c/msys64/mingw64
    [ -x "$M/bin/xml2-config" ] || [ -f "$M/bin/xml2-config" ] || { echo "::error::no xml2-config in $M/bin"; exit 1; }
    if [ "$KIND" = mingw ]; then
      # The libraries' own headers only: curl/, libxml2/, zip.h and zipconf.h, zlib.h and zconf.h.
      cp -r "$M/include/curl" "$M/include/libxml2" "$DEPS/include/"
      cp "$M/include/zip.h" "$M/include/zipconf.h" "$M/include/zlib.h" "$M/include/zconf.h" "$DEPS/include/"
      # Import libraries (the DLLs stay in $M/bin, which configure_ref.sh puts last on PATH).
      for l in libcurl libxml2 libzip libz; do
        [ -f "$M/lib/$l.dll.a" ] || { echo "::error::no $M/lib/$l.dll.a"; exit 1; }
        cp "$M/lib/$l.dll.a" "$DEPS/lib/"
      done
      echo "copied into $DEPS: $(cd "$DEPS" && find include lib -maxdepth 1 \( -name 'curl' -o -name 'libxml2' -o -name 'z*.h' -o -name '*.dll.a' \) | sort | tr '\n' ' ')"
    fi
    ;;
  msvc)
    VR="${VCPKG_INSTALLATION_ROOT:?no vcpkg on this runner}"
    VCPKG="$(cygpath -u "$VR")/vcpkg.exe"
    [ -x "$VCPKG" ] || { echo "::error::no $VCPKG"; exit 1; }
    echo "vcpkg: $("$VCPKG" version | sed -n 1p | tr -d '\r'); ports at $(git -C "$(cygpath -u "$VR")" rev-parse HEAD 2>/dev/null || echo '?')"
    T="$(cygpath -m "$W")/vcpkg"
    rc=0
    "$VCPKG" install zlib curl libxml2 "libzip[core]" --triplet x64-windows --x-install-root="$T" \
      > "$DEPS/vcpkg.txt" 2>&1 || rc=$?
    [ "$rc" = 0 ] || { tail -60 "$DEPS/vcpkg.txt"; echo "::error::vcpkg install failed (exit $rc)"; exit 1; }
    "$VCPKG" list --x-install-root="$T" | tr -d '\r' | tee "$DEPS/versions.txt"
    for h in zip.h curl/curl.h libxml2/libxml/parser.h zlib.h; do
      [ -f "$T/x64-windows/include/$h" ] || { echo "::error::vcpkg's tree has no include/$h"; exit 1; }
    done
    if grep -qiE '^(bzip2|zstd)[: ]' "$DEPS/versions.txt"; then
      echo "::error::vcpkg brought bzip2 or zstd, which the module's graph has not"; exit 1
    fi
    echo "VCPKG_TREE=$T/x64-windows" >> "${GITHUB_ENV:-/dev/null}"
    # The DLLs, for any program CMake's checks run.
    cygpath -w "$T/x64-windows/bin" >> "${GITHUB_PATH:-/dev/null}"
    ;;
  *) echo "::error::deps.sh: unknown kind $KIND"; exit 2 ;;
esac
echo "deps.sh: $KIND: ok"
