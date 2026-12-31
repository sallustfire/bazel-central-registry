# CI probe of bcftools 1.25 at 971557a8: the four Apple Silicon rows that got no runner

This commit, for the fork's branch `ci-probe/bcftools-1.25-on-main-ece87fc8-apple-debug-r2-mac-arm64`,
is the r2 probe (`ci-probe/bcftools-1.25-on-main-ece87fc8-apple-debug-r2`, run 50049246414) cut
down to the four macos-latest (Apple Silicon) rows that GitHub never gave a runner, so they never
ran: Bazel 9.3.3 with plugins on, 10.0.0rc4 with plugins off, and 8.0.0 with plugins on and off.
They run one at a time, as before. Changes from the r2 probe:

- the workflow keeps only the `head`, `macos` (those four rows) and `report` jobs;
- the r2 probe's start deadline for macOS rows (01:00 UTC on 18 December 2026) is gone, and so
  are the MinGW rows' registry pins;
- `probe/tools/rdynamic.sh` is the MinGW re-read probe's (branch
  `ci-probe/bcftools-1.25-on-main-ece87fc8-apple-debug-r2-mingw`) with one change. That probe found
  bcftools' outputs with `bazel cquery --output=files @bcftools//:bcftools`, which can also list
  the exec-configuration copy that the tests build, first or second by a configuration hash. This
  one asks for `config(@bcftools//:bcftools, target)`, requires exactly one program path, and
  looks under output_base's `execroot/_main`; it prints the commands' error text on a miss;
- the MinGW helper files (`htslib/`, `bcftools/`, `tools/unmark_script_tests.py`,
  `check-tests.sh`) are not here, since no MinGW row is.

It sits on 971557a8 and adds only `.github/workflows/bcftools-r2-probe.yml` and this `probe/`
folder. The rest of this file is the r2 probe's, unchanged, so its rows, the MinGW paragraph and
the deadline guard describe that probe, not this one.

## The r2 probe


A CI probe, not a module draft. This commit sits on the fork's
`bcftools-1.25-on-main-ece87fc8-apple-debug-r2` branch, at 971557a8, and adds only
`.github/workflows/bcftools-r2-probe.yml` and this `probe/` folder. When its own branch,
`ci-probe/bcftools-1.25-on-main-ece87fc8-apple-debug-r2`, is pushed to the fork, the workflow runs
bcftools' presubmit tasks' targets and flags at 971557a8 on GitHub's runners, with plugins on and
off, and reads on
each row what 971557a8 changed. Nothing here is part of the module, and nothing here changes it.

## What 971557a8 changed

Before it, `//:bcftools` took `-rdynamic` from a select: on with plugins on outside Windows. Now,
as upstream's `configure.ac` (lines 170-178) does, the module's `:configure` links an empty
program with `-rdynamic` (`bcftools_cv_cc_rdynamic`, in the plugins-on arm only) using the
toolchain that builds bcftools; the result sets `CC_RDYNAMIC_OPT`, which the new
`autoconf_linkopts` target `:dynamic_flags` writes to `dynamic_flags.flags`, and only `//:bcftools`
links with that file. On Windows (upstream's `Makefile`, lines 183-184, empties `DYNAMIC_FLAGS`
there) and with plugins off, no check runs and the file is empty.

## Rows

| Job | Runner | Toolchain | Bazel | Plugins |
|---|---|---|---|---|
| linux (12) | ubuntu-24.04, ubuntu-24.04-arm | the image's GCC, Bazel's autodetected toolchain | 8.0.0, 9.3.3, 10.0.0rc4 | on, off |
| macos (12, one at a time) | macos-latest (Apple Silicon), then macos-15-intel | Apple clang and ld64 (apple_support) | 9.3.3, 10.0.0rc4, 8.0.0 | on, off |
| mingw (8) | windows-latest | llvm 0.8.27 (clang, lld, MinGW-w64 on UCRT) | 9.3.3 and 8.x ("draft"); 10.0.0rc4 ("curl-wincrypt", "exec-setting") | on, off |

Each Linux and macOS row takes a presubmit task's targets and flags: `run_tests` (on Intel macOS,
`run_tests_macos_intel` with `--sandbox_block_path=/usr/local/include`) and the test module, or
with plugins off the `plugins_off` task's flag `--@bcftools//:bcftools-plugins=false`, given to
the test module too. The presubmit itself runs plugins off only on ubuntu2404 with 9.x and
rolling, and gives the test module no plugins-off task; its matrix has no 10.0.0rc4. The other
plugins-off rows, and the plugins-off test-module runs, go beyond it.
The test counts must be exact: plugins on, 14 of 14 and the test module 4 of 4; plugins off, 8 run
and 6 skipped, the test module 1 run and 3 skipped.

The MinGW rows are the bcftools job of the fork's earlier MinGW probe (branch
`ci-probe/mingw-llvm-1.25-tools-on-main-ece87fc8-apple-debug-plugins-off`), whose helper files
`htslib/`, `bcftools/`, `tools/notice.sh`, `tools/unmark_script_tests.py` and `check-tests.sh` are
copied here unchanged. "draft" reads the commit alone. On 10.0.0rc4 the draft wiring fails on curl
and htslib's `hfile_s3.c` for reasons the plugins flag doesn't reach, so those rows take
"curl-wincrypt" (curl 8.23.0.bcr.1 from the fork's commit 8d738277 and htslib with NOCRYPT from
28380dfb) and "exec-setting" (`--noincompatible_exclude_starlark_flags_from_exec_config`), as the
earlier probe did. Bazel 8.0.0 is not a MinGW row: llvm 0.8.27's graph resolves from 8.5.0 only.
The presubmit claims no Windows platform; MSVC and clang-cl are incompatible through `:configure`.

## What each row reads about -rdynamic (`tools/rdynamic.sh`)

After its tests, each row checks, in its own build:

1. the check's result file and `CC_RDYNAMIC_OPT`: present and `-rdynamic` with plugins on on Linux
   and macOS; absent with plugins off and on Windows;
2. `dynamic_flags.flags`: `-rdynamic`, or empty;
3. bcftools' link action in the target configuration (`aquery`, with its params file): exactly
   one, naming `dynamic_flags.flags`, and no `-rdynamic` of its own in it or in the exec
   configuration's copy, which Bazel 8.0.0's `aquery` also lists;
4. the program's exported symbols: on Linux `bcf_hdr_read` must be in the dynamic symbol table with
   plugins on and must not with plugins off; on macOS it is reported (a Mach-O program exports its
   global symbols with or without the flag), and required with plugins on;
5. on Linux and macOS, one relink of bcftools with `--linkopt=-v`, which makes the compiler driver
   print the linker's own command line: with plugins on it must carry GNU ld's `-export-dynamic`
   or ld64's `-export_dynamic`; on Linux with plugins off it must not. On macOS it also reports
   what Apple clang turns `-rdynamic` into. This is the reading that shows the flag reached a Mac
   link.

Each row writes its result as a step summary line and an annotation titled "rdynamic".

## Guards

- A first job checks that `bcftools-1.25-on-main-ece87fc8-apple-debug-r2` is still at 971557a8,
  that this commit's parent is 971557a8, and that it changes only the workflow and `probe/`.
- macOS rows run one at a time; a macOS row that gets its runner at or after 01:00 UTC on
  18 December 2026 stops at its first step, so with the 120-minute timeout none is still working
  at 03:00 UTC. A row still waiting for a Mac stays queued until the run is cancelled.
- The workflow runs only on a push to its own branch, uses no secret, and its token can only read.

Delete the branch when done.
