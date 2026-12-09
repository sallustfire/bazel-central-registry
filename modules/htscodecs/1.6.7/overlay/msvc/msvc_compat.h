/* Force-included into htscodecs' own compiles under MSVC: ssize_t, which fqzcomp_qual.c uses
 * without including <unistd.h>, and MSVC's library lacks. From htslib's msvc_compat.h. */
#ifndef HTSCODECS_MSVC_COMPAT_H
#define HTSCODECS_MSVC_COMPAT_H

#include <stdint.h>

#ifndef _SSIZE_T_DEFINED
#define _SSIZE_T_DEFINED
typedef intptr_t ssize_t;
#endif

#endif
