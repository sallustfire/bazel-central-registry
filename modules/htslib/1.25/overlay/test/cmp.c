/* cmp [-s] FILE1 FILE2, as upstream's test scripts call it: exits 0 when the two files hold the
 * same bytes, 1 when they differ, and 2 when one can't be read, as POSIX cmp does; -s prints
 * nothing. upstream_driver.sh puts it first on PATH for the scripts on every platform, as a
 * Windows shell may have no cmp: MSYS2's /usr/bin has one only with its diffutils package. It is
 * diff there too, for test.pl, which in one case reads only diff's exit status (0 for the same
 * files, as here) and otherwise prints diff's output only to show a failure. */
#include <stdio.h>
#include <string.h>

int main(int argc, char **argv) {
    int silent = 0;
    if (argc == 4 && strcmp(argv[1], "-s") == 0) {
        silent = 1;
        argv++;
        argc--;
    }
    if (argc != 3) {
        fputs("usage: cmp [-s] FILE1 FILE2\n", stderr);
        return 2;
    }
    /* Binary mode: in text mode Microsoft's C runtime reads CRLF as LF and stops at a ^Z. */
    FILE *f1 = fopen(argv[1], "rb");
    if (!f1) {
        if (!silent) fprintf(stderr, "cmp: cannot open %s\n", argv[1]);
        return 2;
    }
    FILE *f2 = fopen(argv[2], "rb");
    if (!f2) {
        if (!silent) fprintf(stderr, "cmp: cannot open %s\n", argv[2]);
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
        if (!silent) fprintf(stderr, "cmp: error reading %s\n", ferror(f1) ? argv[1] : argv[2]);
        status = 2;
    } else if (c1 == c2) {
        status = 0;
    } else if (c1 == EOF || c2 == EOF) {
        if (!silent)
            fprintf(stderr, "cmp: EOF on %s after byte %lu\n", c1 == EOF ? argv[1] : argv[2],
                    byte - 1);
        status = 1;
    } else {
        if (!silent) printf("%s %s differ: byte %lu, line %lu\n", argv[1], argv[2], byte, line);
        status = 1;
    }
    fclose(f1);
    fclose(f2);
    return status;
}
