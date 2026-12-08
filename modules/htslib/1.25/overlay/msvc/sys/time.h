/* <sys/time.h>, which MSVC's library lacks. */
#ifndef HTSLIB_MSVC_SYS_TIME_H
#define HTSLIB_MSVC_SYS_TIME_H

#include <time.h>

/* Winsock defines the same struct. */
#if !defined(_TIMEVAL_DEFINED) && !defined(_WINSOCKAPI_)
#define _TIMEVAL_DEFINED
struct timeval {
    long tv_sec;
    long tv_usec;
};
#endif

struct timezone;

static __inline int gettimeofday(struct timeval *tv, struct timezone *tz) {
    struct timespec now;
    (void)tz;
    if (!timespec_get(&now, TIME_UTC)) return -1;
    tv->tv_sec = (long)now.tv_sec;
    tv->tv_usec = now.tv_nsec / 1000;
    return 0;
}

#endif
