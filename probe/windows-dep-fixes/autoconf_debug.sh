#!/bin/bash
# autoconf_debug.sh OUT: under MSYS2's GCC (Bazel's own MinGW-w64 GCC toolchain), libzip
# 1.12.1.bcr.1's configure checks with rules_cc_autoconf's own output turned on, and what each check
# action is given, into OUT:
#   setup.txt     the consumer's MODULE.bazel and .bazelrc, and the client's PATH
#   graph.txt     the resolved modules; libzip must be 1.12.1.bcr.1, and rules_cc_autoconf the
#                 release this row names (PROBE_AUTOCONF, else libzip's own floor, 0.26.0)
#   aquery.txt    the CcAutoconfCheck actions of @libzip//:config_checks, as Bazel gives them
#   build.txt     @libzip//:config built with --keep_going and RULES_CC_AUTOCONF_DEBUG=debug on every
#                 action (--action_env), so that the checker prints each check's compile and link
#                 command and the compiler's own output, which it otherwise sends to NUL
#   excerpt.txt   the checker's lines for the stdbool.h and strdup checks, with what follows each
#   config.h      the rendered header
#   direct.txt    one compile of a stdbool.h program, run as the checker runs it (cmd.exe /c, the
#                 compiler path as the toolchain names it), with no other variables than the first
#                 check action's (aquery; direct-env.txt), SYSTEMROOT, TMP and TEMP, and the two that
#                 keep Git's bash from rewriting /c: the same environment, without the checker. The
#                 row fails if gcc's -v lines aren't there, as the compile then never started
#   verdict.txt   one line: the rules_cc_autoconf release, the PATH wiring, the check PATH, how many
#                 HAVE_ names the header sets, and each witness name below set or unset
# The witnesses are names that MSYS2's GCC has: the headers stdbool.h and unistd.h, and five
# functions that upstream's CMake found with it on this runner in the probe's earlier run, fileno,
# strdup, _stricmp, fseeko and snprintf. A header that sets all seven is "right"; one that sets
# none is "all no".
# The step fails only if the consumer can't be set up or the header isn't rendered: the answers are
# what the row shows, judged in the summary.
# KIND in the environment is the toolchain, mingw-gcc unless it names gnu, for a rehearsal off
# Windows with the system GCC (where _stricmp is not a witness, as Linux's C library has none).
#
# Reads W, BZL, PIN_REGISTRY, USE_BAZEL_VERSION, PLATFORMS_VERSION, RULES_CC_VERSION, and
# PROBE_AUTOCONF and PROBE_ACTION_PATH (toolchain.sh) from the environment.
set -euo pipefail
[ $# = 1 ] || { echo "usage: autoconf_debug.sh OUT"; exit 2; }
OUT=$1
[ ! -e "$OUT" ] || { echo "::error::autoconf_debug.sh: $OUT exists already"; exit 2; }
mkdir -p "$OUT"
REL="${PROBE_AUTOCONF:-0.26.0}"
WIRING="${PROBE_ACTION_PATH:-bare}"
K="${KIND:-mingw-gcc}"
case "$K" in
  mingw-gcc) WITNESSES=(HAVE_STDBOOL_H HAVE_UNISTD_H HAVE_FILENO HAVE_STRDUP HAVE__STRICMP HAVE_FSEEKO HAVE_SNPRINTF) ;;
  gnu) WITNESSES=(HAVE_STDBOOL_H HAVE_UNISTD_H HAVE_FILENO HAVE_STRDUP HAVE_FSEEKO HAVE_SNPRINTF) ;;
  *) echo "::error::autoconf_debug.sh: KIND is '$K', not mingw-gcc or gnu"; exit 2 ;;
esac

T="$OUT/tree"
mkdir -p "$T"
{
  echo 'module(name = "libzip_autoconf_debug")'
  echo
  echo 'bazel_dep(name = "libzip", version = "1.12.1.bcr.1")'
  echo 'bazel_dep(name = "rules_cc", version = "0.2.9")'
} > "$T/MODULE.bazel"
: > "$T/BUILD.bazel"
bash "$W/probe/toolchain.sh" "$K" libzip "$T"
{
  echo "== $K, rules_cc_autoconf $REL, PATH wiring $WIRING, Bazel $USE_BAZEL_VERSION"
  echo "== MODULE.bazel"; cat "$T/MODULE.bazel"
  echo "== .bazelrc"; cat "$T/.bazelrc"
  echo "== client PATH"; echo "$PATH"
} > "$OUT/setup.txt"

cd "$T"
# shellcheck disable=SC2086
$BZL mod graph > "$OUT/graph.txt" 2>&1 || { tail -30 "$OUT/graph.txt"; echo "::error::bazel mod graph failed"; exit 1; }
G="$(tr -d '\r' < "$OUT/graph.txt" | grep -E '───' | grep -oE '[A-Za-z0-9_.-]+@[A-Za-z0-9_.+-]+' | sort -u)"
grep -qxF "libzip@1.12.1.bcr.1" <<< "$G" || { echo "::error::the graph does not resolve libzip to 1.12.1.bcr.1"; exit 1; }
grep -qxF "rules_cc_autoconf@$REL" <<< "$G" || { echo "::error::the graph does not resolve rules_cc_autoconf to $REL: $(echo "$G" | grep '^rules_cc_autoconf@' | tr '\n' ' ')"; exit 1; }

