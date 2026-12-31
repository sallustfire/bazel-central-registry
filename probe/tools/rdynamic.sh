#!/bin/bash
# rdynamic.sh PLUGINS OS: reads, in a consumer that has built @bcftools//..., what bcftools' link
# check for -rdynamic decided and what reached the bcftools program's link.
#
#   PLUGINS  on or off: the row's value of --@bcftools//:bcftools-plugins.
#   OS       linux, mac or windows.
#
# Run from the consumer's folder, with BZL_STARTUP, FLAGS and W set as the workflow sets them, and
# bazelisk on the PATH. Written for macOS's Bash 3.2 and its BSD tools too.
#
# The module's :configure runs the check (AC_TRY_LINK of an empty program with -rdynamic, named
# bcftools_cv_cc_rdynamic) only with plugins on and outside Windows, as upstream's configure.ac
# (lines 170-178) and Makefile (lines 183-184) do. Its result sets CC_RDYNAMIC_OPT, which the
# :dynamic_flags target writes to dynamic_flags.flags; only //:bcftools links with that file.
# So the expectation is:
#
#   plugins on, Linux or macOS   the check ran and passed, CC_RDYNAMIC_OPT is -rdynamic, the flags
#                                file holds -rdynamic, bcftools' link names the flags file and has
#                                no -rdynamic of its own, and the linker was asked to export the
#                                program's symbols (GNU ld's -export-dynamic, ld64's
#                                -export_dynamic), read from a verbose relink.
#   plugins off, or Windows      no check result, an empty flags file, the link names the file and
#                                has no -rdynamic; on Linux the linker is not asked to export.
#
# On Linux the program's dynamic symbol table must hold bcf_hdr_read (an htslib function that
# plugins call) with plugins on, and must not with plugins off. A Mach-O program exports its global
# symbols with or without the flag, so on macOS the symbol table is reported, and the verbose
# relink is what shows the flag reached the linker. Exit 0 when every expectation holds, else 1.
set -u
PLUGINS="$1"; OS="$2"
case "$PLUGINS" in on|off) ;; *) echo "::error::rdynamic.sh: unknown plugins value '$PLUGINS'"; exit 2 ;; esac
case "$OS" in linux|mac|windows) ;; *) echo "::error::rdynamic.sh: unknown OS '$OS'"; exit 2 ;; esac
HERE="$(cd "$(dirname "$0")" && pwd)"
note() { bash "$HERE/notice.sh" "$@"; }
rc=0
fail() { echo "::error::$*"; rc=1; }
CHECK=no
if [ "$PLUGINS" = on ] && [ "$OS" != windows ]; then CHECK=yes; fi
D="$W/rdynamic"; rm -rf "$D"; mkdir -p "$D"

# Where bcftools' outputs are: the folder of the program that `bazel cquery --output=files` names
# for @bcftools//:bcftools in the target configuration, with the row's flags, under the execution
# root, output_base's execroot/_main. After the tests, Bazel can also hold an exec-configuration
# copy of bcftools (the tests' genrules run it), which a plain `cquery @bcftools//:bcftools` lists
# too, in an order set by a configuration hash; `config(..., target)` names the target copy alone,
# and exactly one program path is required. (`bazel info <flags> bazel-bin` printed nothing on
# Windows under Bazel 9.3.3 and 10.0.0rc4, and names the host's folder, not the target
# configuration's.) On a miss, each command's own error text is printed.
dump() { echo "--- $1 (last 40 lines)"; tail -n 40 "$2" | tr -d '\r' | cut -c1-600; echo "---"; }
# shellcheck disable=SC2086 # the startup options are a word list.
OB="$(bazelisk $BZL_STARTUP info output_base 2> "$D/info.err" | tr -d '\r')"
if [ "$OS" = windows ] && [ -n "$OB" ]; then OB="$(cygpath -u "$OB")"; fi
# shellcheck disable=SC2086 # the startup options and flags are word lists.
bazelisk $BZL_STARTUP cquery $FLAGS --output=files 'config(@bcftools//:bcftools, target)' \
    > "$D/cquery.txt" 2> "$D/cquery.err" || true
