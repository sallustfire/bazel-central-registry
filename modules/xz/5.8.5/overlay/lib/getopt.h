/* SPDX-License-Identifier: 0BSD */

/* The <getopt.h> of XZ Utils' programs, for the Bazel module.

   configure writes lib/getopt.h from getopt.in.h only when gl_GETOPT replaces
   getopt_long, and only then adds lib/ to the include path. A Bazel package
   can't have a header that exists only when a probe fails, so this one is
   always there. Where config.h names the rpl_ prefix, it is getopt.in.h;
   elsewhere it steps aside for the C library's own <getopt.h>, as gnulib's
   full getopt.in.h does. Every compiler without getopt_long, Microsoft's
   included, takes the first branch, so #include_next is read only by
   compilers that have it.  */

#if defined __GETOPT_PREFIX
# include "getopt.in.h"
#else
# include_next <getopt.h>
#endif
