/* The library follows the arm of --@htscodecs//:bz2 that its configuration selects, in the target
 * configuration and in the exec configuration, where a genrule's tools are built. The arithmetic
 * coder's bzip2 mode (0x04, X_EXT in arith_dynamic.c) compresses only in a library built with
 * bzip2. EXPECT_BZ2 is the arm of the configuration this file is built in. Built with
 * PRINT_SOURCE, as the tool of :exec_bz2_mode, this prints what the exec configuration's library
 * does and that configuration's arm as a source file defining exec_bz2 and exec_expect_bz2; built
 * as the test, it checks its own library against EXPECT_BZ2 and exec_bz2 against
 * exec_expect_bz2. */
#include <stdio.h>
#include <stdlib.h>

#include <htscodecs/arith_dynamic.h>

static int bz2_mode(void) {
    static unsigned char in[4096];
    for (unsigned i = 0; i < sizeof in; i++) in[i] = (unsigned char)"ACGT"[(i * 7 + i / 13) & 3];
    unsigned int clen = 0;
    unsigned char *c = arith_compress(in, sizeof in, &clen, 0x04);
    int on = c != NULL;
    free(c);
    return on;
}

#ifdef PRINT_SOURCE
int main(void) {
    printf("const int exec_bz2 = %d;\n", bz2_mode());
    printf("const int exec_expect_bz2 = %d;\n", EXPECT_BZ2);
    return 0;
}
#else
extern const int exec_bz2;
extern const int exec_expect_bz2;

static int check(const char *where, int expect, int on) {
    if (on == expect) return 0;
    fprintf(stderr, "FAIL: --@htscodecs//:bz2 is %s in %s, but its library has the bzip2 mode %s\n",
            expect ? "true" : "false", where, on ? "on" : "off");
    return 1;
}

int main(void) {
    int bad = check("this test's configuration", EXPECT_BZ2, bz2_mode());
    bad |= check("the exec configuration", exec_expect_bz2, exec_bz2);
    if (!bad)
        printf("flag_wiring ok: bzip2 mode %s here, %s in the exec configuration\n",
               EXPECT_BZ2 ? "on" : "off", exec_expect_bz2 ? "on" : "off");
    return bad;
}
#endif
