/* Runs one of upstream's unit tests as its Makefile's check target does: from the source root, with
 * the program's own arguments, writing temporaries in its working directory or under test/.
 * Runfiles are read-only, and from a consumer they are rooted at the consumer's workspace, so
 * TEST_TMPDIR stands in for the source root.
 *
 *   staging_launcher PROGRAM [DIR]... -- [ARG]...
 *
 * PROGRAM is a $(rlocationpath) under TEST_SRCDIR. Each DIR, a relative path that an ARG writes
 * into, is created under TEST_TMPDIR; then PROGRAM replaces this process there, with the ARGs.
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

static void make_dirs(char *path) {
    for (char *slash = strchr(path, '/');; slash = strchr(slash + 1, '/')) {
        if (slash != NULL) *slash = '\0';
        if (make_dir(path) != 0 && errno != EEXIST) fail("can't create directory", path);
        if (slash == NULL) return;
        *slash = '/';
    }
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
        fprintf(stderr, "usage: %s PROGRAM [DIR]... -- [ARG]...\n", argv[0]);
        return 1;
    }
    if (srcdir == NULL || tmpdir == NULL) {
        fprintf(stderr, "staging_launcher: TEST_SRCDIR and TEST_TMPDIR must be set (bazel test sets both)\n");
        return 1;
    }
    char *program = runfile(srcdir, argv[1]);
    if (chdir(tmpdir) != 0) fail("can't change into", tmpdir);
    for (; i < argc && strcmp(argv[i], "--") != 0; i++) make_dirs(argv[i]);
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
