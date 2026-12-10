#!/usr/bin/env bash
# Runs one of upstream's script-driven tests (test.pl, or a .tst file through its shell driver) as
# its Makefile's check target does: from a copy of the source tree's test directory, with the
# programs where the scripts look for them, and the script's own command line. The scripts are
# upstream's, unchanged; this only lays out the tree they expect.
#
#   upstream_driver.sh TESTDIR_FILE CMP [PROGRAM AS]... -- DIR COMMAND [ARG]...
#
# TESTDIR_FILE, CMP and each PROGRAM are $(rlocationpath)s. The files of the directory holding
# TESTDIR_FILE are copied to test/ under TEST_TMPDIR, which stands in for the source root: the
# scripts write temporaries beside their inputs, and test.pl finds the tree from its own real path.
# Each PROGRAM is linked at the relative path AS (bgzip, test/test_view, ...), with .exe added where
# the program's file name ends in it, as on Windows; the shell finds test/test_view.exe for
# test/test_view. CMP is linked as cmp and as diff into a directory put first on PATH; the driver
# checks that the scripts would run it, and that it tells files apart. Then COMMAND replaces this
# process in DIR, relative to that root, with TMPDIR set to TEST_TMPDIR, so test.pl's temporary
# directory is in the test's own scratch space too.
#
# The files come from the runfiles tree under TEST_SRCDIR when Bazel made one, and otherwise from
# the runfiles manifest, which is all Bazel makes on Windows by default, and on any platform with
# --noenable_runfiles.
set -euo pipefail

if [ $# -lt 5 ] || [ -z "${TEST_SRCDIR:-}" ] || [ -z "${TEST_TMPDIR:-}" ] \
    || [ -z "${TEST_BINARY:-}" ]; then
    echo "usage: $0 TESTDIR_FILE CMP [PROGRAM AS]... -- DIR COMMAND [ARG]... (under bazel test)" >&2
    exit 1
fi

# Under MSYS2's or Git's bash on Windows, take the POSIX tools and perl from the shell's own
# /usr/bin, and leave its conversion of POSIX paths in the arguments of Windows programs as it is
# by default, as in upstream's MinGW checks.
case "$(uname -s)" in
    MSYS* | MINGW* | CYGWIN*)
        export PATH="/usr/bin:$PATH"
        unset MSYS2_ARG_CONV_EXCL MSYS_NO_PATHCONV
        ;;
esac

testdir_file="$1"
cmp_tool="$2"
shift 2
from="$(dirname "$testdir_file")"

