# LZ4

## Features

### Multithreading (1.12.0 and later)

From 1.12.0, the frame library, `@lz4//:lz4_frame`, can compress a frame with
several worker threads, which a caller asks for with
`LZ4F_preferences_t.nbWorkers`. The `lz4` CLI tool, `@lz4//programs:lz4`,
compresses frames with those workers, and uses threads of its own to
decompress and to write the legacy format (`-l`). All of this is on by
default, as in upstream's own builds of the lz4 program and the shared
library. Threads start only when a caller asks for workers.

It can be disabled with the `--@lz4//:multithreading=false` flag. A request for
workers then runs on the calling thread and writes the same output, and the
CLI tool is single-threaded.

The CLI tool's flag of earlier versions, `--@lz4//programs:multithreading`,
still works, and now turns threads on in the library too: either flag turns
them on. It can only turn them on, so `--@lz4//programs:multithreading=false`
no longer gives a single-threaded tool; use `--@lz4//:multithreading=false`.

### The CLI tool in a build action (1.12.0 and later)

The CLI tool keeps upstream's defaults. Since lz4 1.12.0, off Windows, it
refuses to write a file from an input that is a symbolic link, as `gzip` does,
unless it is given `-f`. In Bazel's sandbox the inputs of an action are
symbolic links, so a `genrule` needs one of these:

```
$(execpath @lz4//programs:lz4) -f $< $@
$(execpath @lz4//programs:lz4) -c $< > $@
```

### Multithreading for the CLI Tool (1.10.0.bcr.2 and earlier)

This module provides an option to build the `lz4` CLI tool with multithreading
support. This feature is disabled by default on all platforms.

It can be enabled with the `--@lz4//programs:multithreading=true` flag
