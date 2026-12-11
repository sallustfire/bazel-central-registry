# LZ4

## Features

### Multithreaded frame compression (1.11.1 and later)

From 1.11.1, the frame library, `@lz4//:lz4_frame`, can compress a frame with
several worker threads, which a caller asks for with
`LZ4F_preferences_t.nbWorkers`. This is on by default, as in upstream's own
builds of the lz4 program and the shared library. Threads start only when a
caller asks for workers.

It can be disabled with the `--@lz4//:multithreading=false` flag. A request for
workers then runs on the calling thread and writes the same output.

### Multithreading for the CLI Tool (1.10.0.bcr.2 and earlier)

This module provides an option to build the `lz4` CLI tool with multithreading
support. This feature is disabled by default on all platforms.

It can be enabled with the `--@lz4//programs:multithreading=true` flag
