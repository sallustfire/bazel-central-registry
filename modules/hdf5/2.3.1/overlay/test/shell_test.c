/* Runs HDF5's four shell-script tests as test/ShellTests.cmake registers them on Linux and macOS where CMake finds no
 * PowerShell (where it finds one, it registers none of them), with no shell and no host tool: the steps of
 * test_swmr.sh.in, test_vds_swmr.sh.in, test_use_cases.sh.in and test_flush_refresh.sh.in, in their order, with their
 * arguments, their background processes and their message files, in a working directory of the test's own
 * ($TEST_TMPDIR), as CTest's WORKING_DIRECTORY.
 *
 * shell_test swmr|vds_swmr|use_cases|flush_refresh PROGRAM...
 * Each PROGRAM is a runfiles path, as $(rlocationpath) gives it, and the steps find a program by its base name.
 *
 * Where a script differs from this file, it is in what upstream's scripts only print: they copy the programs into the
 * subdirectory they work in, for libtool's .libs, and run them from the build directory all the same; they filter
 * some MPI and Lustre lines out of what use_cases' programs print; test_flush_refresh.sh takes the time from Perl when
 * CMake found it, else from date. Two checks are stricter. test_swmr.sh starts its background SWMR writers and readers
 * as `program 2>&1 | tee file &` and waits on $!, which is tee's process, so one that fails does not fail the script;
 * here each program's own exit status counts, as the script's "writer had error" and "reader had error" lines intend.
 * (Its add/remove writer runs in the foreground and is checked there too, and the other three scripts start their
 * programs without tee.) And the scripts skip, and pass, on any failure of swmr_check_compat_vfd; here only on its
 * EXIT_FAILURE, which it returns for a driver without SWMR, so that a checker that crashes, or a program that cannot
 * start, fails the test. */

/* nice() is X/Open. */
#define _XOPEN_SOURCE 700

#include <dirent.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define MESSAGE_TIMEOUT 300 /* the scripts' MESSAGE_TIMEOUT and timeout_length, in seconds */

static char      **programs;
static int         n_programs;
static const char *manifest_file;

__attribute__((noreturn)) static void
die(const char *what, const char *detail)
{
    fprintf(stderr, "shell_test: %s%s%s\n", what, detail ? ": " : "", detail ? detail : "");
    exit(2);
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

/* The real path of the runfiles path KEY: in the runfiles tree, else in the runfiles manifest. */
static char *
resolve(const char *key)
{
    char *path = join(getenv("TEST_SRCDIR"), "/", key), line[65536];
    FILE *f;

    if (access(path, X_OK) == 0)
        return path;
    free(path);
    if (!manifest_file || !(f = fopen(manifest_file, "r")))
        die("not in the runfiles tree, and no manifest", key);
    while (fgets(line, sizeof line, f)) {
        char  *k = line, *space;
        size_t len = strlen(line);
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
            return join(space + 1, "", "");
        }
    }
    fclose(f);
    die("not in the runfiles manifest", key);
}

/* The program named NAME (its base name), as $testdir/NAME and $utils_testdir/NAME in the scripts. */
static const char *
program(const char *name)
{
    int i;

    for (i = 0; i < n_programs; i++) {
        const char *slash = strrchr(programs[i], '/');

        if (strcmp(slash ? slash + 1 : programs[i], name) == 0)
            return programs[i];
    }
    die("no such program among the arguments", name);
}

/* Starts NAME with the arguments ARGS (NULL-terminated, NULL for none), at niceness NICE ("nice -n"), as `NAME ARGS &`
 * does. */
static pid_t
start(const char *name, const char *const *args, int nice_inc)
{
    const char *path = program(name);
    const char *argv[16];
    int         n = 0;
    pid_t       pid;

    argv[n++] = path;
    while (args && *args && n < 15)
        argv[n++] = *args++;
    argv[n] = NULL;
    printf("shell_test: start %s", name);
    for (n = 1; argv[n]; n++)
        printf(" %s", argv[n]);
    printf("\n");
    fflush(NULL);
    if ((pid = fork()) < 0)
        die("cannot fork", strerror(errno));
    if (pid == 0) {
        /* nice -n: a failure leaves the priority as it was, and the program runs all the same. */
        if (nice_inc && nice(nice_inc) == -1)
            errno = 0;
        execv(path, (char *const *)argv);
        fprintf(stderr, "shell_test: cannot run %s: %s\n", path, strerror(errno));
        _exit(127);
    }
    return pid;
}

