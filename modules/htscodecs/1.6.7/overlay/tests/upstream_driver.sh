#!/usr/bin/env bash
# Runs one of upstream's tests/*.test scripts as its check target does: from a copy of the tests
# directory, with the test programs beside the script, srcdir=. exported, and the script run by sh.
# The scripts are upstream's (fqzcomp.test with the module's patch); this only lays out the tree
# they expect and counts the cases they print.
#
#   upstream_driver.sh SCRIPT CASES PATTERN CMP PROGRAM...
#
# SCRIPT, CMP and each PROGRAM are $(rlocationpath)s. The scripts (*.test) beside SCRIPT and the
# directories of data beside it are copied to tests/ under TEST_TMPDIR, and each PROGRAM is linked
# there under its own name, where the script calls it (./arith_dynamic, ...; on Windows the file
# name ends in .exe, which the shell finds for ./arith_dynamic). CMP is linked into a directory
# put first on PATH, where the scripts find it as cmp; the driver checks that they would run it,
# and that it tells files apart. Then SCRIPT runs in tests/, with TMPDIR set to TEST_TMPDIR. A
# script that exits 0 must also have printed exactly CASES lines matching the extended regular
# expression PATTERN: upstream's scripts can pass having run fewer cases than they hold, and this
# turns that into a failure. Carriage returns are dropped before counting: a program built with
# Microsoft's C runtime ends the lines it prints in CRLF.
#
# The files come from the runfiles tree under TEST_SRCDIR when Bazel made one, and otherwise
# from the runfiles manifest, which is all Bazel makes on Windows by default, and on any platform
# with --noenable_runfiles.
set -euo pipefail

if [ $# -lt 5 ] || [ -z "${TEST_SRCDIR:-}" ] || [ -z "${TEST_TMPDIR:-}" ]; then
    echo "usage: $0 SCRIPT CASES PATTERN CMP PROGRAM... (under bazel test)" >&2
    exit 1
fi

script="$1"
cases="$2"
pattern="$3"
cmp_tool="$4"
shift 4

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

# Only the scripts and the data under the directories beside them are copied. The other files
# there are built ones: the programs, which are linked in, this driver, and the test's own
# executable. On Windows that executable has a .exe launcher of the same name beside it, and
# copying the two with MSYS2's cp failed with "File exists" on the plain name, which MSYS2's
# runtime also resolves to the .exe one.
copy_entry() {
    case "$1" in
        "$from"/*.test | "$from"/*/*)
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
    if [ "$1" = "$wanted" ]; then
        target="$2"
    fi
}

# Sets target to the file that the runfiles path $1 names.
locate() {
    if [ "$source" = "runfiles tree" ]; then
        target="$TEST_SRCDIR/$1"
        if [ ! -e "$target" ]; then
            echo "upstream_driver.sh: $1 is not in the runfiles tree" >&2
            exit 1
        fi
    else
        target=""
        wanted="$1"
        read_manifest find_entry
        if [ -z "$target" ]; then
            echo "upstream_driver.sh: $1 is not in $manifest" >&2
            exit 1
        fi
    fi
}

dir="$TEST_TMPDIR/tests"
bin="$TEST_TMPDIR/bin"
rm -rf "$dir" "$bin"
mkdir -p "$dir" "$bin"
from="$(dirname "$script")"

if [ -e "$TEST_SRCDIR/$script" ]; then
    source="runfiles tree"
    for f in "$TEST_SRCDIR/$from"/*; do
        if [ -d "$f" ]; then
            cp -RL "$f" "$dir"
        else
            case "$f" in
                *.test) cp -L "$f" "$dir" ;;
            esac
        fi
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
fi
chmod -R u+w "$dir"
for program in "$@"; do
    locate "$program"
    ln -s "$target" "$dir/$(basename "$program")"
done
if [ ! -f "$dir/$(basename "$script")" ]; then
    echo "upstream_driver.sh: $(basename "$script") is not in $dir" >&2
    exit 1
fi

# PATH takes the directory as the shell spells it, which pwd gives: on Windows TEST_TMPDIR is a
# path like D:/..., whose colon would split it in two. A PATH that missed it would leave the
# scripts any other cmp, so the one they find must be this one.
locate "$cmp_tool"
ln -s "$target" "$bin/$(basename "$cmp_tool")"
bin="$(cd "$bin" && pwd)"
export PATH="$bin:$PATH"
found_cmp="$(command -v cmp || true)"
case "$found_cmp" in
    "$bin/cmp" | "$bin/cmp.exe") ;;
    *)
        echo "upstream_driver.sh: the scripts would run cmp as '$found_cmp', not from $bin" >&2
        exit 1
        ;;
esac
echo "upstream_driver.sh: cmp is $found_cmp"

# A script passes wherever cmp finds no difference, so first check that the cmp it will run finds
# one: between files of the same length, and where one file is the start of the other.
printf 'a\n' > "$TEST_TMPDIR/cmp-a"
printf 'b\n' > "$TEST_TMPDIR/cmp-b"
printf 'a\nb\n' > "$TEST_TMPDIR/cmp-ab"
cmp_status() {
    local status=0
    cmp "$TEST_TMPDIR/$1" "$TEST_TMPDIR/$2" > /dev/null 2>&1 || status=$?
    echo "$status"
}
if [ "$(cmp_status cmp-a cmp-a)" != 0 ] || [ "$(cmp_status cmp-a cmp-b)" != 1 ] \
    || [ "$(cmp_status cmp-a cmp-ab)" != 1 ]; then
    echo "upstream_driver.sh: the cmp on PATH ($(command -v cmp)) doesn't tell files apart" >&2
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
