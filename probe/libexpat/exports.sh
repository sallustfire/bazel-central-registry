#!/bin/bash
# exports.sh DIR KIND: what shared libraries with libexpat in them export (exports.py), from DIR, a
# consumer with probe/libexpat/consumer's exports package. Two libraries: the consumer's own
# cc_shared_library with libexpat linked in whole, and, where Bazel makes one, the module's own
# shared library of @libexpat//:libexpat. Each must export upstream's 86 names (exports.txt) and
# none of the module's internal ones, which -fvisibility=hidden keeps out where the compiler takes
# it. KIND is gnu (Linux, macOS), mingw (the llvm module's clang) or mingw-gcc, where whatever
# comes out is only shown: what GNU ld exports from a DLL needn't follow visibility.
# Not run for cl.exe: a DLL there exports only what __declspec(dllexport) or a .def file names.
# The last line is the verdict. Exit 0 if every library is right, 1 if one is wrong, 2 if one can't be
# read, or the build or the listing fails; always 0 for mingw-gcc.
set -uo pipefail
[ $# = 2 ] || { echo "usage: exports.sh DIR KIND"; exit 2; }
D=$1; KIND=$2
PROBE="$(cd "$(dirname "$0")" && pwd)"
if command -v cygpath > /dev/null 2>&1; then PROBE="$(cygpath -m "$PROBE")"; fi
verdict() { # EXIT TEXT
  if [ "$KIND" = mingw-gcc ]; then echo "exports.sh: report only: $2"; exit 0; fi
  echo "exports.sh: $2"
  exit "$1"
}
cd "$D" || exit 2
$BZL build //exports:expat_shared @libexpat//:libexpat || verdict 2 "CAN'T READ: the build failed"
# The target configuration, asked for by name: a plain cquery may list an exec copy too.
FILES="$($BZL cquery --output=files \
  'config(//exports:expat_shared, target) + config(@libexpat//:libexpat, target)' 2> /dev/null | tr -d '\r' | sort -u)"
worst=0; own=0; n=0
while IFS= read -r f; do
  case "$f" in *.so | *.dylib | *.dll) ;; *) continue ;; esac
  [[ "$f" == *exports/* ]] && own=1
  n=$((n + 1)); rc=0
  echo "== $f"
  python3 -I "$PROBE/exports.py" "$f" "$PROBE/exports.txt" 2>&1 | tr -d '\r' || rc=$?
  [ "$rc" -gt "$worst" ] && worst=$rc
done <<< "$FILES"
if [ "$own" != 1 ]; then
  echo "$FILES"
  verdict 2 "CAN'T READ: no shared library of //exports:expat_shared in the listing"
fi
case "$worst" in
  0) V="OK, $n shared librar$([ "$n" = 1 ] && echo y || echo ies) export upstream's 86 names and no more" ;;
  1) V="FAIL, of $n, at least one doesn't export upstream's 86 names alone" ;;
  *) V="CAN'T READ a shared library" ;;
esac
verdict "$worst" "$V"
