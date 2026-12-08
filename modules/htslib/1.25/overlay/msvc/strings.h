/* <strings.h>, which MSVC's library lacks. */
#ifndef HTSLIB_MSVC_STRINGS_H
#define HTSLIB_MSVC_STRINGS_H

#include <string.h>

#define strcasecmp _stricmp
#define strncasecmp _strnicmp

#endif
