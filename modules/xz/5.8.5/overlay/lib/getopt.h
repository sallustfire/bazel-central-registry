/* SPDX-License-Identifier: 0BSD */

/* configure writes lib/getopt.h only where gl_GETOPT replaces getopt_long, and
   a Bazel package can't hold a header that exists only when a probe fails.
   Where config.h sets the rpl_ prefix this is gnulib's header; elsewhere it
   steps aside for the C library's.  */
#if defined __GETOPT_PREFIX
# include "getopt.in.h"
#else
# include_next <getopt.h>
#endif
