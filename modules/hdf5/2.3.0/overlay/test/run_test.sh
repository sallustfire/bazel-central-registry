#!/bin/sh
# Runs one of HDF5's test programs as test/CMakeTests.cmake does: in a working directory of its own, where the
# programs write their files, with $srcdir naming the directory whose testfiles/ they read (H5_get_srcdir() in
# h5test.c). That is the programs' own package in the runfiles, where the tests' testfiles/ data lands.
#
# run_test.sh [--will-fail] [--link PROGRAM] [--before PROGRAM] PROGRAM [ARG]...
#   --will-fail     pass only if PROGRAM fails, as CTest's WILL_FAIL
#   --link PROGRAM  put PROGRAM in the working directory first, for a test that runs it from there
#   --before PROGRAM  run PROGRAM, without arguments, first in the same directory, for a test that reads its files
# Each PROGRAM is a runfiles path, as $(rlocationpath) gives it.
set -eu
cd "$TEST_TMPDIR"
will_fail=false
before=
while :; do
    case $1 in
    --will-fail) will_fail=true; shift ;;
    --link) ln -s "$TEST_SRCDIR/$2" "${2##*/}"; shift 2 ;;
    --before) before=$TEST_SRCDIR/$2; shift 2 ;;
    *) break ;;
    esac
done
program=$TEST_SRCDIR/$1
shift
srcdir=${program%/*}
export srcdir
if [ -n "$before" ]; then
    "$before"
fi
if "$will_fail"; then
    if "$program" "$@"; then
        exit 1
    fi
    exit 0
fi
exec "$program" "$@"
