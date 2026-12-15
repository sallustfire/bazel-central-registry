/* Runs one of HDF5's test programs as test/CMakeTests.cmake does, on every platform, with no shell: in a working
 * directory of its own ($TEST_TMPDIR), where the programs write their files, with its package's testfiles/ copied into
 * that directory, and with $srcdir naming it, as CTest's WORKING_DIRECTORY, HDFTEST_COPY_FILE and
 * ENVIRONMENT "srcdir=..." do (H5_get_srcdir() in h5test.c reads $srcdir).
 *
 * run_test [--will-fail] [--link PROGRAM] [--before PROGRAM] PROGRAM [ARG]...
 *   --will-fail       pass only if PROGRAM fails, as CTest's WILL_FAIL
 *   --link PROGRAM    put PROGRAM in the working directory first, for a test that runs it from there
 *   --before PROGRAM  run PROGRAM, without arguments, first in the same directory, for a test that reads its files
 * Each PROGRAM is a runfiles path, as $(rlocationpath) gives it.
 *
 * Files are found through the runfiles manifest where there is one, so this works where Bazel lays out no runfiles
 * tree (Windows, by default), and through the runfiles tree where there is no manifest (a sandboxed test on Linux or
 * macOS sees only the tree). Every file a program reads is a plain copy, never a runfiles symlink. */

#if defined(_WIN32)
/* Bazel's MSVC toolchain defines it on the command line already. */
#ifndef _CRT_SECURE_NO_WARNINGS
#define _CRT_SECURE_NO_WARNINGS
#endif
#include <direct.h>
#include <windows.h>
#else
#define _POSIX_C_SOURCE 200809L
#include <dirent.h>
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

