/*
 * Runs upstream's benchmark, bench/fullbench.c, whose main() this package compiles as
 * lz4_fullbench_main(), on a copy of its input file in TEST_TMPDIR.
 *
 * fullbench takes its input's size from stat(), _stat64 under cl.exe, and stops on a size of 0.
 * On Windows, Bazel 7 makes each file of a runfiles tree a symbolic link. Through such a link,
 * fullbench built with cl.exe opened its input but read its size as 0, and called it empty. Why is
 * unconfirmed: Microsoft documents a size of 0 for symbolic links only for _wstat, and says _stat
 * works with them. Bazel 8 and later copy the files instead, unless --windows_enable_symlinks is
 * set. The copy here is a regular file under every Bazel version and setting.
 *
 * The input is the last argument. Without TEST_TMPDIR, as under bazel run, it is used as given.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int lz4_fullbench_main(int argc, const char** argv);

/* Copies the file src to dst. Returns 0 on success. */
static int copy_file(const char* src, const char* dst)
{
    char buf[4096];
    size_t n;
    int failed = 0;
    FILE* const in = fopen(src, "rb");
    FILE* out;
    if (in == NULL) return 1;
    out = fopen(dst, "wb");
    if (out == NULL) {
        fclose(in);
        return 1;
    }
    while ((n = fread(buf, 1, sizeof(buf), in)) > 0) {
        if (fwrite(buf, 1, n, out) != n) {
            failed = 1;
            break;
        }
    }
    if (ferror(in)) failed = 1;
    fclose(in);
    if (fclose(out) != 0) failed = 1;
    return failed;
}

int main(int argc, char** argv)
{
    static const char name[] = "/fullbench_input";
    const char* const tmpdir = getenv("TEST_TMPDIR");
    const char** const args = (const char**)malloc(((size_t)argc + 1) * sizeof(*args));
    char* copy = NULL;
    int i;
    int r;

    if (args == NULL) {
        fprintf(stderr, "fullbench_copy_input: out of memory\n");
        return 1;
    }
    for (i = 0; i <= argc; i++) args[i] = argv[i];
    if (argc >= 2 && tmpdir != NULL && tmpdir[0] != '\0') {
        size_t const len = strlen(tmpdir);
        copy = (char*)malloc(len + sizeof(name));
        if (copy == NULL) {
            fprintf(stderr, "fullbench_copy_input: out of memory\n");
            free(args);
            return 1;
        }
        memcpy(copy, tmpdir, len);
        memcpy(copy + len, name, sizeof(name));
        if (copy_file(argv[argc - 1], copy) != 0) {
            fprintf(stderr, "fullbench_copy_input: cannot copy %s to %s\n", argv[argc - 1], copy);
            free(copy);
            free(args);
            return 1;
        }
        args[argc - 1] = copy;
    }
    r = lz4_fullbench_main(argc, args);
    free(copy);
    free(args);
    return r;
}
