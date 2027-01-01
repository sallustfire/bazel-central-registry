#!/bin/bash
# library.sh: what the module gives as liblzma, its thread library and its threading and
# unaligned-access settings, read from the consumer that presubmit.sh built.
#
# - @xz//:lzma must be the library itself, as up to 5.4.5.bcr.9, not an alias or a wrapper of one in
#   another package: building it gives a static archive, and on Linux a shared library too, in the
#   module's root folder. @xz//:xz, :xzdec and :lzmadec must be the programs themselves for the same
#   reason: their files keep the paths that users' runfiles have.
# - //:linkopts holds the libraries that the searches for pthread_create and clock_gettime found:
#   exactly WANT_LIBS (empty where the C library has both, -lpthread with glibc before 2.34). Under
#   cl.exe and clang-cl the draft passes none of it to liblzma's users, which rests on the file being
#   empty, so there it must hold not one byte.
# - config.h must define the one threading API that WANT_THREADS names (POSIX or VISTA), or none
#   (none), and TUKLIB_FAST_UNALIGNED_ACCESS as WANT_UNALIGNED says (yes, no, or any: only shown,
#   where the header step compares it with upstream's own answer).
# Reads W, BZL, KIND, RUNNER_OS, WANT_LIBS, WANT_THREADS and WANT_UNALIGNED.
set -euo pipefail
cd "$W/consumer"
bad=0
fail() { echo "::error::$1"; bad=1; }
F="$($BZL cquery --output=files @xz//:lzma 2>/dev/null | tr -d '\r')"
echo "@xz//:lzma gives:"; echo "$F"
A="$(echo "$F" | grep -E '/xz[~+]/(lib)?lzma\.(a|lib)$' || true)"
S="$(echo "$F" | grep -E '/xz[~+]/(lib)?lzma\.(so|dylib)$' || true)"
if [ -z "$A" ] || [ ! -s "$A" ]; then fail "@xz//:lzma gives no static library"; fi
if [ "$RUNNER_OS" = Windows ]; then
  [ -z "$S" ] || fail "@xz//:lzma gives a shared library on Windows: $S"
elif [ "$RUNNER_OS" != macOS ] && { [ -z "$S" ] || [ ! -s "$S" ]; }; then
  fail "@xz//:lzma gives no shared library"
fi
for want in "cc_library lzma" "cc_binary xz" "cc_binary xzdec" "cc_binary lzmadec"; do
  k="$($BZL query --output=label_kind "@xz//:${want#* }" 2>/dev/null | tr -d '\r')"
  echo "${k:-no @xz//:${want#* }}"
  case "$k" in "${want% *} rule "*) ;; *) fail "@xz//:${want#* } is '$k', expected a ${want% *}" ;; esac
done
# :linkopts is private, but a build from the command line may name it; its one file is the flags.
$BZL build @xz//:linkopts || fail "@xz//:linkopts does not build"
L="$($BZL cquery --output=files @xz//:linkopts 2>/dev/null | tr -d '\r')"
if [ -f "$L" ]; then
  echo "$L, $(wc -c < "$L" | tr -d ' ') bytes:"; cat "$L"; echo "(end)"
  LIBS="$(tr -d '\r' < "$L" | tr -s '\n ' ' ' | sed 's/^ //; s/ $//')"
else
  LIBS="(no file)"
fi
case "$KIND" in
  msvc|clang-cl) if [ -s "$L" ]; then fail "$KIND: linkopts.flags is not empty, and the draft drops it under this compiler: '$LIBS'"; fi ;;
esac
[ "$LIBS" = "$WANT_LIBS" ] || fail "//:linkopts holds '$LIBS', expected '$WANT_LIBS'"
T="$(sed -nE 's/^#define MYTHREAD_([A-Z0-9]+) .*/\1/p' "$W/config.h.rendered" | tr '\n' ' ' | sed 's/ $//')"
[ "${T:-none}" = "$WANT_THREADS" ] || fail "config.h defines the threading API '${T:-none}', expected '$WANT_THREADS'"
if grep -qE '^#define TUKLIB_FAST_UNALIGNED_ACCESS 1$' "$W/config.h.rendered"; then U=yes; else U=no; fi
[ "$WANT_UNALIGNED" = any ] || [ "$U" = "$WANT_UNALIGNED" ] || fail "fast unaligned access: $U, expected $WANT_UNALIGNED"
LINE="library: ${A:-no archive}${S:+, $S}; thread and clock libraries '${LIBS}'; threads ${T:-none}; fast unaligned access $U"
echo "$LINE"
echo "- $LINE$([ $bad = 0 ] || echo '; NOT as expected')" >> "$GITHUB_STEP_SUMMARY"
exit $bad
