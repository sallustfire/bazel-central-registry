/* Checks that the samtools this build linked is the arm its flag selects: runs
 * `<argv[1]> --version` and looks for argv[2] (curses=yes or curses=no) on the first Features
 * line, which reports samtools' own configuration. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

static char output[1 << 16];

int main(int argc, char **argv) {
    if (argc != 3) {
        fprintf(stderr, "usage: flag_wiring <samtools runfiles path> curses=yes|curses=no\n");
        return 2;
    }
    const char *root = getenv("RUNFILES_DIR");
    if (!root) root = getenv("TEST_SRCDIR");
    if (!root) {
        fprintf(stderr, "flag_wiring: neither RUNFILES_DIR nor TEST_SRCDIR is set\n");
        return 2;
    }
    char path[4096];
    if (snprintf(path, sizeof path, "%s/%s", root, argv[1]) >= (int) sizeof path) {
        fprintf(stderr, "flag_wiring: path too long\n");
        return 2;
    }

    int fds[2];
    if (pipe(fds) != 0) {
        perror("flag_wiring: pipe");
        return 2;
    }
    pid_t pid = fork();
    if (pid < 0) {
        perror("flag_wiring: fork");
        return 2;
    }
    if (pid == 0) {
        dup2(fds[1], STDOUT_FILENO);
        close(fds[0]);
        close(fds[1]);
        execl(path, path, "--version", (char *) NULL);
        perror("flag_wiring: exec");
        _exit(127);
    }
    close(fds[1]);
    size_t len = 0;
    ssize_t got;
    while ((got = read(fds[0], output + len, sizeof output - 1 - len)) > 0) len += (size_t) got;
    close(fds[0]);
    output[len] = '\0';
    int status;
    if (waitpid(pid, &status, 0) != pid || !WIFEXITED(status) || WEXITSTATUS(status) != 0) {
        fprintf(stderr, "flag_wiring: %s --version failed\n", path);
        return 1;
    }

    const char *line = strstr(output, "Features:");
    if (!line) {
        fprintf(stderr, "flag_wiring: no Features line in samtools --version:\n%s", output);
        return 1;
    }
    size_t line_len = strcspn(line, "\n");
    const size_t want_len = strlen(argv[2]);
    for (const char *p = line + 1; p + want_len <= line + line_len; p++) {
        if (strncmp(p, argv[2], want_len) == 0 && p[-1] == ' ' &&
            (p[want_len] == ' ' || p[want_len] == '\n' || p[want_len] == '\0')) {
            printf("flag_wiring: %.*s\n", (int) line_len, line);
            return 0;
        }
    }
    fprintf(stderr, "flag_wiring: --@samtools//:curses selects %s, but samtools reports \"%.*s\"\n",
            argv[2], (int) line_len, line);
    return 1;
}
