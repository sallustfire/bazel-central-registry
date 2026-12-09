/* Compiles only where htslib's public settings make off_t 64 bits for a dependent that includes
 * htslib's header before the system's. */
#include <htslib/hfile.h>
#include <sys/types.h>
typedef char off_t_is_64_bits[(sizeof(off_t) == 8) ? 1 : -1];
int offt_check(void) { return (int)sizeof(off_t); }
