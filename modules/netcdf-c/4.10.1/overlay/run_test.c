/* Runs one of netCDF's tests, a program or a script, as `make check` runs it in an in-tree build: the files a test
 * reads are laid out under $TEST_TMPDIR at their source-tree paths, and the program runs in its own directory's copy,
 * with $srcdir set to "." and $TOPSRCDIR and $TOPBUILDDIR naming the copy's root, as automake's test harness and
 * lib_flags.am's AM_TESTS_ENVIRONMENT set them. The tests read and write their files relative to that directory.
 *
 * run_test [--before PROGRAM]... [FILE]... -- PROGRAM [ARG]...
 *   --before PROGRAM  run PROGRAM, without arguments, first in its own directory, for a test that reads its files;
 *                     several run in the order given, as the commands of a script under `set -e`
 *   FILE              a file the test reads, copied to its source-tree path; a program, such as ncdump or a script's
 *                     helper, is linked there instead, where the system has links
 * Each FILE and PROGRAM is a runfiles path, as $(rlocationpath) gives it: its first component names the repository,
 * and the rest is its path in the source tree.
 *
 * Files are found through the runfiles manifest where there is one, so this works where Bazel lays out no runfiles
 * tree (Windows, by default), and through the runfiles tree where there is no manifest. A data file a test reads is a
 * plain copy, never a runfiles symlink; a program is linked, where the system has links. A script (one of upstream's
 * .sh tests) runs as make check runs it, through the interpreter its first line names, and finds the utilities and
 * helper programs it runs where an in-tree build puts them. The scripts need the machine's sh and POSIX tools, so they
 * run under bazel run, not bazel test: there the files are laid out in a new directory under /tmp, and the runfiles
 * tree is the one beside this program. */

#if defined(_WIN32)
/* Bazel's MSVC toolchain defines it on the command line already. */
#ifndef _CRT_SECURE_NO_WARNINGS
#define _CRT_SECURE_NO_WARNINGS
#endif
#include <direct.h>
#include <windows.h>
#else
#if !defined(__APPLE__)
/* Not for Apple's headers: there _POSIX_C_SOURCE hides mkdtemp, and their default declares all used here. */
#define _POSIX_C_SOURCE 200809L
#endif
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>
#endif

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct entry {
    char *key;  /* runfiles path */
    char *path; /* the file's real path */
};

static struct entry *entries;
static size_t        n_entries;

#if defined(_MSC_VER)
__declspec(noreturn)
#elif defined(__GNUC__)
__attribute__((noreturn))
#endif
static void
die(const char *what, const char *detail)
{
    fprintf(stderr, "run_test: %s%s%s\n", what, detail ? ": " : "", detail ? detail : "");
    exit(2);
}

static char *
copy_string(const char *s, size_t n)
{
    char *r = malloc(n + 1);

    if (!r)
        die("out of memory", NULL);
    memcpy(r, s, n);
    r[n] = '\0';
    return r;
}

static char *
join(const char *a, const char *b, const char *c)
{
    size_t la = strlen(a), lb = strlen(b), lc = strlen(c);
    char  *r  = malloc(la + lb + lc + 1);

    if (!r)
        die("out of memory", NULL);
    memcpy(r, a, la);
    memcpy(r + la, b, lb);
    memcpy(r + la + lb, c, lc + 1);
    return r;
}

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

static int
read_manifest(const char *file)
{
    FILE  *f = fopen(file, "rb");
    char  *line;
    size_t cap = 0, size = 65536;

    if (!f)
        return 0;
    line = malloc(size);
    if (!line)
        die("out of memory", NULL);
    while (fgets(line, (int)size, f)) {
        size_t len     = strlen(line);
        int    escaped = 0;
        char  *key, *space;

        if (len == size - 1 && line[len - 1] != '\n')
            die("runfiles manifest line too long", file);
        while (len > 0 && (line[len - 1] == '\n' || line[len - 1] == '\r'))
            line[--len] = '\0';
        key = line;
        if (*key == ' ') {
            escaped = 1;
            key++;
        }
        space = strchr(key, ' ');
        if (!space || space[1] == '\0')
            continue; /* no real file, such as an empty __init__.py */
        if (n_entries == cap) {
            cap     = cap ? 2 * cap : 1024;
            entries = realloc(entries, cap * sizeof *entries);
            if (!entries)
                die("out of memory", NULL);
        }
        entries[n_entries].key  = copy_string(key, (size_t)(space - key));
        entries[n_entries].path = copy_string(space + 1, strlen(space + 1));
        if (escaped) {
            unescape(entries[n_entries].key);
            unescape(entries[n_entries].path);
        }
        n_entries++;
    }
    free(line);
    fclose(f);
    return 1;
}