/* `wait PID`: the process's exit status, or 128 plus the signal that stopped it. */
static int
finish(pid_t pid)
{
    int status;

    while (waitpid(pid, &status, 0) < 0)
        if (errno != EINTR)
            die("cannot wait", strerror(errno));
    if (WIFEXITED(status))
        return WEXITSTATUS(status);
    fprintf(stderr, "shell_test: process %ld stopped by signal %d\n", (long)pid, WTERMSIG(status));
    return 128 + WTERMSIG(status);
}

/* Runs NAME in the foreground and returns its exit status. */
static int
run(const char *name, const char *const *args)
{
    return finish(start(name, args, 0));
}

static void
pause_ms(long ms)
{
    struct timespec ts;

    ts.tv_sec  = ms / 1000;
    ts.tv_nsec = (ms % 1000) * 1000000L;
    while (nanosleep(&ts, &ts) != 0 && errno == EINTR)
        ;
}

static int
exists(const char *file)
{
    struct stat st;

    return stat(file, &st) == 0;
}

/* `[ -s FILE ]`: FILE exists and is not empty. */
static int
not_empty(const char *file)
{
    struct stat st;

    return stat(file, &st) == 0 && st.st_size > 0;
}

/* `rm -rf DIR`, for the files the programs leave. */
static void
remove_tree(const char *dir)
{
    DIR           *d = opendir(dir);
    struct dirent *ent;

    if (!d) {
        unlink(dir);
        return;
    }
    while ((ent = readdir(d)) != NULL) {
        struct stat st;
        char       *p;

        if (strcmp(ent->d_name, ".") == 0 || strcmp(ent->d_name, "..") == 0)
            continue;
        p = join(dir, "/", ent->d_name);
        if (lstat(p, &st) == 0 && S_ISDIR(st.st_mode))
            remove_tree(p);
        else
            unlink(p);
        free(p);
    }
    closedir(d);
    rmdir(dir);
}

static void
enter(const char *dir)
{
    if (mkdir(dir, 0777) != 0 && errno != EEXIST)
        die("cannot create directory", dir);
    if (chdir(dir) != 0)
        die("cannot enter", dir);
}

/* Leaves the working directory DIR and removes it, unless $HDF5_NOCLEANUP is set, as each script does on success. */
static void
leave(const char *dir)
{
    if (chdir("..") != 0)
        die("cannot leave", dir);
    if (!getenv("HDF5_NOCLEANUP"))
        remove_tree(dir);
}

/* The scripts' first step: swmr_check_compat_vfd exits with EXIT_FAILURE when $HDF5_DRIVER or $HDF5_TEST_DRIVER
 * names a file driver without SWMR, and the script then passes without testing. Returns nonzero to skip. The scripts
 * skip on any nonzero status; here only on the checker's EXIT_FAILURE, the one failure it returns, so that a checker
 * that crashes or cannot start fails the test rather than passing it untested. */
static int
skip_without_swmr(const char *what)
{
    int rc = run("swmr_check_compat_vfd", NULL);

    if (rc == 0)
        return 0;
    if (rc != EXIT_FAILURE) {
        fprintf(stderr, "shell_test: swmr_check_compat_vfd exited with status %d, not 0 or %d\n", rc, EXIT_FAILURE);
        exit(1);
    }
    printf("\nThe VFD specified by the HDF5_DRIVER or HDF5_TEST_DRIVER\nenvironment variable does not support "
           "SWMR.\n\n%s skipped\n\n",
           what);
    return 1;
}

/* ---- test_swmr.sh.in ---- */

#define WRITER_MESSAGE "SWMR_WRITER_MESSAGE"

/* WAIT_MESSAGE: waits for the writer's message file and removes it; after MESSAGE_TIMEOUT it warns and goes on. It
 * goes on as soon as the WRITER has exited without one, where the script waits out its time-out all the same, and
 * keeps the writer's exit status in *STATUS. */
static void
wait_message(const char *message, pid_t writer, int *status)
{
    time_t t0 = time(NULL);

    *status = -1;
    while (time(NULL) - t0 < MESSAGE_TIMEOUT) {
        int s;

        if (exists(message)) {
            remove(message);
            printf("%s is found\n", WRITER_MESSAGE);
            return;
        }
        if (waitpid(writer, &s, WNOHANG) == writer) {
            *status = WIFEXITED(s) ? WEXITSTATUS(s) : 128 + WTERMSIG(s);
            if (!exists(message)) {
                printf("warning: %s is not found: the writer exited (status %d) without it\n", WRITER_MESSAGE,
                       *status);
                return;
            }
        }
        pause_ms(10);
    }
    printf("warning: %s is not found after waiting %d seconds\n", WRITER_MESSAGE, MESSAGE_TIMEOUT);
}