NF="$(tr -d '\r' < "$D/cquery.txt" | grep -cE '/bcftools(\.exe)?$' || true)"
F="$(tr -d '\r' < "$D/cquery.txt" | grep -E '/bcftools(\.exe)?$' | sed -n 1p)"
echo "output base: ${OB:-nothing}; cquery names $NF program path(s): ${F:-nothing}"
if [ "$NF" != 1 ]; then F=""; fi
EXT=""
if [ -n "$OB" ] && [ -n "$F" ]; then
    case "$F" in /*|[A-Za-z]:*) E="$F" ;; *) E="$OB/execroot/_main/$F" ;; esac
    if [ "$OS" = windows ]; then E="$(cygpath -u "$E")"; fi
    E="$(dirname "$E")"
    if [ -d "$E" ]; then EXT="$E"; fi
fi
if [ -z "$EXT" ]; then
    echo "::error::no bcftools outputs found (output base '${OB:-nothing}', cquery file '${F:-nothing}')"
    dump "bazel info output_base, standard error" "$D/info.err"
    dump "bazel cquery --output=files, standard output" "$D/cquery.txt"
    dump "bazel cquery --output=files, standard error" "$D/cquery.err"
    exit 1
fi
echo "bcftools outputs: $EXT"

# 1. The check's result and the substituted value, as rules_cc_autoconf wrote them (JSON files).
R1="$EXT/configure/bcftools_cv_cc_rdynamic.result.cache.json"
R2="$EXT/configure/ac_cv_subst_CC_RDYNAMIC_OPT.result.cache.json"
flat() { tr -d ' \n\r\t' < "$1"; }
if [ -f "$R1" ]; then R1V="$(flat "$R1")"; else R1V="absent"; fi
if [ -f "$R2" ]; then R2V="$(flat "$R2")"; else R2V="absent"; fi
echo "check result ($(basename "$R1")): $R1V"
echo "substitution ($(basename "$R2")): $R2V"
if [ "$CHECK" = yes ]; then
    case "$R1V" in *'"success":true'*) ;; *) fail "the -rdynamic link check did not pass: $R1V" ;; esac
    case "$R2V" in *'"value":"-rdynamic"'*) ;; *) fail "CC_RDYNAMIC_OPT is not -rdynamic: $R2V" ;; esac
else
    [ "$R1V" = absent ] || fail "the -rdynamic link check ran, but should not with plugins $PLUGINS on $OS: $R1V"
    [ "$R2V" = absent ] || fail "CC_RDYNAMIC_OPT was set, but should not be with plugins $PLUGINS on $OS: $R2V"
fi

# 2. The flags file that //:bcftools links with.
FL="$EXT/dynamic_flags.flags"
if [ -f "$FL" ]; then FLV="$(tr -d '\r' < "$FL" | tr '\n' ' ' | sed -E 's/^ +//; s/ +$//')"; else FLV="(no file)"; fi
echo "dynamic_flags.flags: [$FLV]"
if [ "$CHECK" = yes ]; then
    [ "$FLV" = "-rdynamic" ] || fail "dynamic_flags.flags holds [$FLV], expected [-rdynamic]"
else
    [ -f "$FL" ] && [ -z "$FLV" ] || fail "dynamic_flags.flags holds [$FLV], expected an empty file"
fi

# 3. bcftools' link action, with its params file: it must name the flags file and carry no
#    -rdynamic of its own (the old fixed select is gone). Some Bazel releases (8.0.0) also list
#    the exec configuration's copy, which the tests' genrules run: it is read too, and reported.
# shellcheck disable=SC2086 # the startup options and flags are word lists.
bazelisk $BZL_STARTUP aquery $FLAGS --include_param_files --output=text \
    'mnemonic("CppLink", @bcftools//:bcftools)' 2> "$D/aquery.err" | tr -d '\r' > "$D/link-aquery.txt" || true
mkdir -p "$D/actions"
awk -v d="$D/actions" '/^action /{ n++ } n { print > (d "/" n ".txt") }' "$D/link-aquery.txt"
NLINK=0; NEXEC=0; NFILE=0; NEXECFILE=0
for a in "$D"/actions/*.txt; do
    [ -f "$a" ] || continue
    CFG="$(sed -n 's/^  Configuration: //p' "$a" | sed -n 1p)"
    N="$(grep -o 'dynamic_flags\.flags' "$a" | wc -l | tr -d ' ')"
    case "$CFG" in
        *-exec*) NEXEC=$((NEXEC + 1)); NEXECFILE=$((NEXECFILE + N)) ;;
        *) NLINK=$((NLINK + 1)); NFILE=$((NFILE + N)); echo "target link action: $CFG" ;;
    esac
done
NRDYN="$(grep -oE "(^|[[:space:]'\"])-rdynamic([[:space:]'\"\\\\]|$)" "$D/link-aquery.txt" | wc -l | tr -d ' ')"
# The linker the toolchain chose, if it names one (report only).
LDK="$(grep -oE -- "-fuse-ld=[^ '\"\\]+" "$D/link-aquery.txt" | sort -u | tr '\n' ' ' | sed 's/ $//')"
echo "bcftools link actions: $NLINK in the target configuration, naming dynamic_flags.flags $NFILE times; $NEXEC listed in an exec configuration, naming it $NEXECFILE times; literal -rdynamic in any: $NRDYN; linker option: ${LDK:-none}"
if [ "$NLINK" != 1 ]; then
    fail "expected one target-configuration link action for @bcftools//:bcftools, found $NLINK"
    dump "bazel aquery, standard error" "$D/aquery.err"
fi
[ "$NFILE" -ge 1 ] || fail "bcftools' link does not name dynamic_flags.flags"
[ "$NRDYN" = 0 ] || fail "bcftools' link carries -rdynamic of its own ($NRDYN times)"
P="$(find "$EXT" -maxdepth 1 -name 'bcftools*.params' 2>/dev/null | sed -n 1p)"
if [ -n "$P" ]; then
    echo "params file on disk: $(basename "$P"), lines naming dynamic_flags.flags: $(grep -c 'dynamic_flags\.flags' "$P" || true)"
fi

# 4. The program's exported symbols.
SYMS="not read"
if [ "$OS" = linux ]; then
    readelf --dyn-syms -W "$EXT/bcftools" > "$D/dynsym.txt"
    NG="$(grep -c ' GLOBAL ' "$D/dynsym.txt" || true)"
    HB="$(awk '$5 == "GLOBAL" && $7 != "UND" && $8 == "bcf_hdr_read"' "$D/dynsym.txt" | wc -l | tr -d ' ')"
    SYMS="$NG GLOBAL dynamic symbols, bcf_hdr_read defined and exported: $HB"
    if [ "$PLUGINS" = on ]; then
        [ "$HB" -ge 1 ] || fail "bcftools does not export bcf_hdr_read with plugins on"
    else
        [ "$HB" = 0 ] || fail "bcftools exports bcf_hdr_read with plugins off"
    fi
elif [ "$OS" = mac ]; then
    nm -gU "$EXT/bcftools" > "$D/nm.txt" 2>/dev/null || true
    NG="$(grep -c . "$D/nm.txt" || true)"
    HB="$(awk '$3 == "_bcf_hdr_read"' "$D/nm.txt" | wc -l | tr -d ' ')"
    SYMS="$NG external defined symbols, _bcf_hdr_read: $HB (a Mach-O program exports these with or without the flag)"
    if [ "$PLUGINS" = on ]; then
        [ "$HB" -ge 1 ] || fail "bcftools does not export _bcf_hdr_read with plugins on"
    fi
else
    if [ -f "$EXT/bcftools.exe" ]; then SYMS="bcftools.exe built"
    elif [ -f "$EXT/bcftools" ]; then SYMS="bcftools built (no .exe suffix)"
    else fail "no bcftools program under $EXT"; fi
fi
echo "symbols: $SYMS"

# 5. What the linker itself was asked: bcftools relinked once with -v, which makes the compiler
#    driver print the linker's command line; Bazel prints a passing action's output. Not on
#    Windows, where nothing is checked. This changes the link's command line, so it runs last;
#    run twice in one output base, the second relink is a cache hit and prints nothing.
LDV="not run on Windows"
if [ "$OS" != windows ]; then
    # shellcheck disable=SC2086 # the startup options and flags are word lists.
    RRC=0
    bazelisk $BZL_STARTUP build $FLAGS --linkopt=-v -- @bcftools//:bcftools > "$D/relink.txt" 2>&1 || RRC=$?
    [ "$RRC" = 0 ] || fail "the verbose relink of bcftools failed (exit $RRC)"
    # The linker's own line: collect2 or ld with bcftools' output.
    # gcc prints collect2's line, clang the linker's, either with or without quotes around each
    # argument; gcc's COLLECT_GCC_OPTIONS line quotes with ' and so doesn't match.
    grep -E -- "(collect2|/ld|ld64|ld\.lld|ld\.gold|ld\.bfd|^ *\"?ld)[^ ]*\"? .*-o\"? +\"?[^ \"]*bcftools(\.exe)?(\"| |\$)" \
        "$D/relink.txt" > "$D/ld-line.txt" || true
    NL="$(grep -c . "$D/ld-line.txt" || true)"
    NE="$(grep -oE -- '(-export-dynamic|--export-dynamic|-export_dynamic)' "$D/ld-line.txt" | wc -l | tr -d ' ')"
    LDV="$NL linker command lines for bcftools, export-dynamic options on them: $NE"
    echo "verbose relink: $LDV"
    # cut, not a sed count: BSD sed caps a {n,m} count at 255.
    cut -c1-600 "$D/ld-line.txt"
    # Without a failed relink or a linker line there is nothing to judge by, so show the relink's
    # own output, so that the pattern above can be mended from the log.
    if [ "$RRC" != 0 ] || [ "$NL" -lt 1 ]; then
        echo "Last 80 lines of the verbose relink's output (cut to 600 columns):"
        tail -n 80 "$D/relink.txt" | cut -c1-600
    fi
    if [ "$NL" -lt 1 ]; then
        fail "the verbose relink printed no linker command line for bcftools"
    elif [ "$CHECK" = yes ]; then
        [ "$NE" -ge 1 ] || fail "the linker was not asked to export bcftools' symbols"
    elif [ "$OS" = linux ]; then
        [ "$NE" = 0 ] || fail "the linker was asked to export bcftools' symbols with plugins off"
    fi
    if [ "$OS" = mac ]; then
        DRV="$(clang -### -rdynamic -x c /dev/null -o /dev/null 2>&1 | grep -oE -- '-export_dynamic' | sort -u | tr '\n' ' ')"
        echo "Apple clang turns -rdynamic into: ${DRV:-nothing}"
        LDV="$LDV; Apple clang turns -rdynamic into ${DRV:-nothing}"
    fi
fi

if [ "$rc" = 0 ]; then V="as expected"; else V="FAILED"; fi
SUM="plugins $PLUGINS on $OS ($V): check $(printf '%s' "$R1V" | grep -oE '"success":(true|false)' || echo absent), CC_RDYNAMIC_OPT $(printf '%s' "$R2V" | grep -oE '"value":"[^"]*"' || echo absent), flags file [$FLV], link names the file $NFILE time(s) and -rdynamic $NRDYN (${LDK:-no -fuse-ld}); $SYMS; $LDV"
echo "- -rdynamic: $SUM" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
note "rdynamic" "$SUM"
exit $rc
