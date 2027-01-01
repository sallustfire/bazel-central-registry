/* H5TEST-testlibinfo, as test/CMakeTests.cmake runs it with the GrepRunner.cmake that test/CMakeLists.txt writes: the
 * C library's file must hold "SUMMARY OF THE HDF5 CONFIGURATION", the heading of the build settings that
 * H5build_settings.c compiles into it. CMake reads the file with file (STRINGS ... REGEX); this reads its bytes.
 *
 * libinfo_test LIBRARY...
 * Each LIBRARY is a runfiles path, as $(rlocationpaths) gives it, found through the runfiles manifest where there is
 * one (on Windows, for every test) and in the runfiles tree otherwise. Every one must hold the heading. */

#if defined(_WIN32) && !defined(_CRT_SECURE_NO_WARNINGS)
/* Bazel's MSVC toolchain defines it on the command line already. */
#define _CRT_SECURE_NO_WARNINGS
#endif

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char heading[] = "SUMMARY OF THE HDF5 CONFIGURATION";

/* Undoes the escaping of a manifest line that starts with a space (Bazel 7.4 on): \s is a space, \n a newline and
 * \b a backslash. */
static void
unescape(char *s)
{
    char *w = s;

    for (; *s; s++) {
        if (s[0] == '\\' && (s[1] == 's' || s[1] == 'n' || s[1] == 'b')) {
            s++;
            *w++ = *s == 's' ? ' ' : *s == 'n' ? '\n' : '\\';
        }
        else
            *w++ = *s;
    }
    *w = '\0';
}

/* Opens the runfiles path KEY: through the manifest, else in the runfiles tree under $TEST_SRCDIR. */
static FILE *
open_runfile(const char *key)
{
    const char *manifest = getenv("RUNFILES_MANIFEST_FILE");
    const char *root     = getenv("TEST_SRCDIR");
    static char line[65536];
    FILE       *f;

    if (manifest && *manifest && (f = fopen(manifest, "rb")) != NULL) {
        while (fgets(line, (int)sizeof line, f)) {
            size_t len     = strlen(line);
            char  *k       = line, *space;
            int    escaped = 0;

            while (len > 0 && (line[len - 1] == '\n' || line[len - 1] == '\r'))
                line[--len] = '\0';
            if (*k == ' ') {
                escaped = 1;
                k++;
            }
            if (!(space = strchr(k, ' ')))
                continue;
            *space = '\0';
            if (escaped) {
                unescape(k);
                unescape(space + 1);
            }
            if (strcmp(k, key) == 0) {
                fclose(f);
                return fopen(space + 1, "rb");
            }
        }
        fclose(f);
    }
    if (!root)
        return NULL;
    snprintf(line, sizeof line, "%s/%s", root, key);
    return fopen(line, "rb");
}

/* Whether the open file F holds the heading. */
static int
holds_heading(FILE *f)
{
    const size_t n = sizeof heading - 1;
    char         buf[65536 + sizeof heading];
    size_t       kept = 0, got, i;

    while ((got = fread(buf + kept, 1, sizeof buf - kept, f)) > 0) {
        size_t have = kept + got;

        for (i = 0; i + n <= have; i++)
            if (buf[i] == heading[0] && memcmp(buf + i, heading, n) == 0)
                return 1;
        /* Keep the tail, which may hold the heading's start. */
        kept = have < n - 1 ? have : n - 1;
        memmove(buf, buf + have - kept, kept);
    }
    return 0;
}

int
main(int argc, char **argv)
{
    int failures = 0, i;

    if (argc < 2) {
        fprintf(stderr, "usage: libinfo_test LIBRARY...\n");
        return 2;
    }
    for (i = 1; i < argc; i++) {
        FILE *f = open_runfile(argv[i]);

        if (!f) {
            fprintf(stderr, "libinfo_test: cannot read %s\n", argv[i]);
            return 2;
        }
        if (holds_heading(f))
            printf("libinfo_test: %s holds \"%s\"\n", argv[i], heading);
        else {
            printf("Failed: %s does not hold \"%s\"\n", argv[i], heading);
            failures++;
        }
        fclose(f);
    }
    return failures ? 1 : 0;
}
