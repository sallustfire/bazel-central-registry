# MSVC probe: htslib 1.25 and htscodecs 1.6.7, and the stock validator

A CI probe, not a module draft. This branch holds only a GitHub Actions workflow and two small
consumers. When this branch is pushed, the workflow builds and tests two modules from this fork with
Microsoft's compiler (cl.exe, Bazel's default Windows toolchain) on `windows-latest` runners, on
Bazel 9.x, 7.4.0, 8.x, 7.x and rolling. Each module has its own job and its own pinned registry
commit. htslib depends on htscodecs, so the htslib job reads htscodecs' pinned commit too; the
htscodecs job reads nothing of htslib's.

## htslib 1.25 (`consumer/`, `htslib/`)

From this fork's `htslib-1.25-upstream-drivers` commit: `htslib-1.25-htscodecs-v2`, which builds htslib
against the htscodecs module, with eight commits on top: the build with cl.exe, no regcomp probe on
Windows, test_bgzf built and run under cl.exe, tabix_query run on Windows, the Intel macOS checks'
flag (presubmit only), upstream's eight script-driven test suites (test.pl and the seven .tst
drivers) as sh_tests, their driver finding its files through the runfiles manifest, with the
module's own cmp and diff, so they run on Windows too, and the moderate timeout (300 seconds) for
the seven .tst suites. It mirrors
the module's presubmit tasks "Run test targets with MSVC" and "Run test module with MSVC", and adds a
consumer program that writes and reads BGZF, SAM and BAM, checks the feature set and a 64-bit
`off_t`, and reads at offset 3,000,000,000 through hFILE. `htslib/compiles.py` checks, from Bazel's
JSON action listing, that cl.exe ran every C compile of htslib and its dependencies.

Builds and tests run with `--keep_going`, so one run shows every failing compile, not only the first;
the step summary lists them. The module test step checks each of the module's 30 tests by name,
with `check-tests.sh`: it fails unless all 30 run and pass, with no test missing, added, failed,
skipped or served from Bazel's cache, so a test that becomes incompatible with cl.exe can't drop out
unseen; the test module step likewise needs all 4. The check also takes the module's list of tests
from `bazel query 'tests(@htslib//...)'`. Then `htslib/script-tests.sh` checks, from the eight script
tests' logs, that each found its files in the runfiles tree, that each .tst suite printed what it
prints against a stock Linux build of the release (`htslib/stock-scripts.out`, without libcurl or
plugins), CRs dropped, and that test.pl passed the stock build's 363 cases; it lists the cmp and
diff each ran. The next step runs the eight again without a runfiles tree, Windows' default, and
checks the same with the runfiles manifest. Two steps before the tests check that the build made
the script tests' copy of `upstream_driver.sh`, and give MSYS2's bash perl, for test.pl, when it has
none, as the setup script of the registry's Windows workers does (from the image's package
database, or, if that fails, after upgrading every MSYS2 package, never as a partial upgrade),
listing which of the scripts' tools that shell has. Two more steps always run and only report: one
prints `config.h` as configure's checks wrote it under cl.exe, and the last rebuilds htslib's own
sources with warnings C4013 (a function called with no declaration in scope) and C4133 (incompatible
pointer types) raised to level 1, and lists every cl.exe warning in htslib's own sources. Bazel
compiles at warning level 1, which hides C4013, a level-3 warning; Microsoft lists C4133 at levels 1
and 3, so level 1 shows only some of its cases.

## htscodecs 1.6.7 (`htscodecs/`)

From this fork's `htscodecs-1.6.7-upstream-drivers` commit: `htscodecs-1.6.7` with upstream's six
test scripts as sh_tests, and their driver reading the runfiles manifest, so they run on Windows. It
mirrors the module's presubmit tasks "Run test targets with MSVC" and "Run test module with MSVC".
The module test step needs all 7 tests (varint and the six scripts) to run and pass, checked by name
with `check-tests.sh`, and then, with `htscodecs/script-tests.sh`, that each script found its files
through the runfiles manifest (Bazel makes no runfiles tree on Windows by default), ran as many
cases as a stock build, and printed what the same script prints against a stock Linux build. The
next step runs the 7 again with `--enable_runfiles` and checks the same with the runfiles tree. It
also:

- checks with `compiles.py` that cl.exe ran every C compile of htscodecs, bzip2 and the consumer, in
  both the target and the exec (genrule tool) configuration;
- runs a consumer that round trips data through every codec family, as a program and as a genrule's
  tool, with bzip2 on and with `--@htscodecs//:bz2=false`;
- runs upstream's six test scripts against the cl.exe-built test programs and compares their output
  with `stock-scripts.out`, from a stock `./configure && make` of the release on Linux, with the
  module's patch to fqzcomp.test, so fqzcomp.test runs its 16 cases.

## Stock registry validator (Linux)

A third job, `validator`, runs on `ubuntu-latest` and needs nothing from the Windows jobs. For each
module branch listed in its matrix, it fetches that branch from this fork, checks that the branch is
still at the listed head, and points `upstream/main` at the listed registry commit the branch was
built on (this fork's own `main` is old, and the validator diffs against it to look for binary
files). Then it runs the branch's own `tools/bcr_validation.py`, unmodified, the way the registry's
docs give it: `bazel run -- //tools:bcr_validation --check=<module>@<version>`, with the branch's own
Bazel version. The whole output is printed.

The job passes when the validator exits 0 with no failure and no review in its output, or exits 42
(every check passed, but a registry maintainer must review something, as for any new module) with no
failure in its output. Anything else fails it. The validator looks up each maintainer's GitHub user
id; GitHub's default read-only token is passed to that step only, to keep the lookup out of the
anonymous rate limit.

To validate another branch, add an entry to the matrix with its branch, module, version, head and
registry base.

To test another commit of a module, change `HTSLIB_REGISTRY_COMMIT` or `HTSCODECS_REGISTRY_COMMIT` in
`.github/workflows/htslib-msvc-probe.yml` (or a validator entry's `head`) and push again. Delete the
branch when done.
