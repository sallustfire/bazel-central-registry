# MinGW probe of bcftools 1.25 with its plugins off, at a405d9da, on Bazel 8.x, 9.x, rolling and 10.0.0rc4, on Windows runners with a hermetic LLVM toolchain

A CI probe, not a module draft. This branch holds only a GitHub Actions workflow, a small consumer
and the checks it runs. When this branch is updated on the fork, the workflow builds and tests
bcftools 1.25 as MinGW-w64 (`x86_64-w64-windows-gnu`) on `windows-latest` runners, at the fork's
commit a405d9da, the head the bcftools draft opens from, with its plugins switched off
(`--@bcftools//:bcftools-plugins=false`, the flag of the presubmit's `plugins_off` task). The rows
are five: `draft` on 8.x and 9.x; `curl-wincrypt` and `exec-setting` (see below) on 10.0.0rc4, the
newest release candidate of Bazel 10; and `curl-wincrypt` on rolling, which only reports.

Its parent branch, `ci-probe/mingw-llvm-1.25-tools-on-main-ece87fc8-bazel10-apple-debug`, runs
bcftools' nine rows at the same pins with plugins on. `ci-probe/mingw-llvm-1.25-tools-on-main-ece87fc8-bazel10`
runs htslib, samtools and bcftools on 10.0.0rc4 with bcftools one commit earlier (128281c4), and
`ci-probe/mingw-llvm-1.25-tools-on-main-ece87fc8` the same on Bazel 9.x, 8.x and rolling. The htslib
job is turned off and samtools has no rows; what this README says of them describes those branches.
Rolling is not Bazel 10: it is Bazel's next major line (11.0.0 pre-releases). Each 10.0.0rc4 job
checks that Bazel's build label is exactly 10.0.0rc4, and, unlike a rolling row, a row on 8.x, 9.x
or 10.0.0rc4 counts: a failed build, test, test module or script test fails the job.

With plugins off, bcftools' six plugin smoke tests and the test module's three plugin tests are
incompatible and skipped, each checked by name or count; its `config.h` lacks `ENABLE_BCF_PLUGINS`
and `PLUGIN_EXT`, which `bcftools/config_diff.py`'s `plugins-off` arm allows for against configure's
plugins-on header; and `test.pl` runs without `--plugins`.

## Why

The registry's CI has no MinGW runner: its `windows` platform is Microsoft's compiler. MinGW was
checked so far by cross-building on Linux and running the programs under Wine, which works but has
traps that cost hours. This runs the MinGW build on Windows itself.

## The toolchain

The registry's `llvm` module, version 0.8.27 (github.com/hermeticbuild/hermetic-llvm), registered
by the consumer in `consumer/MODULE.bazel` for Windows and Linux x86_64 hosts and the x86_64
Windows target only. Bazel fetches a prebuilt clang and lld for the host, and builds the MinGW-w64
runtime (UCRT), compiler-rt, libunwind and libc++ from source in the same build. No compiler of the
runner's is used: the consumer sets `BAZEL_DO_NOT_DETECT_CPP_TOOLCHAIN=1`, so Bazel registers no
host C++ toolchain (Microsoft's, MSYS2's or the image's MinGW GCC) to fall back on, and
`htslib/compiles.py` checks, from Bazel's JSON action listing, that the hermetic clang ran every C
and C++ compile of htslib and its dependencies, in the target and the exec configuration, for
`x86_64-w64-windows-gnu`. MSYS2's bash is still Bazel's shell for genrules and shell actions.

The target platform is `@llvm//platforms:windows_x86_64`, and the consumers also register it as an
execution platform (`--extra_execution_platforms`). Bazel detects the runner as Windows on x86_64
alone, while the llvm module's Windows platforms also state their ABI
(`@llvm//constraints/windows/abi:gnu`); the runner's detected platform takes that setting's default,
`unconstrained`, which the toolchain maps to the same MinGW-w64 target. From Bazel 9, a test whose
rule has no `test` execution group of its own (every test here but `cc_test`) runs only on an
execution platform with all of the target platform's constraints, so without the registration each
such test fails with "No matching toolchain found for type
@bazel_tools//tools/test:default_test_toolchain_type", whose message names this remedy. The runner
does run the programs it builds, so the registration states a fact about it.

Bazel 8.0.0, htslib's declared floor, is not in the parent branch's matrix: llvm 0.8.27's MODULE.bazel does not load
on 8.0.0 or 8.1.x (`repo_name = None`), and on 8.2 to 8.4 a module extension in its graph
(`windows_support`'s `msvc_runtime`) fails. Its graph resolves from 8.5.0, the release its README
recommends, although the module declares `>=7.7.0`. Older llvm releases (0.6.0 to 0.8.11) need a
Bazel feature that 8.0.0 also lacks (`repository_ctx.repo_metadata`). The floor's MinGW coverage
stays with the cross-build on Linux.

## htslib 1.25 (`consumer/`, `htslib/`)

From the commit pinned in the workflow, d13deffa: the registry's main at ece87fc8 with the htslib
1.25 entry of this fork's `htslib-1.25` head, 560ae137, laid in as if the registry pull request for
htslib 1.25, whose head that is, had merged. d13deffa is a CI base for this fork, not for the
registry. 560ae137's last commit makes tabix_query's compare drop the CR of each CRLF on Windows.
It builds its bundled htscodecs, so the graph check fails if any htscodecs module is in the graph.
The job mirrors the module's presubmit task "Run test targets" and its test module, with
`--@htslib//:libcurl=false`, and:

- builds `@htslib//...` and the consumer with `--keep_going`, so one run shows every failing compile;
- checks the compiler, as above;
- compares htslib's `config.h`, as its configure checks wrote it with this toolchain, with the one
  upstream's configure writes for MinGW-w64 (`htslib/config.h.mingw-x86_64-flags-off`, made with
  every optional library off), with `htslib/config_diff.py` and bz2, lzma and libdeflate on;
- runs the module's 22 tests, each checked by name with `check-tests.sh`: it fails unless all 22
  run and pass, with no test missing, added, failed, skipped or served from Bazel's cache;
- runs a consumer program that writes and reads BGZF, SAM and BAM, checks the feature set and a
  64-bit `off_t`, and reads at offset 3,000,000,000 through hFILE;
- checks that htslib's registry files came from the pinned commit;
- runs the module's test module with the same toolchain added to its `MODULE.bazel`
  (`htslib/bcr_test_toolchain.bazel`): 8 of its 10 tests. The two that turn libcurl on are left
  out, because curl 8.23.0's BUILD gives every Windows build Microsoft-style options (`/D...`) that
  clang's GNU driver reads as file names. A step builds those two anyway and only reports, once the
  test-module step has run.

The build, the compile check and the test step take the same `--enable_runfiles`, so the test step
reuses the build. When a step fails, the job uploads the test logs and each module test's
TEST_TMPDIR, where the test launcher leaves the output it compared, as the artifact
`testlogs-bazel-<version>`.

## samtools and bcftools 1.25 (`samtools/`, `bcftools/`, `tools/`)

From this fork's `samtools-1.25-on-main-ece87fc8` and `bcftools-1.25-on-main-ece87fc8` heads
pinned in the workflow, the tools' registry pull-request drafts rebased onto d13deffa: each is
d13deffa with the tool on top. The rows at the drafts' heads before that rebase stay on the
`ci-probe/mingw-llvm-1.25-tools` branch. A fresh consumer names the tool and htslib, with the same
toolchain. Which htslib and curl a row builds on is its "wiring":

- `draft`: the tool's commit alone, whose htslib entry is d13deffa's, and so 560ae137's, and the
  registry's curl 8.23.0. This row is the drafts as they are.
- `curl`: curl 8.23.0.bcr.1 from the fork's `curl-8.23.0.bcr.1-mingw` commit,
  8d738277, whose Microsoft-only options are keyed on the compiler, and htslib from d13deffa.
- `curl-wincrypt`: the same curl, and htslib from the fork's `htslib-1.25-wincrypt`
  commit, 28380dfb: 560ae137 plus one commit that compiles htslib with NOCRYPT on Windows.
- `exec-setting`: the tool's commit alone, as `draft`, with one setting of the run's own in the
  consumer's (and the test module's) `.bazelrc`:
  `--noincompatible_exclude_starlark_flags_from_exec_config`. Bazel 10 turned that incompatible
  flag on; it is what keeps a command-line value of a target-scoped flag out of exec builds. Off,
  `--@htslib//:libcurl=false` reaches the exec-side htslib again, as on Bazel 9, so no curl is
  built. No module changes, and htslib's flags keep target scope.

Each override is a `single_version_override` with that commit's tree as the module's registry,
added to the consumer's and the test module's `MODULE.bazel`. They matter on Bazel 10 and rolling:
from Bazel 10, htslib's target-scoped libcurl flag takes its default (on) where htslib is built for the exec
configuration, so a tool built as a tool compiles curl, and htslib's hfile_s3.c compiles too, with
BoringSSL's headers, which wincrypt.h's macros break without NOCRYPT. Both faults were found in a
Linux cross-build; these rows check them on Windows.

The jobs mirror the tool's presubmit task "Run test targets" and its test module, and:

- pass `--@htslib//:libcurl=false`, as the htslib job does, and for samtools
  `--@samtools//:curses=false`: the ncurses module's headers are configured for Linux
  (`curses.priv.h` includes `<poll.h>`), so ncurses doesn't compile for MinGW-w64. A report-only
  step builds samtools with curses on;
- check the compiler as above, naming the tool among the repositories that must have compiles;
- compare the tool's `config.h` with the header upstream's configure writes for MinGW-w64
  (`samtools/config.h.mingw-x86_64-without-curses`, `bcftools/config.h.mingw-x86_64-default`), with
  each tool's `config_diff.py`, which reuses htslib's;
- run the tool's tests and check each by name with `check-tests.sh`. On a Windows host the module's
  own commit makes some of them incompatible, and the job expects exactly those to be skipped:
  for samtools `flag_wiring` and `exec_flag_wiring` (no `fork`), for bcftools `flag_wiring`. The
  script tests (bcftools' `test_pl`; samtools' `test_pl` and six regression runs) have no Windows
  marker: the build step builds them, and the test step leaves them out by target pattern
  (`check-tests.sh` expects them EXCLUDED). samtools runs 15 of its 24 tests, bcftools 12 of its
  14;
- check that the tool's registry files came from its pinned commit, and htslib's and curl's from
  the row's commits, once the graph has resolved, so a row whose build fails still shows them;
- run the tool's test module with the toolchain and the row's overrides added: samtools 3 of 3,
  bcftools 4 of 4. Its tests run through htslib's step launcher, which reads their files from the
  runfiles tree, so this step takes `--enable_runfiles` too;
- report, without failing, a build of the tool program with htslib's libcurl on, as
  htslib's defaults have it: the `curl` and `curl-wincrypt` rows differ in one htslib commit, so
  this shows whether the NOCRYPT fix is needed;
- run the script tests, as fetched (`tools/unmark_script_tests.py` remains for a commit that marks
  them, with `MARKED` above 0), on a Windows host, with the prebuilt launcher Bazel takes there and
  the bash, perl and POSIX tools of the shell Bazel uses, and check each by name with
  `check-tests.sh`: every script test PASSED, no other test run. On 9.x, 8.x and 10.0.0rc4 a failed
  script test fails the job; on rolling the step only reports, so a rolling row's conclusion
  answers only for its build, tests and test module. When the runner's MSYS2 is that shell, the step installs
  MSYS2's own perl and diffutils (`diff`, `cmp`) with pacman first, and reports which perl the
  tests take, its version and its package, and where `diff` and `cmp` were before and after. On
  Bazel 9 and later an action's PATH holds only MSYS2's and Windows' folders, not Git for Windows'
  `usr\bin`, whose `diff` and `cmp` the scripts found on 8.x.

A row's facts (the commits it read, the first error of a failed build, the libcurl-on build, the
script tests' result and the perl they took) are also written as annotations by
`tools/notice.sh`: GitHub's API serves those for a public repository without a sign-in, where the
job log needs one.

When a step fails, or the script tests fail, the job uploads the test logs as
`testlogs-<tool>-bazel-<version>-<wiring>`.

To test other commits, change the `*_REGISTRY_COMMIT` lines in
`.github/workflows/htslib-mingw-llvm-probe.yml` and update the branch again. Delete the branch
when done.
