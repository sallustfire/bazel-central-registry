# MSVC probe: htslib 1.25 and htscodecs 1.6.7

A CI probe, not a module draft. This branch holds only a GitHub Actions workflow and two small
consumers. When this branch is pushed, the workflow builds and tests two modules from this fork with
Microsoft's compiler (cl.exe, Bazel's default Windows toolchain) on `windows-latest` runners, on
Bazel 9.x, 7.4.0, 8.x, 7.x and rolling. Each module has its own job and its own pinned registry
commit, so neither result depends on the other.

## htslib 1.25 (`consumer/`)

From this fork's `htslib-1.25-flag-scope` commit. It mirrors the module's presubmit tasks "Run test
targets with MSVC" and "Run test module with MSVC", and adds a consumer program that writes and reads
BGZF, SAM and BAM, checks the feature set and a 64-bit `off_t`, and reads at offset 3,000,000,000
through hFILE.

## htscodecs 1.6.7 (`htscodecs/`)

From this fork's `htscodecs-1.6.7` commit. It mirrors the module's presubmit tasks "Run test targets
with MSVC" and "Run test module with MSVC", and also:

- checks with `compiles.py` that cl.exe ran every C compile of htscodecs, bzip2 and the consumer, in
  both the target and the exec (genrule tool) configuration;
- runs a consumer that round trips data through every codec family, as a program and as a genrule's
  tool, with bzip2 on and with `--@htscodecs//:bz2=false`;
- runs upstream's six test scripts against the cl.exe-built test programs and compares their output
  with `stock-scripts.out`, from a stock `./configure && make` of the release on Linux.

To test another commit of a module, change `HTSLIB_REGISTRY_COMMIT` or `HTSCODECS_REGISTRY_COMMIT` in
`.github/workflows/htslib-msvc-probe.yml` and push again. Delete the branch when done.
