"""Runs one of libzip's regression cases with upstream's runner, nihtest.

It writes the nihtest.conf that regress/CMakeLists.txt configures from
regress/support/nihtest.conf.in, with the paths Bazel gives, and runs
`nihtest -v <case>.test` in the test's temporary directory, as ctest does.

nihtest exits with 77 to skip a case: one whose "features" line names a define
that config.h lacks (for example HAVE_LIBZSTD with --@libzip//:enable_zstd=False),
or whose precheck fails (the clone-fs cases, on a file system that can't
clone a file range). ctest counts 77 as skipped (SKIP_RETURN_CODE); Bazel has
no skipped result, so this test passes and logs "SKIPPED".
"""

import argparse
import os
import sys
import zipfile

from nihtest import __main__ as nihtest_main
from python.runfiles import runfiles

# regress/CMakeLists.txt's testinput target unpacks these into the directory
# ctest runs in, where nihtest looks for input files first.
_PACKED_INPUTS = ["manyfiles-zip.zip", "bigzero-zip.zip"]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--case", required=True, help="runfiles path of <case>.test")
    parser.add_argument("--data", required=True, help="runfiles path of a file in regress/data")
    parser.add_argument("--config-h", required=True, help="runfiles path of libzip's config.h")
    parser.add_argument("--program", action="append", default=[], help="runfiles path of a program the cases run")
    args = parser.parse_args()

    files = runfiles.Create()

    def locate(path):
        full = files.Rlocation(path)
        if full is None or not os.path.exists(full):
            sys.exit(f"{path}: not in the runfiles")
        return os.path.abspath(full)

    case_file = locate(args.case)
    case = os.path.basename(case_file)
    regress_dir = os.path.dirname(case_file)
    data_dir = os.path.dirname(locate(args.data))
    config_h = locate(args.config_h)
    program_dirs = sorted({os.path.dirname(locate(program)) for program in args.program})

    work = os.path.join(os.environ["TEST_TMPDIR"], "nihtest")
    os.makedirs(work, exist_ok=True)
    os.chdir(work)

    with open(case_file, encoding="utf-8") as f:
        case_text = f.read()
    for packed in _PACKED_INPUTS:
        with zipfile.ZipFile(os.path.join(data_dir, packed)) as archive:
            for name in archive.namelist():
                if name in case_text:
                    archive.extract(name, work)

    separator = "\n    "
    with open("nihtest.conf", "w", encoding="utf-8") as conf:
        conf.write(f"""[settings]
features-files = {config_h}
test-input-directories = {regress_dir}{separator}{data_dir}
program-directories = {separator.join(program_dirs)}
default-program = ziptool_regress
default-stderr-replace = "^([A-Z]:)?[^ :]*: " ""

[comparators]
zip.zip = zipcmp -pv
nzip.zip = files_differ
""")

    sys.argv = ["nihtest", "-C", "nihtest.conf", "-v", case]
    result = nihtest_main.main()
    if result == 77:
        print(f"SKIPPED: {case} (nihtest exit 77: a feature it needs is off, or its precheck failed)")
        return 0
    return result


if __name__ == "__main__":
    sys.exit(main())
