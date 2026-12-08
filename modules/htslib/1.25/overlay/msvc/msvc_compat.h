/* Force-included into htslib's own compiles under MSVC: POSIX names that upstream's sources use
 * without including the header POSIX puts them in. */
#ifndef HTSLIB_MSVC_COMPAT_H
#define HTSLIB_MSVC_COMPAT_H

#include <io.h>
#include <limits.h>
#include <signal.h>
#include <stdint.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <time.h>

/* After <io.h>, which declares the 32-bit lseek this replaces: off_t is 64 bits here. */
#define lseek _lseeki64

#ifndef _SSIZE_T_DEFINED
#define _SSIZE_T_DEFINED
typedef intptr_t ssize_t;
#endif

#define S_ISREG(m) (((m) & _S_IFMT) == _S_IFREG)
#define S_ISDIR(m) (((m) & _S_IFMT) == _S_IFDIR)
#define SSIZE_MAX INTPTR_MAX

/* Declared as <windows.h> declares it, which this header doesn't include. */
__declspec(dllimport) void __stdcall Sleep(unsigned long milliseconds);

static __inline int nanosleep(const struct timespec *request, struct timespec *remaining) {
    (void)remaining;
    Sleep((unsigned long)(request->tv_sec * 1000 + (request->tv_nsec + 999999) / 1000000));
    return 0;
}

#endif