static void
heading(const char *title)
{
    printf("\n###############################################################################\n## %s\n"
           "###############################################################################\n",
           title);
}

/* Waits for the writer's message, starts N readers, waits for the readers and then the writer (or the writer first, if
 * WRITER_FIRST), and counts the failures in *NERRORS. */
static void
readers_and_writer(pid_t writer, int n, const char *reader, const char *const *args, int writer_first,
                   int *nerrors)
{
    pid_t pids[8];
    int   i, status;

    wait_message(WRITER_MESSAGE, writer, &status);
    printf("launch %d %ss\n", n, reader);
    for (i = 0; i < n; i++)
        pids[i] = start(reader, args, 0);
    if (writer_first && (status >= 0 ? status : finish(writer)) != 0) {
        printf("writer had error\n");
        (*nerrors)++;
    }
    for (i = 0; i < n; i++)
        if (finish(pids[i]) != 0) {
            printf("reader had error\n");
            (*nerrors)++;
        }
    if (!writer_first && (status >= 0 ? status : finish(writer)) != 0) {
        printf("writer had error\n");
        (*nerrors)++;
    }
}

static int
failed(int nerrors, const char *what)
{
    if (nerrors == 0)
        return 0;
    printf("%s failed with %d errors.\n", what, nerrors);
    return 1;
}

static int
generator(const char *const *args, int *nerrors)
{
    if (run("swmr_generator", args) != 0) {
        printf("generator had error\n");
        (*nerrors)++;
    }
    return *nerrors;
}

static int
test_swmr(void)
{
    static const char *const index_types[] = {"ea", "b2"};
    const int                nreaders = 5, nrdrs_spa = 3;
    const char *const        nrecords = "200000", *const nrecs_rem = "40000", *const nrecs_spa = "20000";
    const char *const        nsecs_add = "5", *const nsecs_rem = "3", *const nsecs_addrem = "8";
    int                      nerrors = 0, i, c;

    if (skip_without_swmr("SWMR acceptance tests"))
        return 0;
    remove_tree("swmr_test");
    enter("swmr_test");
    for (i = 0; i < 2; i++)
        for (c = 0; c < 2; c++) {
            /* $compress is "" or "-c 5", then $index_type "-i ea" or "-i b2". */
            const char *ci[5], *cis[8], *ci_seed[8];
            int         k = 0;

            if (c) {
                ci[k++] = "-c";
                ci[k++] = "5";
            }
            ci[k++] = "-i";
            ci[k++] = index_types[i];
            ci[k]   = NULL;
            printf("\n*******************************************************************************\n"
                   "** Loop testing parameters: -i %s%s\n"
                   "*******************************************************************************\n\n",
                   index_types[i], c ? " -c 5" : "");

            heading("Generator test");
            {
                const char *a[8] = {"-q"}, *b[8] = {"-q", "-s"};

                memcpy(a + 1, ci, sizeof(char *) * (size_t)(k + 1));
                memcpy(b + 2, ci, sizeof(char *) * (size_t)(k + 1));
                printf("launch the swmr_generator\n");
                generator(a, &nerrors);
                printf("launch the swmr_generator with SWMR_WRITE\n");
                generator(b, &nerrors);
                memcpy(cis, b, sizeof b);     /* -q -s $compress $index_type */
                memcpy(ci_seed, a, sizeof a); /* -q $compress $index_type */
            }
            if (failed(nerrors, "SWMR tests"))
                return 1;

            heading("Use H5Fstart_swmr_write() to enable SWMR writing mode");
            remove(WRITER_MESSAGE);
            printf("launch the swmr_start_writer\n");
            {
                const char *w[8] = {"-q"}, *r[] = {"-q", nsecs_add, NULL};
                pid_t       writer;

                memcpy(w + 1, ci, sizeof(char *) * (size_t)k);
                w[1 + k] = nrecords;
                w[2 + k] = NULL;
                writer   = start("swmr_start_write", w, 0);
                readers_and_writer(writer, nreaders, "swmr_reader", r, 0, &nerrors);
            }
            if (failed(nerrors, "SWMR tests"))
                return 1;

            heading("Writer test - test expanding the dataset");
            printf("launch the swmr_generator\n");
            generator(cis, &nerrors);
            remove(WRITER_MESSAGE);
            printf("launch the swmr_writer\n");
            {
                const char *w[] = {"-q", "-o", nrecords, NULL}, *r[] = {"-q", nsecs_add, NULL};
                pid_t       writer = start("swmr_writer", w, 0);

                readers_and_writer(writer, nreaders, "swmr_reader", r, 0, &nerrors);
            }
            if (failed(nerrors, "SWMR tests"))
                return 1;

            heading("Remove test - test shrinking the dataset");
            remove(WRITER_MESSAGE);
            printf("launch the swmr_remove_writer\n");
            {
                const char *w[] = {"-q", "-o", nrecs_rem, NULL}, *r[] = {"-q", nsecs_rem, NULL};
                pid_t       writer = start("swmr_remove_writer", w, 0);

                readers_and_writer(writer, nreaders, "swmr_remove_reader", r, 0, &nerrors);
            }
            if (failed(nerrors, "SWMR tests"))
                return 1;

            heading("Add/remove test - randomly grow or shrink the dataset");
            printf("launch the swmr_generator\n");
            generator(ci_seed, &nerrors);
            printf("launch the swmr_writer\n");
            {
                const char *w[] = {"-q", nrecords, NULL};

                if (run("swmr_writer", w) != 0) {
                    printf("writer had error\n");
                    nerrors++;
                }
            }
            remove(WRITER_MESSAGE);
            printf("launch the swmr_addrem_writer\n");
            {
                const char *w[] = {"-q", nrecords, NULL}, *r[] = {"-q", nsecs_addrem, NULL};
                pid_t       writer = start("swmr_addrem_writer", w, 0);

                readers_and_writer(writer, nreaders, "swmr_remove_reader", r, 0, &nerrors);
            }
            if (failed(nerrors, "SWMR tests"))
                return 1;

            heading("Sparse writer test - test writing to random locations in the dataset");
            printf("launch the swmr_generator\n");
            generator(ci_seed, &nerrors);
            remove(WRITER_MESSAGE);
            printf("launch the swmr_sparse_writer\n");
            {
                const char *w[] = {"-q", nrecs_spa, NULL}, *r[] = {"-q", nrecs_spa, NULL};
                pid_t       writer = start("swmr_sparse_writer", w, 20);

                readers_and_writer(writer, nrdrs_spa, "swmr_sparse_reader", r, 1, &nerrors);
            }
            if (failed(nerrors, "SWMR tests"))
                return 1;
        }
    leave("swmr_test");
    printf("SWMR tests passed.\n");
    return 0;
}