programs=()
places=()
while [ $# -gt 0 ] && [ "$1" != "--" ]; do
    if [ $# -lt 2 ]; then
        echo "$0: $1 has no AS path" >&2
        exit 1
    fi
    programs+=("$1")
    places+=("$2")
    shift 2
done
if [ $# -lt 3 ]; then
    echo "$0: no -- DIR COMMAND" >&2
    exit 1
fi
shift

# The directory also holds built files: the programs and cmp, which are linked in, this driver,
# and the test's own executable. On Windows that executable has a .exe launcher of the same name
# beside it; copying the two with MSYS2's cp failed for htscodecs' tests with "File exists" on the
# plain name, which MSYS2's runtime also resolves to the .exe one. None of them is copied.
self="$(basename "$TEST_BINARY")"
self="${self%.exe}"
is_built() {
    case "$1" in
        "$self" | "$self.exe" | upstream_driver_exe.sh) return 0 ;;
    esac
    local p
    for p in "${programs[@]}" "$cmp_tool"; do
        if [ "$from/$1" = "$p" ]; then
            return 0
        fi
    done
    return 1
}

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
            local rel="${1#"$from"/}"
            if is_built "$rel"; then
                return 0
            fi
            mkdir -p "$(dirname "$tree/$rel")"
            if [ -n "$2" ]; then
                cp "$2" "$tree/$rel"
            else
                : > "$tree/$rel"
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

root="$TEST_TMPDIR/source"
tree="$root/test"
bin="$TEST_TMPDIR/bin"
rm -rf "$root" "$bin"
mkdir -p "$tree" "$bin"

if [ -e "$TEST_SRCDIR/$testdir_file" ]; then
    source="runfiles tree"
    for f in "$TEST_SRCDIR/$from"/*; do
        if [ -d "$f" ]; then
            cp -RL "$f" "$tree"
        elif ! is_built "$(basename "$f")"; then
            cp -L "$f" "$tree"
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
        echo "upstream_driver.sh: no file at $TEST_SRCDIR/$testdir_file and no runfiles manifest" >&2
        exit 1
    fi
    read_manifest copy_entry
fi
chmod -R u+w "$tree"
if [ ! -f "$tree/$(basename "$testdir_file")" ]; then
    echo "upstream_driver.sh: $(basename "$testdir_file") is not in $tree" >&2
    exit 1
fi

for i in "${!programs[@]}"; do
    locate "${programs[$i]}"
    as="${places[$i]}"
    case "$target" in
        *.exe) as="$as.exe" ;;
    esac
    mkdir -p "$(dirname "$root/$as")"
    rm -f "$root/$as"
    ln -s "$target" "$root/$as"
done

# test.pl and the .tst drivers compare files with cmp, and test.pl calls diff in one case for its
# exit status alone (and to show how two files differ, when they do). MSYS2's /usr/bin has neither
# without its diffutils package, so the scripts get the module's cmp under both names, on every
# platform. PATH takes the directory as the shell spells it, which pwd gives: on Windows
# TEST_TMPDIR is a path like D:/..., whose colon would split it in two. A PATH that missed it
# would leave the scripts any other cmp, so the one they find must be this one.
locate "$cmp_tool"
ext=""
case "$target" in
    *.exe) ext=".exe" ;;
esac
ln -s "$target" "$bin/cmp$ext"
ln -s "$target" "$bin/diff$ext"
bin="$(cd "$bin" && pwd)"
export PATH="$bin:$PATH"
for tool in cmp diff; do
    found="$(command -v "$tool" || true)"
    case "$found" in
        "$bin/$tool" | "$bin/$tool.exe") ;;
        *)
            echo "upstream_driver.sh: the scripts would run $tool as '$found', not from $bin" >&2
            exit 1
            ;;
    esac
    echo "upstream_driver.sh: $tool is $found"
done

# A script passes wherever cmp finds no difference, so first check that the one it will run finds
# one, called as the scripts call it: between files of the same length, and where one file is the
# start of the other.
printf 'a\n' > "$TEST_TMPDIR/cmp-a"
printf 'b\n' > "$TEST_TMPDIR/cmp-b"
printf 'a\nb\n' > "$TEST_TMPDIR/cmp-ab"
cmp_status() {
    local status=0
    "$@" > /dev/null 2>&1 || status=$?
    echo "$status"
}
for call in "cmp" "cmp -s" "diff"; do
    # Word splitting of $call is wanted: "cmp -s" is the command and its option.
    # shellcheck disable=SC2086
    if [ "$(cmp_status $call "$TEST_TMPDIR/cmp-a" "$TEST_TMPDIR/cmp-a")" != 0 ] \
        || [ "$(cmp_status $call "$TEST_TMPDIR/cmp-a" "$TEST_TMPDIR/cmp-b")" != 1 ] \
        || [ "$(cmp_status $call "$TEST_TMPDIR/cmp-a" "$TEST_TMPDIR/cmp-ab")" != 1 ]; then
        echo "upstream_driver.sh: '$call' on PATH doesn't tell files apart" >&2
        exit 1
    fi
done
echo "upstream_driver.sh: files from the $source"

cd "$root/$1"
shift
export TMPDIR="$TEST_TMPDIR"
exec "$@"
