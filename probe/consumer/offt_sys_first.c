/* The same check, with the system's header first: a dependent must still see a 64-bit off_t. */
#include <sys/types.h>
#include <htslib/hfile.h>
typedef char off_t_is_64_bits_sys_first[(sizeof(off_t) == 8) ? 1 : -1];
int offt_sys_first_check(void) { return (int)sizeof(off_t); }