arc=0
# shellcheck disable=SC2086
$BZL aquery --output=text 'mnemonic("CcAutoconfCheck", @libzip//:config_checks)' > "$OUT/aquery.txt" 2>&1 || arc=$?
NACT="$(tr -d '\r' < "$OUT/aquery.txt" | grep -c '^action ' || true)"
EPATH="$(tr -d '\r' < "$OUT/aquery.txt" | sed -n 's/^  Environment: \[\(.*\)\]$/\1/p' | head -1 | tr ',' '\n' | sed -n 's/^ *PATH=//p')"

brc=0
# shellcheck disable=SC2086
$BZL build --keep_going --output_filter=. --action_env=RULES_CC_AUTOCONF_DEBUG=debug @libzip//:config > "$OUT/build.txt" 2>&1 || brc=$?
tr -d '\r' < "$OUT/build.txt" | grep -n -i -A14 -E 'stdbool|strdup' | head -120 > "$OUT/excerpt.txt" || true
# shellcheck disable=SC2086
F="$($BZL cquery --output=files @libzip//:config 2>/dev/null | tr -d '\r')"
[ -f "$F" ] || { tr -d '\r' < "$OUT/build.txt" | tail -40; echo "::error::@libzip//:config was not rendered (build exit $brc)"; exit 1; }
tr -d '\r' < "$F" > "$OUT/config.h"
# shellcheck disable=SC2086
$BZL shutdown > /dev/null 2>&1 || true
cd "$OUT"

# The checker's way, without the checker: cmd.exe /c, the toolchain's compiler path, the action's
# PATH. Windows only; elsewhere (a rehearsal) it is skipped.
if [ "${RUNNER_OS:-}" = Windows ] && [ -n "$EPATH" ]; then
  printf '#include <stdbool.h>\nint main(void) { bool b = true; return b ? 0 : 1; }\n' > "$OUT/direct.c"
  DC="$(cygpath -w "$OUT/direct.c")"; DO="$(cygpath -w "$OUT/direct.o")"
  # Every variable aquery shows for the first check action, PATH in this shell's spelling (Git's
  # bash turns it back into Windows' when it starts cmd.exe); and what Windows itself needs.
  EV=()
  while IFS= read -r kv; do
    kv="${kv# }"
    case "$kv" in
      PATH=*) EV+=("PATH=$(cygpath -u -p "${kv#PATH=}")") ;;
      ?*=*) EV+=("$kv") ;;
    esac
  done < <(tr -d '\r' < "$OUT/aquery.txt" | sed -n 's/^  Environment: \[\(.*\)\]$/\1/p' | head -1 | tr ',' '\n')
  # env -i clears the job's MSYS_NO_PATHCONV and MSYS2_ARG_CONV_EXCL, which env.exe itself reads as
  # it starts cmd.exe; without them Git's bash rewrites /c as C:/ and cmd.exe runs no command. PATH
  # is still turned into Windows' form: that conversion doesn't depend on them. No stdin, so that
  # cmd.exe can't wait for input.
  drc=0
  env -i SYSTEMROOT="${SYSTEMROOT:-C:\\Windows}" TMP="${TMP:-}" TEMP="${TEMP:-}" \
    MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "${EV[@]}" \
    /c/Windows/System32/cmd.exe /c "C:\\msys64\\mingw64\\bin\\gcc -v -c $DC -o $DO" < /dev/null > "$OUT/direct.txt" 2>&1 || drc=$?
  printf '%s\n' "${EV[@]}" > "$OUT/direct-env.txt"
  # The compile counts as run only if gcc's own -v lines are there (COLLECT_GCC= and its cc1 call):
  # an exit code alone can come from cmd.exe with no compile behind it.
  if grep -q '^COLLECT_GCC=' "$OUT/direct.txt" && grep -qE '[/\\]cc1(\.exe)?"? ' "$OUT/direct.txt"; then
    DIRECT="direct compile with the check's PATH: exit $drc, gcc's -v lines present"
    [ "$drc" != 0 ] || [ -f "$OUT/direct.o" ] || DIRECT="$DIRECT, but no object written"
  else
    DIRECT="direct compile: did not start (exit $drc, no gcc -v lines)"
    DIRECT_FAILED=1
    echo "::error::the direct compile did not start: direct.txt has no gcc -v lines (cmd.exe exit $drc)" >&2
  fi
else
  DIRECT="direct compile: not run"
fi

set_or_not() { if grep -qE "^#define $1( |$)" "$OUT/config.h"; then echo set; else echo unset; fi; }
NSET="$(grep -cE '^#define HAVE_' "$OUT/config.h" || true)"
W_ON=0; WL=""
for n in "${WITNESSES[@]}"; do
  v="$(set_or_not "$n")"; WL="$WL $n=$v"
  [ "$v" != set ] || W_ON=$((W_ON + 1))
done
case "$W_ON" in
  "${#WITNESSES[@]}") ANS="right" ;;
  0) ANS="all no" ;;
  *) ANS="mixed ($W_ON of ${#WITNESSES[@]})" ;;
esac
DBG="$(grep -c 'Executing compile' "$OUT/build.txt" || true)"
echo "$K, rules_cc_autoconf $REL, PATH $WIRING, Bazel $USE_BAZEL_VERSION: answers $ANS; $NSET HAVE_ names set;$WL; $NACT check actions (aquery exit $arc), check PATH=${EPATH:-?}; build exit $brc, $DBG compile commands printed; $DIRECT" | tee "$OUT/verdict.txt"
# A row whose direct compile never started has no evidence for the question it is there for.
[ -z "${DIRECT_FAILED:-}" ] || exit 1
