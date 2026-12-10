/* cmp FILE1 FILE2, as upstream's test scripts call it: exits 0 when the two files hold the same
 * bytes, 1 when they differ, and 2 when one can't be read, as POSIX cmp does without options.
 * upstream_driver.sh puts it first on PATH for the scripts on every platform, as a Windows shell
 * may have no cmp: MSYS2's /usr/bin has one only with its diffutils package. */
#include <stdio.h>

int main(int argc, char **argv) {
    if (argc != 3) {
        fputs("usage: cmp FILE1 FILE2\n", stderr);
        return 2;
    }
    /* Binary mode: in text mode Microsoft's C runtime reads CRLF as LF and stops at a ^Z. */
    FILE *f1 = fopen(argv[1], "rb");
    if (!f1) {
        fprintf(stderr, "cmp: cannot open %s\n", argv[1]);
        return 2;
    }
    FILE *f2 = fopen(argv[2], "rb");
    if (!f2) {
        fprintf(stderr, "cmp: cannot open %s\n", argv[2]);
        fclose(f1);
        return 2;
    }

    unsigned long byte = 1, line = 1;
    int c1, c2;
    for (;;) {
        c1 = getc(f1);
        c2 = getc(f2);
        if (c1 != c2 || c1 == EOF) break;
        if (c1 == '\n') line++;
        byte++;
    }

    int status;
    if (ferror(f1) || ferror(f2)) {
        fprintf(stderr, "cmp: error reading %s\n", ferror(f1) ? argv[1] : argv[2]);
        status = 2;
    } else if (c1 == c2) {
        status = 0;
    } else if (c1 == EOF || c2 == EOF) {
        fprintf(stderr, "cmp: EOF on %s after byte %lu\n", c1 == EOF ? argv[1] : argv[2],
                byte - 1);
        status = 1;
    } else {
        printf("%s %s differ: byte %lu, line %lu\n", argv[1], argv[2], byte, line);
        status = 1;
    }
    fclose(f1);
    fclose(f2);
    return status;
}
