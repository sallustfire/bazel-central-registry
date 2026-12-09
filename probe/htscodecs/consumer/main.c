/* A fresh consumer of @htscodecs 1.6.7: round trips data through every codec family by the
 * public headers alone, and reports whether the arithmetic coder's bzip2 mode is in the library.
 * Built with EXPECT_BZ2 defined, it also fails when that mode disagrees with the flag. */
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <htscodecs/arith_dynamic.h>
#include <htscodecs/fqzcomp_qual.h>
#include <htscodecs/htscodecs.h>
#include <htscodecs/rANS_static.h>
#include <htscodecs/rANS_static4x16.h>
#include <htscodecs/tokenise_name3.h>
#include <htscodecs/varint.h>

#define N 250000
static unsigned char in[N];

static int same(const unsigned char *u, unsigned int ulen) {
    return u && ulen == N && memcmp(u, in, N) == 0;
}

static int r4x16(int order, const char *what) {
    unsigned int clen = 0, ulen = 0;
    unsigned char *c = rans_compress_4x16(in, N, &clen, order);
    unsigned char *u = c ? rans_uncompress_4x16(c, clen, &ulen) : NULL;
    int ok = same(u, ulen);
    printf("%-22s %s %u -> %u bytes\n", what, ok ? "ok" : "FAIL", N, clen);
    free(c); free(u);
    return !ok;
}

static int r4x8(int order) {
    unsigned int clen = 0, ulen = 0;
    unsigned char *c = rans_compress(in, N, &clen, order);
    unsigned char *u = c ? rans_uncompress(c, clen, &ulen) : NULL;
    int ok = same(u, ulen);
    printf("rans4x8 order %d        %s %u -> %u bytes\n", order, ok ? "ok" : "FAIL", N, clen);
    free(c); free(u);
    return !ok;
}

static int arith(int mode, const char *what) {
    unsigned int clen = 0, ulen = 0;
    unsigned char *c = arith_compress(in, N, &clen, mode);
    unsigned char *u = c ? arith_uncompress(c, clen, &ulen) : NULL;
    int ok = same(u, ulen);
    printf("%-22s %s %u -> %u bytes\n", what, ok ? "ok" : "FAIL", N, clen);
    free(c); free(u);
    return !ok;
}

int main(void) {
    /* Bases with runs and a slow drift, so every order and transform has something to find. */
    for (unsigned i = 0; i < N; i++) in[i] = (unsigned char)"ACGTN"[(i * 13 + i / 9 + i / 401) % 5];
    int bad = 0;

    bad |= r4x8(0);
    bad |= r4x8(1);
    bad |= r4x16(0, "rans4x16 order 0");
    bad |= r4x16(1, "rans4x16 order 1");
    bad |= r4x16(RANS_ORDER_X32 | 0, "rans32x16 order 0");
    bad |= r4x16(RANS_ORDER_X32 | 1, "rans32x16 order 1");
    bad |= r4x16(RANS_ORDER_PACK | 0, "rans4x16 pack");
    bad |= r4x16(RANS_ORDER_RLE | 1, "rans4x16 rle");
    bad |= r4x16(RANS_ORDER_STRIPE | 0, "rans4x16 stripe");
    bad |= arith(0, "arith order 0");
    bad |= arith(1, "arith order 1");
    bad |= arith(0x40 | 1, "arith rle order 1");

    /* The arithmetic coder's bzip2 mode (0x04) compresses only in a library built with bzip2. */
    {
        unsigned int clen = 0, ulen = 0;
        unsigned char *c = arith_compress(in, N, &clen, 0x04);
        int on = c != NULL;
        unsigned char *u = c ? arith_uncompress(c, clen, &ulen) : NULL;
        int b = on && !same(u, ulen);
        printf("bz2 mode %s%s\n", on ? "on" : "off", b ? " FAIL (round trip)" : "");
#ifdef EXPECT_BZ2
        if (on != EXPECT_BZ2) { printf("bz2 mode FAIL: the flag says %d\n", EXPECT_BZ2); b = 1; }
#endif
        bad |= b; free(c); free(u);
    }

    /* Read names through the name tokeniser (rANS, level 5). */
    {
        static char names[3000 * 40];
        size_t n = 0;
        for (int i = 0; i < 3000; i++)
            n += (size_t)snprintf(names + n, sizeof names - n, "HWI-%d:%d:%d:%d\n", 7, i % 4,
                                  100 + (i * 31) % 5000, (i * 17) % 30000);
        int clen = 0;
        uint32_t ulen = 0;
        uint8_t *c = tok3_encode_names(names, (int)n, 5, 0, &clen, NULL);
        uint8_t *u = c ? tok3_decode_names(c, (uint32_t)clen, &ulen) : NULL;
        int ok = u && ulen == n;
        for (size_t i = 0; ok && i < n; i++) ok = u[i] == (names[i] == '\n' ? '\0' : (uint8_t)names[i]);
        printf("name tokeniser         %s %zu -> %d bytes\n", ok ? "ok" : "FAIL", n, clen);
        bad |= !ok; free(c); free(u);
    }

    /* Quality strings through fqzcomp. */
    {
        enum { R = 1000, L = 120 };
        static char q[R * L];
        static uint32_t lens[R], flags[R];
        for (int i = 0; i < R; i++) {
            lens[i] = L;
            for (int j = 0; j < L; j++) q[i * L + j] = (char)(2 + (i * 5 + j * 2 + j / 15) % 38);
        }
        fqz_slice s = {R, lens, flags};
        size_t clen = 0, ulen = 0;
        char *c = fqz_compress(3, &s, q, sizeof q, &clen, 0, NULL);
        char *u = c ? fqz_decompress(c, clen, &ulen, NULL, 0) : NULL;
        int ok = u && ulen == sizeof q && memcmp(u, q, ulen) == 0;
        printf("fqzcomp                %s %zu -> %zu bytes\n", ok ? "ok" : "FAIL", sizeof q, clen);
        bad |= !ok; free(c); free(u);
    }

    {
        uint8_t buf[16];
        int n = var_put_u64(buf, buf + sizeof buf, 9876543210123ULL);
        uint64_t v = 0;
        var_get_u64(buf, buf + n, &v);
        printf("varint                 %s\n", v == 9876543210123ULL ? "ok" : "FAIL");
        bad |= v != 9876543210123ULL;
    }

    printf("htscodecs %s: %s\n", htscodecs_version(), bad ? "FAIL" : "CONSUMER OK");
    return bad;
}