/* The real path of the runfiles path KEY. */
static char *
resolve(const char *srcroot, const char *key)
{
    size_t i;

    if (!n_entries)
        return join(srcroot, "/", key);
    for (i = 0; i < n_entries; i++)
        if (strcmp(entries[i].key, key) == 0)
            return copy_string(entries[i].path, strlen(entries[i].path));
    die("not in the runfiles manifest", key);
}

/* The source-tree path of the runfiles path KEY: KEY without its repository. */
static const char *
tree_path(const char *key)
{
    const char *s = strchr(key, '/');

    if (!s || !s[1])
        die("not a runfiles path in a repository", key);
    return s + 1;
}

static void
make_dir(const char *dir)
{
#if defined(_WIN32)
    if (_mkdir(dir) != 0 && errno != EEXIST)
#else
    if (mkdir(dir, 0777) != 0 && errno != EEXIST)
#endif
        die("cannot create directory", dir);
}

/* Creates the directories of the relative path PATH, as `mkdir -p "$(dirname PATH)"`. */
static void
make_parents(const char *path)
{
    char *p = copy_string(path, strlen(path)), *s;

    for (s = p; *s; s++)
        if (*s == '/' && s != p) {
            *s = '\0';
            make_dir(p);
            *s = '/';
        }
    free(p);
}

static void
copy_file(const char *from, const char *to)
{
    FILE  *in = fopen(from, "rb"), *out;
    char   buf[65536];
    size_t n;

    if (!in)
        die("cannot read", from);
    out = fopen(to, "wb");
    if (!out)
        die("cannot write", to);
    while ((n = fread(buf, 1, sizeof buf, in)) > 0)
        if (fwrite(buf, 1, n, out) != n)
            die("cannot write", to);
    if (ferror(in))
        die("cannot read", from);
    fclose(in);
    if (fclose(out) != 0)
        die("cannot write", to);
}

#if defined(_WIN32)
/* Appends ARG to the command line CMD as CommandLineToArgvW and the C runtime read it back. */
static char *
append_arg(char *cmd, const char *arg)
{
    size_t      len = strlen(cmd), cap = len + 2 * strlen(arg) + 4;
    char       *r   = realloc(cmd, cap), *w;
    const char *s;
    int         quote = arg[0] == '\0' || strpbrk(arg, " \t\"") != NULL;

    if (!r)
        die("out of memory", NULL);
    w = r + len;
    if (len)
        *w++ = ' ';
    if (quote)
        *w++ = '"';
    for (s = arg; *s; s++) {
        size_t backslashes = 0;

        while (s[backslashes] == '\\')
            backslashes++;
        if (backslashes) {
            /* Backslashes are literal unless a quote follows them, the closing one included. */
            size_t k, times = (quote && s[backslashes] == '\0') || s[backslashes] == '"' ? 2 : 1;

            for (k = 0; k < backslashes * times; k++)
                *w++ = '\\';
            s += backslashes - 1;
            continue;
        }
        if (*s == '"')
            *w++ = '\\';
        *w++ = *s;
    }
    if (quote)
        *w++ = '"';
    *w = '\0';
    return r;
}
#endif

/* Runs PROGRAM with ARGV (argv[0] included, NULL-terminated) and returns its exit status, or -1 if it did not exit. */
static int
run(const char *program, char **argv)
{
    fflush(NULL);
#if defined(_WIN32)
    {
        STARTUPINFOA        si;
        PROCESS_INFORMATION pi;
        DWORD               code;
        char               *cmd = copy_string("", 0), *exe = copy_string(program, strlen(program)), *s;
        char              **a;

        for (s = exe; *s; s++)
            if (*s == '/')
                *s = '\\';
        for (a = argv; *a; a++)
            cmd = append_arg(cmd, *a);
        ZeroMemory(&si, sizeof si);
        si.cb = sizeof si;
        ZeroMemory(&pi, sizeof pi);
        if (!CreateProcessA(exe, cmd, NULL, NULL, TRUE, 0, NULL, NULL, &si, &pi)) {
            fprintf(stderr, "run_test: cannot start %s (error %lu)\n", program, (unsigned long)GetLastError());
            exit(2);
        }
        WaitForSingleObject(pi.hProcess, INFINITE);
        if (!GetExitCodeProcess(pi.hProcess, &code))
            die("cannot read the exit code of", program);
        CloseHandle(pi.hProcess);
        CloseHandle(pi.hThread);
        free(cmd);
        free(exe);
        return (int)code;
    }
#else
    {
        int   status;
        pid_t pid;

        if (access(program, X_OK) != 0)
            die("cannot run", program);
        pid = fork();
        if (pid < 0)
            die("cannot fork", strerror(errno));
        if (pid == 0) {
            /* As a shell does, execvp runs a script that has no #! line through /bin/sh. */
            execvp(program, argv);
            fprintf(stderr, "run_test: cannot run %s: %s\n", program, strerror(errno));
            _exit(127);
        }
        while (waitpid(pid, &status, 0) < 0)
            if (errno != EINTR)
                die("cannot wait for", program);
        if (WIFEXITED(status))
            return WEXITSTATUS(status);
        fprintf(stderr, "run_test: %s stopped by signal %d\n", program, WTERMSIG(status));
        return -1;
    }
#endif
}