/* ---- test_vds_swmr.sh.in ---- */

static int
test_vds_swmr(void)
{
    const int nwriters = 6, nreaders = 5;
    pid_t     writers[6], readers[5];
    int       nerrors = 0, n;

    if (skip_without_swmr("SWMR acceptance tests"))
        return 0;
    enter("vds_swmr_test");
    heading("Basic VDS SWMR test - writing to a tiled plane");
    printf("launch the generator\n");
    if (run("vds_swmr_gen", NULL) != 0) {
        printf("generator had error\n");
        nerrors++;
    }
    if (failed(nerrors, "VDS SWMR tests"))
        return 1;
    printf("launch the %d SWMR VDS writers (1 per source)\n", nwriters);
    for (n = 0; n < nwriters; n++) {
        char        arg[16];
        const char *a[] = {arg, NULL};

        snprintf(arg, sizeof arg, "%d", n);
        writers[n] = start("vds_swmr_writer", a, 0);
    }
    pause_ms(3000);
    printf("launch %d SWMR readers\n", nreaders);
    for (n = 0; n < nreaders; n++)
        readers[n] = start("vds_swmr_reader", NULL, 0);
    for (n = 0; n < nwriters; n++)
        if (finish(writers[n]) != 0) {
            printf("writer had error\n");
            nerrors++;
        }
    for (n = 0; n < nreaders; n++)
        if (finish(readers[n]) != 0) {
            printf("reader had error\n");
            nerrors++;
        }
    if (failed(nerrors, "VDS SWMR tests"))
        return 1;
    leave("vds_swmr_test");
    printf("VDS SWMR tests passed.\n");
    return 0;
}

/* ---- test_use_cases.sh.in ---- */

