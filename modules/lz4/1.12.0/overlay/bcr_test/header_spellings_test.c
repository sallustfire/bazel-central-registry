#include <lz4.h>
#include <lz4hc.h>
#include <lz4frame.h>
#include <lz4frame_static.h>
#include <lz4file.h>
#include "lz4.h"
#include "lz4hc.h"
#include "lz4frame.h"
#include <stdio.h>

#ifdef XXH_NAMESPACE
#error "XXH_NAMESPACE reached a consumer"
#endif
#ifdef LZ4F_MULTITHREAD
#error "LZ4F_MULTITHREAD reached a consumer"
#endif

int main(void) {
    if (LZ4_versionNumber() != 11200 || LZ4_VERSION_NUMBER != 11200) {
        fprintf(stderr, "version %d\n", LZ4_versionNumber());
        return 1;
    }
    if (LZ4F_getVersion() != LZ4F_VERSION) return 1;
    if (LZ4F_getBlockSize(LZ4F_max64KB) != 64 * 1024) return 1;
    /* A static-linking-only name, from lz4frame_static.h. */
    return LZ4F_isError(LZ4F_encodeError(LZ4F_ERROR_GENERIC)) ? 0 : 1;
}
