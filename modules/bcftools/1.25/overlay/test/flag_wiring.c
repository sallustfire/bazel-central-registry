/* Checks that the bcftools this build linked is the arm its flag selects. With the plugins, the
 * usage text has a plugin command and a Plugins section, and `bcftools plugin -l` runs and finds
 * no plugin in an empty folder; without them, neither is in the usage and `plugin` is an
 * unrecognised command. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

static char output[1 << 16];

/* Runs the program with up to two arguments and returns its stdout and stderr, or NULL if it
 * didn't exit normally. */
static const char *run(const char *path, const char *arg1, const char *arg2) {
    int fds[2];
    if (pipe(fds) != 0) {
        perror("flag_wiring: pipe");
        exit(2);
    }
    pid_t pid = fork();
    if (pid < 0) {
        perror("flag_wiring: fork");
        exit(2);
    }
    if (pid == 0) {
        dup2(fds[1], STDOUT_FILENO);
        dup2(fds[1], STDERR_FILENO);
        close(fds[0]);
        close(fds[1]);
        execl(path, path, arg1, arg2, (char *) NULL);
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
    if (waitpid(pid, &status, 0) != pid || !WIFEXITED(status) || WEXITSTATUS(status) == 127) {
        fprintf(stderr, "flag_wiring: %s %s%s%s did not run to an exit:\n%s", path, arg1 ? arg1 : "",
                arg2 ? " " : "", arg2 ? arg2 : "", output);
        return NULL;
    }
    return output;
}

int main(int argc, char **argv) {
    if (argc != 3 || (strcmp(argv[2], "true") != 0 && strcmp(argv[2], "false") != 0)) {
        fprintf(stderr, "usage: flag_wiring <bcftools runfiles path> true|false\n");
        return 2;
    }
    const int plugins = strcmp(argv[2], "true") == 0;
    const char *root = getenv("RUNFILES_DIR");
    if (!root) root = getenv("TEST_SRCDIR");
    const char *tmp = getenv("TEST_TMPDIR");
    if (!root || !tmp) {
        fprintf(stderr, "flag_wiring: needs TEST_SRCDIR (or RUNFILES_DIR) and TEST_TMPDIR\n");
        return 2;
    }
    char path[4096], empty[4096];
    if (snprintf(path, sizeof path, "%s/%s", root, argv[1]) >= (int) sizeof path ||
        snprintf(empty, sizeof empty, "%s/no-plugins", tmp) >= (int) sizeof empty) {
        fprintf(stderr, "flag_wiring: path too long\n");
        return 2;
    }
    /* The usage counts the plugins it finds; an empty folder keeps the host's out of the run. */
    if (mkdir(empty, 0755) != 0 || setenv("BCFTOOLS_PLUGINS", empty, 1) != 0) {
        perror("flag_wiring: no-plugins folder");
        return 2;
    }

    const char *usage = run(path, NULL, NULL);
    if (!usage) return 1;
    const int has_command = strstr(usage, "\n    plugin ") != NULL;
    const int has_section = strstr(usage, "\n -- Plugins") != NULL;
    if (has_command != plugins || has_section != plugins) {
        fprintf(stderr,
                "flag_wiring: --@bcftools//:bcftools-plugins is %s, but the usage text %s the plugin "
                "command and %s the Plugins section:\n%s",
                argv[2], has_command ? "lists" : "lacks", has_section ? "has" : "lacks", usage);
        return 1;
    }

    const char *list = run(path, "plugin", "-l");
    if (!list) return 1;
    const char *want = plugins ? "No functional bcftools plugins were found"
                               : "unrecognized command 'plugin'";
    if (!strstr(list, want)) {
        fprintf(stderr,
                "flag_wiring: --@bcftools//:bcftools-plugins is %s, so `bcftools plugin -l` with an "
                "empty BCFTOOLS_PLUGINS folder should print \"%s\", but printed:\n%s",
                argv[2], want, list);
        return 1;
    }
    printf("flag_wiring: --@bcftools//:bcftools-plugins=%s matches the program's usage and plugin "
           "command\n",
           argv[2]);
    return 0;
}