/* TOOLTEST: runs PROGRAM with ARGS and counts a nonzero exit in *NERRORS. */
static void
tooltest(const char *name, const char *const *args, int *nerrors)
{
    const char *const *a;

    printf("Testing %s", name);
    for (a = args; a && *a; a++)
        printf(" %s", *a);
    printf("\n");
    if (run(name, args) == 0)
        printf("  PASSED\n");
    else {
        printf(" *FAILED*\n");
        (*nerrors)++;
    }
}

static int
test_use_cases(void)
{
    static const char *const usecases_programs[] = {"use_append_chunk", "use_append_mchunks"};
    int                      nerrors = 0, exit_value = 0, p;

    if (skip_without_swmr("SWMR use case tests"))
        return 0;
    enter("usecases_test");
    {
        const char *const p0[] = {NULL}, *const p1[] = {"-y", "3", NULL}, *const p2[] = {"-n", "3000", NULL},
                          *const p3[] = {"-n", "5000", NULL};

        tooltest("use_disable_mdc_flushes", p0, &nerrors);
        tooltest("use_disable_mdc_flushes", p1, &nerrors);
        tooltest("use_disable_mdc_flushes", p2, &nerrors);
        tooltest("use_disable_mdc_flushes", p3, &nerrors);
    }
    {
        const char *const p0[] = {NULL}, *const p1[] = {"-b", "1000", NULL}, *const p2[] = {"-p", "3000", NULL},
                          *const p3[] = {"-n", "2000", NULL}, *const p4[] = {"-l", "w", NULL},
                          *const p5[] = {"-l", "r", NULL};

        tooltest("twriteorder", p0, &nerrors);
        tooltest("twriteorder", p1, &nerrors);
        tooltest("twriteorder", p2, &nerrors);
        tooltest("twriteorder", p3, &nerrors);
        tooltest("twriteorder", p4, &nerrors);
        tooltest("twriteorder", p5, &nerrors);
    }
    if (nerrors == 0)
        printf("twriteorder test passed.\n");
    else {
        printf("twriteorder test failed with %d errors.\n", nerrors);
        exit_value = 1;
        nerrors    = 0;
    }
    for (p = 0; p < 2; p++) {
        const char *name = usecases_programs[p];
        char        tmpfile[4096], h5[256];
        const char *const p0[] = {NULL}, *const p1[] = {"-z", "256", NULL}, *const p2[] = {"-f", tmpfile, NULL},
                          *const p3[] = {"-l", "w", NULL}, *const p4[] = {"-l", "r", NULL},
                          *const p5[] = {"-z", "256", "-y", "5", NULL};

        /* The script's /tmp/datatfile.$$, in the test's own temporary directory. */
        snprintf(tmpfile, sizeof tmpfile, "%s/datatfile.%ld", getenv("TEST_TMPDIR"), (long)getpid());
        tooltest(name, p0, &nerrors);
        tooltest(name, p1, &nerrors);
        tooltest(name, p2, &nerrors);
        remove(tmpfile);
        tooltest(name, p3, &nerrors);
        tooltest(name, p4, &nerrors);
        tooltest(name, p5, &nerrors);
        if (!getenv("HDF5_NOCLEANUP")) {
            snprintf(h5, sizeof h5, "%s.h5", name);
            remove(h5);
        }
    }
    if (chdir("..") != 0)
        die("cannot leave", "usecases_test");
    if (nerrors == 0) {
        printf("All Use Case tests passed.\n");
        if (!getenv("HDF5_NOCLEANUP"))
            remove_tree("usecases_test");
    }
    else {
        printf("Use Case tests failed with %d errors.\n", nerrors);
        exit_value = 1;
    }
    return exit_value;
}

/* ---- test_flush_refresh.sh.in ---- */

#define START_SIGNAL "flushrefresh_VERIFICATION_START"
#define END_SIGNAL   "flushrefresh_VERIFICATION_DONE"

static pid_t main_pid;         /* the flushrefresh that runs the test */
static int   main_status = -1; /* its exit status, once it has exited */

/* Waits for flushrefresh's start signal, then reads its first and last lines (`head -1`, `tail -1`) and removes it.
 * Returns nonzero on a time-out, as the script's loop, or as soon as the main flushrefresh has exited without sending
 * one, where the script waits out its time-out all the same. */
