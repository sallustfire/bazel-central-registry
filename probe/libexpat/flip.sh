#!/bin/bash
# flip.sh MODULE_ROOT DIR KIND: does a change of the module's flags compile every file that takes them
# again? MODULE_ROOT is a copy of the module's source, and DIR a consumer of the module. One output
# base throughout, and four builds of @libexpat//...:
#
# - first: from nothing;
# - again: nothing changed, so nothing may compile;
# - flag: one flag swapped in BUILD.bazel under the same check (-fexceptions for a define that
#   changes nothing), so only the flags files and their headers change;
# - check (KIND gnu alone): the check of symbol hiding made to fail, as a toolchain update might, so
#   its flag and define go. The shared library must then export more than upstream's 86 names, which
#   shows too that exports.sh can tell.
#
# flip.py reads what ran from Bazel's execution logs. The expected count is every C file of the
# library, its test copy, upstream's tests, xmlwf, the examples and the benchmark: 46, and 48 on
# Windows, where the library and its test copy compile lib/random_rand_s.c too. KIND is gnu, mingw
# or mingw-gcc.
#
# FLIP_BY says how a change reaches DIR's build. path: DIR reads MODULE_ROOT by local_path_override.
# patch: DIR reads the module from the registry, and each change goes in as a patch of BUILD.bazel by
# single_version_override, so the module's files stay real ones in Bazel's own external folder. On
# Windows local_path_override makes a junction there. GCC for Windows takes a header's resolved path
# when it is shorter than the one written, as it is through a junction to a short folder, and Bazel
# refuses that as an absolute path inclusion.
#
# Not run for cl.exe, where no compile takes a flags file (flags.py checks that).
# The last line is the verdict. Exit 0 if all hold.
set -uo pipefail
[ $# = 3 ] || { echo "usage: flip.sh MODULE_ROOT DIR KIND"; exit 2; }
R=$1; D=$2; KIND=$3
case "$KIND" in gnu) N=46 ;; mingw | mingw-gcc) N=48 ;; *) echo "flip.sh: KIND $KIND"; exit 2 ;; esac
BY="${FLIP_BY:-path}"
case "$BY" in path | patch) ;; *) echo "flip.sh: FLIP_BY $BY"; exit 2 ;; esac
PROBE="$(cd "$(dirname "$0")" && pwd)"
if command -v cygpath > /dev/null 2>&1; then PROBE="$(cygpath -m "$PROBE")"; fi

swap() { # OLD NEW: OLD must be in BUILD.bazel exactly once
  python3 -I - "$R/BUILD.bazel" "$1" "$2" <<'PY'
import sys
path, old, new = sys.argv[1:]
s = open(path, encoding="utf-8").read()
if s.count(old) != 1:
    sys.exit("flip.sh: text found %d times, not once: %r" % (s.count(old), old))
open(path, "w", encoding="utf-8", newline="").write(s.replace(old, new))
PY
  [ "$BY" = patch ] || return 0
  python3 -I - "$W/BUILD.flip-orig" "$R/BUILD.bazel" "$D" <<'PY'
import difflib, os, sys
orig, now, consumer = sys.argv[1:]
a, b = (open(p, encoding="utf-8", newline="").read().splitlines(True) for p in (orig, now))
diff = "".join(difflib.unified_diff(a, b, "a/BUILD.bazel", "b/BUILD.bazel"))
with open(os.path.join(consumer, "flip.patch"), "w", encoding="utf-8", newline="") as f:
    f.write(diff)
module = os.path.join(consumer, "MODULE.bazel")
if "flip.patch" not in open(module, encoding="utf-8").read():
    with open(module, "a", encoding="utf-8", newline="") as f:
        f.write("""
single_version_override(
    module_name = "libexpat",
    patch_strip = 1,
    patches = ["//:flip.patch"],
)
""")
PY
}
build() { # NAME
  rm -f "$W/flip-$1.json"
  # compiler_param_file off, as for flags.py: the log then holds each compile's arguments themselves.
  (cd "$D" && $BZL build --features=-compiler_param_file --execution_log_json_file="$W/flip-$1.json" @libexpat//...) > "$W/flip-$1.txt" 2>&1 && return 0
  tail -40 "$W/flip-$1.txt"
  echo "flip.sh: FAIL, the build '$1' failed"
  exit 1
}
holds() { # the library's flags file
  local f=("$D"/bazel-out/*/bin/external/libexpat[+~]*/copts.copts)
  [ "${#f[@]}" = 1 ] && [ -f "${f[0]}" ] || { echo "flip.sh: CAN'T READ the flags file: ${f[*]}" >&2; return 1; }
  tr -d '\r' < "${f[0]}" | tr '\n' ' '
}

LOGS=("$W/flip-first.json" "$W/flip-again.json" "$W/flip-flag.json")
cp "$R/BUILD.bazel" "$W/BUILD.flip-orig"
build first; F1="$(holds)" || exit 2
build again
swap '    "-fexceptions": "HAVE_FLAG__FEXCEPTIONS",' '    "-DEXPAT_PROBE_FLIP=1": "HAVE_FLAG__FEXCEPTIONS",' || exit 2
build flag; F2="$(holds)" || exit 2
echo "flags file, first: $F1"
echo "flags file, one flag swapped: $F2"
[ "$F2" = "${F1/-fexceptions/-DEXPAT_PROBE_FLIP=1}" ] && [ "$F1" != "$F2" ] || { echo "flip.sh: FAIL, the swapped flag didn't reach the flags file"; exit 1; }
bad=0
if [ "$KIND" = gnu ]; then
  swap '                    "void __attribute__((visibility(\"default\"))) foo(void);",' \
    '                    "#error this check fails on purpose",' || exit 2
  build check; F3="$(holds)" || exit 2
  echo "flags file, symbol hiding's check failing: $F3"
  LOGS+=("$W/flip-check.json")
  case "$F3" in *VISIBILITY* | *visibility*) echo "flip.sh: FAIL, symbol hiding stayed on"; bad=1 ;; esac
  rc=0
  bash "$PROBE/exports.sh" "$D" "$KIND" > "$W/flip-exports.txt" 2>&1 || rc=$?
  grep -E '^(==|exports)' "$W/flip-exports.txt" | cut -c1-300
  [ "$rc" = 1 ] || { echo "flip.sh: FAIL, without symbol hiding exports.sh says $rc, not 1"; bad=1; }
fi
rc=0
python3 -I "$PROBE/flip.py" "$N" "${LOGS[@]}" 2>&1 | tr -d '\r' | tee "$W/flip-verdict.txt" || rc=$?
[ "$bad" = 0 ] || { echo "flip.sh: FAIL, see above"; exit 1; }
exit "$rc"
