#!/usr/bin/env bash
# Runs one of upstream's tests/*.test scripts as its check target does: from a copy of the tests
# directory, with the test programs beside the script, srcdir=. exported, and the script run by sh.
# The scripts are upstream's (fqzcomp.test with the module's patch); this only lays out the tree
# they expect and counts the cases they print.
#
#   upstream_driver.sh SCRIPT CASES PATTERN PROGRAM...
#
# SCRIPT and each PROGRAM are $(rlocationpath)s. The files under the directory holding SCRIPT are
# copied to tests/ under TEST_TMPDIR, and each PROGRAM is linked there under its own name, where
# the script calls it (./arith_dynamic, ...; on Windows the file name ends in .exe, which the
# shell finds for ./arith_dynamic). Then SCRIPT runs there, with TMPDIR set to TEST_TMPDIR. A
# script that exits 0 must also have printed exactly CASES lines matching the extended regular
# expression PATTERN: upstream's scripts can pass having run fewer cases than they hold, and this
# turns that into a failure. Carriage returns are dropped before counting: a program built with
# Microsoft's C runtime ends the lines it prints in CRLF.
#
# The files come from the runfiles tree under TEST_SRCDIR when Bazel made one, and otherwise
# from the runfiles manifest, which is all Bazel makes on Windows by default, and on any platform
# with --noenable_runfiles.
set -euo pipefail

if [ $# -lt 4 ] || [ -z "${TEST_SRCDIR:-}" ] || [ -z "${TEST_TMPDIR:-}" ]; then
    echo "usage: $0 SCRIPT CASES PATTERN PROGRAM... (under bazel test)" >&2
    exit 1
fi

script="$1"
cases="$2"
pattern="$3"
shift 3

# Under MSYS2's or Git's bash on Windows, take the POSIX tools from the shell's own /usr/bin.
case "$(uname -s)" in
    MSYS* | MINGW* | CYGWIN*) export PATH="/usr/bin:$PATH" ;;
esac

# A manifest line is "PATH TARGET". Bazel 7.4 and later write a line whose paths hold a space,
# newline or backslash with a leading space, and those characters as \s, \n and \b.
unescape() {
    local s="$1"
    s="${s//\\s/ }"
    s="${s//\\n/$'\n'}"
    s="${s//\\b/\\}"
    printf '%s' "$s"
}

# Runs "$@" PATH TARGET for each line of the manifest; TARGET is empty for an empty file.
read_manifest() {
    local m_line m_key m_target
    while IFS= read -r m_line || [ -n "$m_line" ]; do
        m_line="${m_line%$'\r'}"
        if [ "${m_line:0:1}" = " " ]; then
            m_line="${m_line:1}"
            m_key="$(unescape "${m_line%% *}")"
            m_target="$(unescape "${m_line#* }")"
        else
            m_key="${m_line%% *}"
            m_target="${m_line#* }"
        fi
        if [ "${m_line%% *}" = "$m_line" ]; then
            m_target=""
        fi
        "$@" "$m_key" "$m_target"
    done < "$manifest"
}

copy_entry() {
    case "$1" in
        "$from"/*)
            mkdir -p "$(dirname "$dir/${1#"$from"/}")"
            if [ -n "$2" ]; then
                cp "$2" "$dir/${1#"$from"/}"
            else
                : > "$dir/${1#"$from"/}"
            fi
            ;;
    esac
}

find_entry() {
    if [ "$1" = "$program" ]; then
        target="$2"
    fi
}

dir="$TEST_TMPDIR/tests"
rm -rf "$dir"
mkdir -p "$dir"
from="$(dirname "$script")"

if [ -e "$TEST_SRCDIR/$script" ]; then
    source="runfiles tree"
    cp -RL "$TEST_SRCDIR/$from/." "$dir"
    chmod -R u+w "$dir"
    for program in "$@"; do
        rm -f "$dir/$(basename "$program")"
        ln -s "$TEST_SRCDIR/$program" "$dir/$(basename "$program")"
    done
else
    source="runfiles manifest"
    manifest="${RUNFILES_MANIFEST_FILE:-}"
    if [ -z "$manifest" ] || [ ! -f "$manifest" ]; then
        for m in "$TEST_SRCDIR/MANIFEST" "${TEST_SRCDIR%.runfiles}.runfiles_manifest"; do
            if [ -f "$m" ]; then
                manifest="$m"
                break
            fi
        done
    fi
    if [ -z "$manifest" ] || [ ! -f "$manifest" ]; then
        echo "upstream_driver.sh: no file at $TEST_SRCDIR/$script and no runfiles manifest" >&2
        exit 1
    fi
    read_manifest copy_entry
    chmod -R u+w "$dir"
    for program in "$@"; do
        target=""
        read_manifest find_entry
        if [ -z "$target" ]; then
            echo "upstream_driver.sh: $program is not in $manifest" >&2
            exit 1
        fi
        rm -f "$dir/$(basename "$program")"
        ln -s "$target" "$dir/$(basename "$program")"
    done
fi
if [ ! -f "$dir/$(basename "$script")" ]; then
    echo "upstream_driver.sh: $(basename "$script") is not in $dir" >&2
    exit 1
fi

cd "$dir"
export srcdir=.
export TMPDIR="$TEST_TMPDIR"
status=0
sh "./$(basename "$script")" | tee "$TEST_TMPDIR/stdout.txt" || status=$?
if [ "$status" -ne 0 ]; then
    exit "$status"
fi
found="$(tr -d '\r' < "$TEST_TMPDIR/stdout.txt" | grep -cE -- "$pattern" || true)"
if [ "$found" -ne "$cases" ]; then
    echo "upstream_driver.sh: $(basename "$script") printed $found lines matching '$pattern', not $cases" >&2
    exit 1
fi
echo "upstream_driver.sh: $(basename "$script"): $found cases, files from the $source"
