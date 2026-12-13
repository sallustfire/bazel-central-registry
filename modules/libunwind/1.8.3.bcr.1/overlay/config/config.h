/* The keys libunwind's sources found in xz's config.h, which xz exported up
 * to 5.4.5.bcr.9, and BUILD.bazel doesn't pass as defines, with the values a
 * plain ./configure writes on Linux. Private: only libunwind's own libraries
 * reach it, through implementation_deps. */

#define HAVE_SYS_PARAM_H 1
#define HAVE_SYS_TYPES_H 1

#define PACKAGE_BUGREPORT "https://github.com/libunwind/libunwind"
#define PACKAGE_STRING "libunwind 1.8.3"
