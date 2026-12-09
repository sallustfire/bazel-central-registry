/* What a consumer relies on: read names and quality strings come back byte for byte through the
 * name tokeniser and fqzcomp, the two codecs CRAM 3.1 adds for them. */
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <htscodecs/fqzcomp_qual.h>
#include <htscodecs/tokenise_name3.h>

#define NREC 2000
#define QLEN 100

int main(void) {
    int bad = 0;

    /* Names, newline separated on the way in, NUL separated on the way out. The encoder turns
     * the newlines into NULs in place, so the second run reads NUL-separated names. */
    static char names[NREC * 48];
    size_t n = 0;
    for (int i = 0; i < NREC; i++)
        n += (size_t)snprintf(names + n, sizeof names - n, "SRR%d.%d:L%d:%d:%d\n", 1234567, i, i % 8,
                              1000 + (i * 37) % 9000, (i * 101) % 20000);
    for (int arith = 0; arith <= 1; arith++) {
        /* At level 5 the tokeniser also tries the arithmetic coder's bzip2 mode, which aborts in
         * a build without bzip2 (an upstream fault); level 3 tries no bzip2 mode, so the
         * arithmetic run uses it and the test holds with and without bzip2. */
        int level = arith ? 3 : 5;
        int clen = 0;
        uint32_t ulen = 0;
        uint8_t *c = tok3_encode_names(names, (int)n, level, arith, &clen, NULL);
        uint8_t *u = c ? tok3_decode_names(c, (uint32_t)clen, &ulen) : NULL;
        int ok = u && ulen == n;
        for (size_t i = 0; ok && i < n; i++) ok = u[i] == (names[i] == '\n' ? '\0' : (uint8_t)names[i]);
        if (!ok) {
            fprintf(stderr, "FAIL: tokenise_name3, %s\n", arith ? "arithmetic" : "rANS");
            bad = 1;
        }
        free(c);
        free(u);
    }

    /* Qualities, one record of QLEN per read. */
    static char quals[NREC * QLEN];
    static uint32_t lens[NREC], flags[NREC];
    for (int i = 0; i < NREC; i++) {
        lens[i] = QLEN;
        flags[i] = 0;
        for (int j = 0; j < QLEN; j++) quals[i * QLEN + j] = (char)(2 + (i * 7 + j * 3 + j / 10) % 40);
    }
    fqz_slice s = {NREC, lens, flags};
    for (int strat = 0; strat <= 3; strat++) {
        size_t clen = 0, ulen = 0;
        char *c = fqz_compress(3 /* CRAM 3.1 */, &s, quals, sizeof quals, &clen, strat, NULL);
        char *u = c ? fqz_decompress(c, clen, &ulen, NULL, 0) : NULL;
        if (!u || ulen != sizeof quals || memcmp(u, quals, ulen) != 0) {
            fprintf(stderr, "FAIL: fqzcomp strategy %d\n", strat);
            bad = 1;
        }
        free(c);
        free(u);
    }
    if (!bad) printf("names and qualities round trips ok\n");
    return bad;
}
