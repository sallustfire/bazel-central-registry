# htslib 1.25 MSVC probe

A CI probe, not a module draft. This branch holds only a GitHub Actions workflow and a small
consumer. When this branch is pushed, the workflow builds and tests the htslib 1.25 module from
this fork's `htslib-1.25-flag-scope` commit with Microsoft's compiler (cl.exe, Bazel's default
Windows toolchain) on a `windows-latest` runner, on Bazel 9.x, 7.4.0, 8.x, 7.x and rolling.

It mirrors the module's presubmit tasks "Run test targets with MSVC" and "Run test module with
MSVC", and adds a consumer program that writes and reads BGZF, SAM and BAM, checks the feature set
and a 64-bit `off_t`, and reads at offset 3,000,000,000 through hFILE.

To test another commit of the module, change `HTSLIB_REGISTRY_COMMIT` in
`.github/workflows/htslib-msvc-probe.yml` and push again. Delete the branch when done.
