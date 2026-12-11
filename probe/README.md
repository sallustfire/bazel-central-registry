# MinGW probe: htslib 1.25 on Windows runners with a hermetic LLVM toolchain

A CI probe, not a module draft. This branch holds only a GitHub Actions workflow, a small consumer
and the checks it runs. When this branch is pushed, the workflow builds and tests htslib 1.25 as
MinGW-w64 (`x86_64-w64-windows-gnu`) on `windows-latest` runners, on Bazel 9.x, 8.x and rolling,
one job each.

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

Bazel 8.0.0, htslib's declared floor, is not in the matrix: llvm 0.8.27's MODULE.bazel does not load
on 8.0.0 or 8.1.x (`repo_name = None`), and on 8.2 to 8.4 a module extension in its graph
(`windows_support`'s `msvc_runtime`) fails. Its graph resolves from 8.5.0, the release its README
recommends, although the module declares `>=7.7.0`. Older llvm releases (0.6.0 to 0.8.11) need a
Bazel feature that 8.0.0 also lacks (`repository_ctx.repo_metadata`). The floor's MinGW coverage
stays with the cross-build on Linux.

## htslib 1.25 (`consumer/`, `htslib/`)

From this fork's `htslib-1.25-tabix-crlf` commit pinned in the workflow: one commit on top of the
`htslib-1.25` head that is the head of the registry pull request for htslib 1.25, which makes
tabix_query's compare drop the CR of each CRLF on Windows. It builds its bundled htscodecs, so the graph check fails if any htscodecs module is
in the graph. The job mirrors the module's presubmit task "Run test targets" and its test module,
with `--@htslib//:libcurl=false`, and:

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

To test another commit, change `HTSLIB_REGISTRY_COMMIT` in
`.github/workflows/htslib-mingw-llvm-probe.yml` and push again. Delete the branch when done.
