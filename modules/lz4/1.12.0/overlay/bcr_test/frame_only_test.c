#include <lz4.h>
#include <lz4hc.h>
#include <lz4frame.h>
int main(void) {
    return (LZ4_compressBound(100) > 100 && LZ4HC_CLEVEL_MAX == 12 && LZ4F_compressBound(100, NULL) > 100) ? 0 : 1;
}
