/* config.h for the Bazel build of libunwind 1.8.3 on Linux.
 *
 * Upstream's configure writes include/config.h.  BUILD.bazel passes many of its
 * keys as defines; this file adds the ones the sources used to find in xz's
 * config.h, which xz exported until 5.8.5, with the values configure writes on
 * Linux.  It is on no exported include path and reaches only libunwind's own
 * libraries, through implementation_deps, so it cannot shadow a dependent's
 * config.h. */

#define HAVE_SYS_PARAM_H 1
#define HAVE_SYS_TYPES_H 1

#define PACKAGE_BUGREPORT "https://github.com/libunwind/libunwind"
#define PACKAGE_STRING "libunwind 1.8.3"
