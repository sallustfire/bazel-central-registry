/* What a consumer relies on: data rANS compresses comes back byte for byte, and data compressed
 * with the SIMD codecs reads back with the scalar ones and the other way round. htscodecs has
 * SIMD code only for the 32-way orders; the other orders run scalar either way. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <htscodecs/rANS_static.h>
#include <htscodecs/rANS_static4x16.h>

static unsigned char in[200000];

static int check(const char *what, unsigned char *u, unsigned int ulen) {
    int bad = !u || ulen != sizeof in || memcmp(u, in, ulen) != 0;
    if (bad) fprintf(stderr, "FAIL: %s\n", what);
    free(u);
    return bad;
}

int main(void) {
    for (unsigned i = 0; i < sizeof in; i++) in[i] = "ACGTN"[(i * 7 + i / 13 + i / 101) % 5];
    int bad = 0;

    for (int order = 0; order <= 1; order++) {
        unsigned int clen = 0, ulen = 0;
        unsigned char *c = rans_compress(in, sizeof in, &clen, order);
        unsigned char *u = c ? rans_uncompress(c, clen, &ulen) : NULL;
        bad |= check(order ? "rans4x8 order 1" : "rans4x8 order 0", u, ulen);
        free(c);
    }

    static const struct { int order; const char *name; } orders[] = {
        {0, "4x16 order 0"}, {1, "4x16 order 1"},
        {RANS_ORDER_X32 | 0, "32x16 order 0"}, {RANS_ORDER_X32 | 1, "32x16 order 1"},
        {RANS_ORDER_PACK | 1, "pack"}, {RANS_ORDER_RLE | 1, "rle"},
        {RANS_ORDER_STRIPE | 1, "stripe"}, {RANS_ORDER_CAT, "cat"},
        {RANS_ORDER_X32 | RANS_ORDER_PACK | 1, "32x16 pack"},
        {RANS_ORDER_X32 | RANS_ORDER_RLE | 1, "32x16 rle"},
        {RANS_ORDER_X32 | RANS_ORDER_STRIPE | 1, "32x16 stripe"},
    };
    for (size_t k = 0; k < sizeof orders / sizeof *orders; k++) {
        /* Every pairing of SIMD (as the CPU allows) and scalar, encoder and decoder. */
        for (int enc = 0; enc < 2; enc++) {
            for (int dec = 0; dec < 2; dec++) {
                char what[80];
                snprintf(what, sizeof what, "%s, %s encoder, %s decoder", orders[k].name,
                         enc ? "SIMD" : "scalar", dec ? "SIMD" : "scalar");
                unsigned int clen = 0, ulen = 0;
                rans_set_cpu(enc ? -1 : 0);
                unsigned char *c = rans_compress_4x16(in, sizeof in, &clen, orders[k].order);
                rans_set_cpu(dec ? -1 : 0);
                unsigned char *u = c ? rans_uncompress_4x16(c, clen, &ulen) : NULL;
                bad |= check(what, u, ulen);
                free(c);
            }
        }
    }
    rans_set_cpu(-1);
    if (!bad) printf("rans round trips ok\n");
    return bad;
}