static int
read_start_signal(char *param1, char *param2, size_t size)
{
    time_t before = time(NULL);
    FILE  *f;
    char   line[4096];

    while (!not_empty(START_SIGNAL)) {
        int status;

        if (time(NULL) - before > MESSAGE_TIMEOUT)
            return 1;
        if (main_status < 0 && waitpid(main_pid, &status, WNOHANG) == main_pid)
            main_status = WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
        if (main_status >= 0 && !not_empty(START_SIGNAL)) {
            printf("flushrefresh exited (status %d) without a signal for the script.\n", main_status);
            return 1;
        }
        pause_ms(10);
    }
    if (!(f = fopen(START_SIGNAL, "r")))
        die("cannot read", START_SIGNAL);
    param1[0] = param2[0] = '\0';
    while (fgets(line, sizeof line, f)) {
        line[strcspn(line, "\r\n")] = '\0';
        if (!param1[0])
            snprintf(param1, size, "%s", line);
        snprintf(param2, size, "%s", line);
    }
    fclose(f);
    remove(START_SIGNAL);
    return 0;
}

/* echo TEXT > $endsignal, written whole before flushrefresh can open it. */
static void
send_end_signal(const char *text)
{
    FILE *f = fopen(END_SIGNAL ".tmp", "w");

    if (!f || fprintf(f, "%s\n", text) < 0 || fclose(f) != 0 || rename(END_SIGNAL ".tmp", END_SIGNAL) != 0)
        die("cannot write", END_SIGNAL);
}

static int
test_flush_refresh(void)
{
    char param1[4096], param2[4096];
    int  nerrors = 0, timedout = 0, verification_done = 0;

    if (skip_without_swmr("flush/refresh tests"))
        return 0;
    enter("flushrefresh_test");
    remove("flushrefresh.h5");
    main_pid = start("flushrefresh", NULL, 0);
    while (verification_done != 1) {
        if (read_start_signal(param1, param2, sizeof param1)) {
            nerrors++;
            timedout = 1;
            printf("timed out waiting for signal from test program (flush).\n");
            break;
        }
        if (strcmp(param1, "VERIFICATION_DONE") == 0) {
            verification_done = 1;
            send_end_signal("all flush verification complete");
        }
        else {
            const char *a[] = {param1, param2, NULL};

            if (run("flushrefresh", a) != 0)
                nerrors++;
            send_end_signal("verification flush process done");
        }
    }
    if (!timedout)
        while (verification_done != 2) {
            if (read_start_signal(param1, param2, sizeof param1)) {
                nerrors++;
                printf("timed out waiting for signal from test program (refresh).\n");
                break;
            }
            if (strcmp(param1, "VERIFICATION_DONE") == 0) {
                verification_done = 2;
                send_end_signal("all refresh verification complete");
            }
            else {
                const char *a[] = {param1, NULL};

                if (run("flushrefresh", a) != 0)
                    nerrors++;
                send_end_signal("refresh verifiction process done");
            }
        }
    if ((main_status >= 0 ? main_status : finish(main_pid)) != 0) {
        printf("flushrefresh had error\n");
        nerrors++;
    }
    if (nerrors == 0) {
        printf("flush/refresh objects tests passed.\n");
        leave("flushrefresh_test");
        return 0;
    }
    printf("flush/refresh objects tests failed with %d errors.\n", nerrors);
    return 1;
}

int
main(int argc, char **argv)
{
    const char *tmpdir = getenv("TEST_TMPDIR");
    int         i;

    if (argc < 3)
        die("usage: shell_test swmr|vds_swmr|use_cases|flush_refresh PROGRAM...", NULL);
    if (!tmpdir || !getenv("TEST_SRCDIR"))
        die("TEST_TMPDIR and TEST_SRCDIR must be set, as bazel test sets them", NULL);
    manifest_file = getenv("RUNFILES_MANIFEST_FILE");
    if (!manifest_file || !*manifest_file)
        manifest_file = join(getenv("TEST_SRCDIR"), "/", "MANIFEST");
    n_programs = argc - 2;
    programs   = malloc(sizeof(char *) * (size_t)n_programs);
    if (!programs)
        die("out of memory", NULL);
    for (i = 0; i < n_programs; i++) {
        programs[i] = resolve(argv[i + 2]);
        if (access(programs[i], X_OK) != 0)
            die("cannot run", programs[i]);
    }
    if (chdir(tmpdir) != 0)
        die("cannot enter", tmpdir);
    setvbuf(stdout, NULL, _IOLBF, 0);
    if (strcmp(argv[1], "swmr") == 0)
        return test_swmr();
    if (strcmp(argv[1], "vds_swmr") == 0)
        return test_vds_swmr();
    if (strcmp(argv[1], "use_cases") == 0)
        return test_use_cases();
    if (strcmp(argv[1], "flush_refresh") == 0)
        return test_flush_refresh();
    die("no such test", argv[1]);
}
