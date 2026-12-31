/* The program's own xxhash, as a program that bundles another copy has: the names lz4's copy would
   have without XXH_NAMESPACE. lz4's frame checksums must still come from lz4's copy, so a frame that
   upstream's lz4 program wrote, with a content checksum and block checksums, still decodes. */
#include <lz4frame.h>
#include <stddef.h>
#include <string.h>

unsigned int XXH32(const void* p, size_t n, unsigned int seed) { (void)p; (void)n; return seed ^ 0xdeadbeefu; }
int XXH32_reset(void* s, unsigned int seed) { (void)s; (void)seed; return 0; }
int XXH32_update(void* s, const void* p, size_t n) { (void)s; (void)p; (void)n; return 0; }
unsigned int XXH32_digest(const void* s) { (void)s; return 0; }

/* lz4 1.11.1's own program: lz4 -c -BX tiny.txt */
static const unsigned char frame[] = {0x04, 0x22, 0x4d, 0x18, 0x7c, 0x40, 0x29, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x47, 0x29, 0x00, 0x00, 0x80, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x2c, 0x20, 0x6c, 0x7a, 0x34, 0x20, 0x66, 0x72, 0x61, 0x6d, 0x65, 0x20, 0x77, 0x69, 0x74, 0x68, 0x20, 0x61, 0x20, 0x63, 0x6f, 0x6e, 0x74, 0x65, 0x6e, 0x74, 0x20, 0x63, 0x68, 0x65, 0x63, 0x6b, 0x73, 0x75, 0x6d, 0x0a, 0x7e, 0x8b, 0x99, 0x1b, 0x00, 0x00, 0x00, 0x00, 0x7e, 0x8b, 0x99, 0x1b};
static const char text[] = "hello, lz4 frame with a content checksum\n";

int main(void) {
    char back[sizeof(text)];
    LZ4F_dctx* d;
    size_t sn = sizeof(frame), dn = sizeof(back), r;
    if (LZ4F_isError(LZ4F_createDecompressionContext(&d, LZ4F_VERSION))) return 1;
    r = LZ4F_decompress(d, back, &dn, frame, &sn, NULL);
    LZ4F_freeDecompressionContext(d);
    return (LZ4F_isError(r) || r != 0 || dn != sizeof(text) - 1 || memcmp(text, back, dn)) ? 1 : 0;
}
