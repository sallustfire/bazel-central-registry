/* Runs one of upstream's test programs as its Makefile's check target does: from the source root,
 * with the program's own arguments, reading test/... paths and writing temporaries beside them.
 * Runfiles are read-only, and from a consumer they are rooted at the consumer's workspace, so the
 * inputs are copied into TEST_TMPDIR, which stands in for the source root.
 *
 *   staging_launcher PROGRAM [FILE AS]... -- [ARG]...
 *
 * PROGRAM and each FILE are $(rlocationpath)s under TEST_SRCDIR. Each FILE is copied to the
 * relative path AS under TEST_TMPDIR; then PROGRAM replaces this process there, with the ARGs.
 * On Windows, which has no exec that keeps the process, PROGRAM runs as a child and its exit
 * status is this program's. */
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#ifdef _WIN32
#include <direct.h>
#include <process.h>
#define make_dir(path) _mkdir(path)
#else
#define make_dir(path) mkdir(path, 0777)
#endif

static void fail(const char *what, const char *path) {
    fprintf(stderr, "staging_launcher: %s %s: %s\n", what, path, strerror(errno));
    exit(1);
}

static char *runfile(const char *srcdir, const char *rlocationpath) {
    size_t len = strlen(srcdir) + 1 + strlen(rlocationpath) + 1;
    char *path = malloc(len);
    if (path == NULL) fail("can't allocate a path for", rlocationpath);
    snprintf(path, len, "%s/%s", srcdir, rlocationpath);
    return path;
}

static void make_parents(char *path) {
    for (char *slash = strchr(path, '/'); slash != NULL; slash = strchr(slash + 1, '/')) {
        *slash = '\0';
        if (make_dir(path) != 0 && errno != EEXIST) fail("can't create directory", path);
        *slash = '/';
    }
}

static void copy(const char *from, char *to) {
    char buffer[65536];
    size_t got;
    FILE *in = fopen(from, "rb");
    if (in == NULL) fail("can't read", from);
    make_parents(to);
    FILE *out = fopen(to, "wb");
    if (out == NULL) fail("can't write", to);
    while ((got = fread(buffer, 1, sizeof(buffer), in)) > 0)
        if (fwrite(buffer, 1, got, out) != got) fail("can't write", to);
    if (ferror(in)) fail("can't read", from);
    if (fclose(out) != 0) fail("can't write", to);
    fclose(in);
}

#ifdef _WIN32
/* _spawnv joins its arguments with spaces, so each is quoted as the C runtime's parser expects:
 * backslashes double only before a quote, and a quote is escaped. */
static char *quote(const char *arg) {
    if (*arg != '\0' && strpbrk(arg, " \t\"") == NULL) return (char *)arg;
    char *out = malloc(2 * strlen(arg) + 3), *o = out;
    if (out == NULL) fail("can't allocate an argument for", arg);
    *o++ = '"';
    for (const char *a = arg;; a++) {
        size_t slashes = 0;
        while (*a == '\\') slashes++, a++;
        if (*a == '\0' || *a == '"') slashes *= 2;
        while (slashes--) *o++ = '\\';
        if (*a == '\0') break;
        if (*a == '"') *o++ = '\\';
        *o++ = *a;
    }
    *o++ = '"';
    *o = '\0';
    return out;
}
#endif

int main(int argc, char **argv) {
    const char *srcdir = getenv("TEST_SRCDIR");
    const char *tmpdir = getenv("TEST_TMPDIR");
    int i = 2;

    if (argc < 3) {
        fprintf(stderr, "usage: %s PROGRAM [FILE AS]... -- [ARG]...\n", argv[0]);
        return 1;
    }
    if (srcdir == NULL || tmpdir == NULL) {
        fprintf(stderr, "staging_launcher: TEST_SRCDIR and TEST_TMPDIR must be set (bazel test sets both)\n");
        return 1;
    }
    char *program = runfile(srcdir, argv[1]);
    if (chdir(tmpdir) != 0) fail("can't change into", tmpdir);
    for (; i < argc && strcmp(argv[i], "--") != 0; i += 2) {
        if (i + 1 >= argc) {
            fprintf(stderr, "staging_launcher: %s has no AS path\n", argv[i]);
            return 1;
        }
        copy(runfile(srcdir, argv[i]), argv[i + 1]);
    }
    if (i >= argc) {
        fprintf(stderr, "staging_launcher: no -- before the program's arguments\n");
        return 1;
    }
    argv[i] = program;
#ifdef _WIN32
    for (int j = i; j < argc; j++) argv[j] = quote(argv[j]);
    fflush(NULL);
    intptr_t status = _spawnv(_P_WAIT, program, (const char *const *)&argv[i]);
    if (status == -1) fail("can't run", program);
    return (int)status;
#else
    execv(program, &argv[i]);
    fail("can't run", program);
    return 1;
#endif
}
