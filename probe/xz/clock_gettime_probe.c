/* The test program of autoconf's AC_CHECK_FUNCS([clock_gettime]), which upstream's configure links
   to set HAVE_CLOCK_GETTIME (after AC_SEARCH_LIBS([clock_gettime], [rt]), whose first try is the
   same link with no library; the overlay's checks have the same order). MinGW-w64 GCC with win32
   threads links no winpthreads, so config.h.mingw-x86_64-stock leaves it undefined; MSYS2's GCC
   uses posix threads and links winpthreads, which has clock_gettime, into every program, so
   configure run with it defines it. The "mingw_gcc" job links this with that GCC to learn which
   value configure would write. */
#define clock_gettime innocuous_clock_gettime
#include <limits.h>
#undef clock_gettime
#ifdef __cplusplus
extern "C"
#endif
char clock_gettime (void);
#if defined __stub_clock_gettime || defined __stub___clock_gettime
choke me
#endif
int main (void) { return clock_gettime (); }