static const char *
lookup(const char *key)
{
    size_t i;

    for (i = 0; i < n_entries; i++)
        if (strcmp(entries[i].key, key) == 0)
            return entries[i].path;
    return NULL;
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

#if !defined(_WIN32)
/* Copies the directory FROM, its subdirectories included, to the relative path TO, following symbolic links, as
 * `cp -rL FROM TO`. Returns the number of files copied. */
static size_t
copy_tree(const char *from, const char *to)
{
    DIR           *d = opendir(from);
    struct dirent *ent;
    size_t         n = 0;

    if (!d)
        die("cannot read directory", from);
    make_dir(to);
    while ((ent = readdir(d)) != NULL) {
        struct stat st;
        char       *src, *dst;

        if (strcmp(ent->d_name, ".") == 0 || strcmp(ent->d_name, "..") == 0)
            continue;
        src = join(from, "/", ent->d_name);
        dst = join(to, "/", ent->d_name);
        if (stat(src, &st) != 0)
            die("cannot read", src);
        if (S_ISDIR(st.st_mode))
            n += copy_tree(src, dst);
        else {
            copy_file(src, dst);
            n++;
        }
        free(src);
        free(dst);
    }
    closedir(d);
    return n;
}
#endif

static const char *
base_name(const char *path)
{
    const char *s = strrchr(path, '/');

#if defined(_WIN32)
    const char *b = strrchr(path, '\\');

    if (b && (!s || b > s))
        s = b;
#endif
    return s ? s + 1 : path;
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

        /* A program that cannot start fails the test even under --will-fail. */
        if (access(program, X_OK) != 0)
            die("cannot run", program);
        pid = fork();

        if (pid < 0)
            die("cannot fork", strerror(errno));
        if (pid == 0) {
            execv(program, argv);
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

int
main(int argc, char **argv)
{
    const char *tmpdir  = getenv("TEST_TMPDIR");
    const char *srcroot = getenv("TEST_SRCDIR");
    const char *manifest;
    char       *manifest_file = NULL, *program, *before = NULL, *link = NULL, *prefix, *srcdir, *slash;
    int         will_fail = 0, status, i = 1;
    size_t      copied = 0, e;

    while (i < argc) {
        if (strcmp(argv[i], "--will-fail") == 0) {
            will_fail = 1;
            i++;
        }
        else if (strcmp(argv[i], "--link") == 0 && i + 1 < argc) {
            link = argv[i + 1];
            i += 2;
        }
        else if (strcmp(argv[i], "--before") == 0 && i + 1 < argc) {
            before = argv[i + 1];
            i += 2;
        }
        else
            break;
    }
    if (i >= argc)
        die("usage: run_test [--will-fail] [--link PROGRAM] [--before PROGRAM] PROGRAM [ARG]...", NULL);
    if (!tmpdir || !srcroot)
        die("TEST_TMPDIR and TEST_SRCDIR must be set, as bazel test sets them", NULL);

    /* The manifest: the one Bazel names, else the one in the runfiles tree. */
    manifest = getenv("RUNFILES_MANIFEST_FILE");
    if (!manifest || !*manifest)
        manifest = manifest_file = join(srcroot, "/", "MANIFEST");
    if (!read_manifest(manifest))
        n_entries = 0;

    /* The program's package, as a runfiles path ending in a slash: its testfiles/ go to the working directory. */
    slash = strrchr(argv[i], '/');
    prefix = copy_string(argv[i], slash ? (size_t)(slash - argv[i] + 1) : 0);

    if (n_entries) {
        const char *p = lookup(argv[i]);

        if (!p)
            die("not in the runfiles manifest", argv[i]);
        program = copy_string(p, strlen(p));
        if (before) {
            p = lookup(before);
            if (!p)
                die("not in the runfiles manifest", before);
            before = copy_string(p, strlen(p));
        }
        if (link) {
            p = lookup(link);
            if (!p)
                die("not in the runfiles manifest", link);
            link = copy_string(p, strlen(p));
        }
    }
    else {
        program = join(srcroot, "/", argv[i]);
        if (before)
            before = join(srcroot, "/", before);
        if (link)
            link = join(srcroot, "/", link);
    }

#if defined(_WIN32)
    if (_chdir(tmpdir) != 0)
#else
    if (chdir(tmpdir) != 0)
#endif
        die("cannot enter", tmpdir);

    if (n_entries) {
        char  *files     = join(prefix, "testfiles/", "");
        size_t files_len = strlen(files);

        for (e = 0; e < n_entries; e++)
            if (strncmp(entries[e].key, files, files_len) == 0) {
                const char *rel = entries[e].key + strlen(prefix);

                make_parents(rel);
                copy_file(entries[e].path, rel);
                copied++;
            }
        free(files);
        srcdir = copy_string(tmpdir, strlen(tmpdir));
    }
    else {
#if defined(_WIN32)
        /* Bazel names a manifest for every test on Windows; without one, read the program's own package in place. */
        char *s = strrchr(program, '/');

        srcdir = copy_string(program, s ? (size_t)(s - program) : strlen(program));
#else
        char       *files = join(srcroot, "/", prefix);
        char       *from  = join(files, "testfiles", "");
        struct stat st;

        if (stat(from, &st) == 0)
            copied = copy_tree(from, "testfiles");
        free(files);
        free(from);
        srcdir = copy_string(tmpdir, strlen(tmpdir));
#endif
    }
    set_env("srcdir", srcdir);

    if (link) {
        const char *name = base_name(link);

#if defined(_WIN32)
        copy_file(link, name);
#else
        /* A symbolic link, not a copy: a program linked against shared libraries finds them from its real path. */
        if (symlink(link, name) != 0)
            die("cannot link", link);
#endif
    }

    /* %lu, not %zu: MinGW's msvcrt printf has no z. */
    printf("run_test: %s in %s, srcdir %s, %lu file(s) copied from %s, through %s\n", program, tmpdir, srcdir,
           (unsigned long)copied, prefix, n_entries ? manifest : "the runfiles tree");
    {
        static const char *const shown[] = {"HDF5_EXT_PREFIX", "HDF5_EXTFILE_PREFIX", "HDF5_VDS_PREFIX",
                                            "HDF5_PLUGIN_PRELOAD", "HDF5_ALARM_SECONDS"};
        size_t                   k;

        for (k = 0; k < sizeof shown / sizeof shown[0]; k++)
            if (getenv(shown[k]))
                printf("run_test: %s=%s\n", shown[k], getenv(shown[k]));
    }

    if (before) {
        char *bargv[2];

        bargv[0] = before;
        bargv[1] = NULL;
        status   = run(before, bargv);
        if (status != 0) {
            fprintf(stderr, "run_test: %s, run first, exited %d\n", before, status);
            return 1;
        }
    }

    argv[i] = program;
    status  = run(program, argv + i);
    if (will_fail) {
        printf("run_test: %s exited %d, and this test passes only if it fails\n", program, status);
        return status != 0 ? 0 : 1;
    }
    if (status != 0)
        fprintf(stderr, "run_test: %s exited %d\n", program, status);
    return status == 0 ? 0 : (status > 0 && status < 256 ? status : 1);
}
