#!/bin/bash
# linked.sh BIN OUTBASE OUTDIR: fail if a program or shared library Bazel built under BIN (bazel-bin of
# the tree just tested) loads at run time any library that the build didn't make, beyond the
# machine's own C and C++ runtime. That is how a system or Homebrew copy of a dependency (curl,
# libxml2, zlib, HDF5, OpenSSL) would show, taken in place of the module's own: Apple's linker
# searches /usr/local/lib, where Intel Macs keep Homebrew, and the Linux images carry runtime copies
# of curl, libxml2 and zlib.
# - Linux: ldd on each ELF file. A library inside OUTBASE (Bazel's own _solib folders) passes; so does
#   one of glibc's, the dynamic loader, libstdc++ and libgcc_s. Anything else fails, and so does a
#   library ldd can't find.
# - macOS: otool -L on each Mach-O file, past the file's own install name. @rpath/, @loader_path/ and
#   @executable_path/ entries (Bazel's own libraries) pass, as do /usr/lib/ and /System/ (macOS's
#   own, which Homebrew can't write to), bar macOS's own copies of what the module's graph builds
#   (zlib, curl, libxml2, OpenSSL's libraries, bzip2, xz, zstd), which fail. Anything else fails:
#   /usr/local and /opt/homebrew above all.
# Bazel marks every output executable, so object files and archives are left out by name.
# Writes OUTDIR/files.txt (each file read) and OUTDIR/linked.txt (each file and what it loads).
# Keeps to Bash 3.2 and the BSD tools (macOS).
set -u
[ $# = 3 ] || { echo "usage: linked.sh BIN OUTBASE OUTDIR"; exit 2; }
BIN=$1; OB=$2; OUT=$3
mkdir -p "$OUT"
[ -d "$BIN" ] || { echo "::error::linked.sh: no $BIN"; exit 2; }
: > "$OUT/files.txt"
find "$BIN/" -type f \( -perm -u+x -o -name '*.so' -o -name '*.so.*' -o -name '*.dylib' \) \
  ! -name '*.sh' ! -name '*.py' ! -name '*.params' ! -name '*.o' ! -name '*.a' ! -name '*.lo' 2>/dev/null \
  | sort | while IFS= read -r f; do
    case "$(file -b "$f")" in ELF*|Mach-O*) echo "$f" >> "$OUT/files.txt" ;; esac
  done
N="$(wc -l < "$OUT/files.txt" | tr -d ' ')"
[ "$N" -gt 0 ] || { echo "::error::linked.sh: no program or library under $BIN"; exit 1; }
: > "$OUT/linked.txt"; : > "$OUT/bad.txt"
OS="$(uname -s)"
while IFS= read -r f; do
  if [ "$OS" = Darwin ]; then
    id="$(otool -D "$f" | sed -n '2p')"
    otool -L "$f" | sed -n '2,$p' | sed -E 's/^[[:space:]]+//; s/ \(compatibility.*$//' \
      | { if [ -n "$id" ]; then grep -vxF -- "$id" || true; else cat; fi; } | while IFS= read -r d; do
        echo "$f: $d" >> "$OUT/linked.txt"
        case "$d" in
          /usr/lib/libz.*|/usr/lib/libcurl.*|/usr/lib/libxml2.*|/usr/lib/libssl.*|/usr/lib/libcrypto.*|/usr/lib/libbz2.*|/usr/lib/liblzma.*|/usr/lib/libzstd.*)
            echo "$f: $d" >> "$OUT/bad.txt" ;;
          @rpath/*|@loader_path/*|@executable_path/*|/usr/lib/*|/System/*) ;;
          *) echo "$f: $d" >> "$OUT/bad.txt" ;;
        esac
      done
  else
    ldd "$f" 2>&1 | sed -E 's/^[[:space:]]+//; s/ \(0x[0-9a-f]+\)$//' | while IFS= read -r d; do
        echo "$f: $d" >> "$OUT/linked.txt"
        case "$d" in
          *"=> not found"*) echo "$f: $d" >> "$OUT/bad.txt"; continue ;;
          "statically linked"|"not a dynamic executable") continue ;;
        esac
        p="${d##*=> }"; n="${d%% =>*}"; n="${n##*/}"
        case "$p" in "$OB"/*) continue ;; esac
        case "$n" in
          linux-vdso.so.*|linux-gate.so.*|ld-linux*.so.*|libc.so.6|libm.so.6|libpthread.so.0|libdl.so.2|librt.so.1|libstdc++.so.6|libgcc_s.so.1) ;;
          *) echo "$f: $d" >> "$OUT/bad.txt" ;;
        esac
      done
  fi
done < "$OUT/files.txt"
B="$(wc -l < "$OUT/bad.txt" | tr -d ' ')"
echo "linked.sh: $N files read under $BIN; $B loads from outside the build and the system's C and C++ runtime"
if [ "$B" != 0 ]; then
  sed 's/^/  /' "$OUT/bad.txt" | head -40
  echo "::error::linked.sh: $B run-time loads from outside the build (first: $(head -1 "$OUT/bad.txt"))"
  exit 1
fi
