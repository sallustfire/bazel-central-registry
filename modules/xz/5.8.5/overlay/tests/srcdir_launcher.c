/* Runs one of upstream's tests that read tests/files, as its check target does: with srcdir set
 * to the source tree's tests directory, which tuktest_file_from_srcdir() puts before each name.
 *
 *   srcdir_launcher PROGRAM
 *
 * PROGRAM is the test program's $(rlocationpath) under TEST_SRCDIR. It sits in the tests
 * directory, beside files/, so srcdir is TEST_SRCDIR and its directory. The program runs with no
 * arguments and the test exits with its status. It needs a runfiles tree (--enable_runfiles on
 * Windows). */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#include <process.h>
#else
#include <sys/wait.h>
#include <unistd.h>
#endif

int main(int argc, char **argv) {
    const char *test_srcdir = getenv("TEST_SRCDIR");
    if (argc != 2 || test_srcdir == NULL) {
        fprintf(stderr, "srcdir_launcher: usage: srcdir_launcher PROGRAM, under bazel test\n");
        return 1;
    }

    size_t len = strlen(test_srcdir) + 1 + strlen(argv[1]) + 1;
    char *program = malloc(len);
    char *srcdir = malloc(len);
    if (program == NULL || srcdir == NULL) {
        fprintf(stderr, "srcdir_launcher: out of memory\n");
        return 1;
    }
    snprintf(program, len, "%s/%s", test_srcdir, argv[1]);
    snprintf(srcdir, len, "%s/%s", test_srcdir, argv[1]);
    char *slash = strrchr(srcdir, '/');
    *slash = '\0';

#ifdef _WIN32
    if (_putenv_s("srcdir", srcdir) != 0) {
        fprintf(stderr, "srcdir_launcher: can't set srcdir\n");
        return 1;
    }
    char *child_argv[] = {program, NULL};
    fflush(NULL);
    intptr_t status = _spawnv(_P_WAIT, program, (const char *const *)child_argv);
    if (status == -1) {
        perror(program);
        return 1;
    }
    return (int)status;
#else
    if (setenv("srcdir", srcdir, 1) != 0) {
        perror("srcdir_launcher: setenv");
        return 1;
    }
    execl(program, program, (char *)NULL);
    perror(program);
    return 1;
#endif
}