static void
set_env(const char *name, const char *value)
{
#if defined(_WIN32)
    if (_putenv_s(name, value) != 0 || !SetEnvironmentVariableA(name, value))
#else
    if (setenv(name, value, 1) != 0)
#endif
        die("cannot set", name);
}

static void
enter(const char *dir)
{
#if defined(_WIN32)
    if (_chdir(dir) != 0)
#else
    if (chdir(dir) != 0)
#endif
        die("cannot enter", dir);
}

int
main(int argc, char **argv)
{
    const char *tmpdir  = getenv("TEST_TMPDIR");
    const char *srcroot = getenv("TEST_SRCDIR");
    const char *manifest, *rel, *slash;
    char      **before   = calloc((size_t)argc, sizeof *before);
    size_t      n_before = 0, copied = 0, b;
    char       *program, *workdir;
    int         status, i = 1, first_file;

    if (!before)
        die("out of memory", NULL);
    while (i + 1 < argc && strcmp(argv[i], "--before") == 0) {
        before[n_before++] = argv[i + 1];
        i += 2;
    }
    first_file = i;
    while (i < argc && strcmp(argv[i], "--") != 0)
        i++;
    if (i + 1 >= argc)
        die("usage: run_test [--before PROGRAM]... [FILE]... -- PROGRAM [ARG]...", NULL);
    if (!srcroot || !*srcroot)
        srcroot = getenv("RUNFILES_DIR");
    if (!srcroot || !*srcroot)
        srcroot = join(argv[0], ".runfiles", "");
    if (!tmpdir || !*tmpdir) {
#if defined(_WIN32)
        die("TEST_TMPDIR must be set, as bazel test sets it", NULL);
#else
        static char scratch[] = "/tmp/run_test.XXXXXX";

        tmpdir = mkdtemp(scratch);
        if (!tmpdir)
            die("cannot create a directory under /tmp", strerror(errno));
#endif
    }

    /* The manifest: the one Bazel names, else the one in the runfiles tree. */
    manifest = getenv("RUNFILES_MANIFEST_FILE");
    if (!manifest || !*manifest)
        manifest = join(srcroot, "/", "MANIFEST");
    if (!read_manifest(manifest))
        n_entries = 0;

    enter(tmpdir);
    for (; first_file < i; first_file++) {
        char *from = resolve(srcroot, argv[first_file]);

        rel = tree_path(argv[first_file]);
        make_parents(rel);
#if defined(_WIN32)
        copy_file(from, rel);
#else
        if (access(from, X_OK) == 0) {
            if (symlink(from, rel) != 0)
                die("cannot link", rel);
        }
        else
            copy_file(from, rel);
#endif
        copied++;
    }

    /* The program's directory in the source tree, where make check runs it. */
    rel   = tree_path(argv[i + 1]);
    slash = strrchr(rel, '/');
    if (slash) {
        workdir = copy_string(rel, (size_t)(slash - rel + 1));
        make_parents(workdir);
        enter(workdir);
    }
    else
        workdir = copy_string(".", 1);
    set_env("srcdir", ".");
    set_env("TOPSRCDIR", tmpdir);
    set_env("TOPBUILDDIR", tmpdir);

    program = resolve(srcroot, argv[i + 1]);
    /* %lu, not %zu: MinGW's msvcrt printf has no z. */
    printf("run_test: %s in %s/%s, %lu file(s) laid out there, through %s\n", program, tmpdir, workdir,
           (unsigned long)copied, n_entries ? manifest : "the runfiles tree");

    for (b = 0; b < n_before; b++) {
        char       *bargv[2];
        const char *brel = tree_path(before[b]), *bslash = strrchr(brel, '/');

        enter(tmpdir);
        if (bslash) {
            char *bdir = copy_string(brel, (size_t)(bslash - brel + 1));

            make_parents(bdir);
            enter(bdir);
            free(bdir);
        }
        bargv[0] = resolve(srcroot, before[b]);
        bargv[1] = NULL;
        status   = run(bargv[0], bargv);
        if (status != 0) {
            fprintf(stderr, "run_test: %s, run first, exited %d\n", bargv[0], status);
            return 1;
        }
    }
    enter(tmpdir);
    enter(workdir);

    argv[i + 1] = program;
    status      = run(program, argv + i + 1);
    if (status != 0)
        fprintf(stderr, "run_test: %s exited %d\n", program, status);
    return status == 0 ? 0 : (status > 0 && status < 256 ? status : 1);
}
