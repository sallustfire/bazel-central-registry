/* What a consumer relies on: data the adaptive arithmetic coder compresses comes back byte for
 * byte, in each of the eight modes htslib's CRAM 3.1 encoder lists (cram/cram_structs.h). */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <htscodecs/arith_dynamic.h>

/* The order byte's flags, as arith_dynamic.c defines them (X_PACK, X_RLE, X_STRIPE); no
 * installed header exports them. */
#define ARITH_PACK 0x80
#define ARITH_RLE 0x40
#define ARITH_STRIPE 0x08

static unsigned char in[100000];

int main(void) {
    for (unsigned i = 0; i < sizeof in; i++) in[i] = "ACGTN"[(i * 7 + i / 13 + i / 101) % 5];
    static const struct { int order; const char *name; } orders[] = {
        {0, "order 0"}, {1, "order 1"},
        {ARITH_RLE, "order 0 rle"}, {ARITH_STRIPE | 1, "order 1 stripe"},
        {ARITH_PACK, "order 0 pack"}, {ARITH_PACK | 1, "order 1 pack"},
        {ARITH_PACK | ARITH_RLE, "order 0 pack rle"},
        {ARITH_PACK | ARITH_RLE | 1, "order 1 pack rle"},
    };
    int bad = 0;
    for (size_t k = 0; k < sizeof orders / sizeof *orders; k++) {
        unsigned int clen = 0, ulen = 0;
        unsigned char *c = arith_compress(in, sizeof in, &clen, orders[k].order);
        unsigned char *u = c ? arith_uncompress(c, clen, &ulen) : NULL;
        if (!c || !u || ulen != sizeof in || memcmp(u, in, ulen) != 0) {
            fprintf(stderr, "FAIL: arith %s\n", orders[k].name);
            bad = 1;
        }
        free(c);
        free(u);
    }
    if (!bad) printf("arith round trips ok\n");
    return bad;
}
