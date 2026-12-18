/* SPDX-License-Identifier: 0BSD */

/* configure writes lib/getopt.h only where gl_GETOPT replaces getopt_long.
   This one is on every program's include path, so it stands in front of the
   C library's <getopt.h> in every build: where config.h sets the rpl_ prefix
   it is gnulib's header, and elsewhere it steps aside for the C library's.  */
#if defined __GETOPT_PREFIX
# include "getopt.in.h"
#else
# include_next <getopt.h>
#endif
