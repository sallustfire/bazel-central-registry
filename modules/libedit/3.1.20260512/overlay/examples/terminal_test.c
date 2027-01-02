#define _GNU_SOURCE

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>

/* Replaces each ^X in text with the control character it names. */
static char *unescape(char *text) {
  char *out = text;
  for (const char *in = text; *in != '\0'; ++in) {
    *out++ = *in == '^' ? *++in & 0x1f : *in;
  }
  *out = '\0';
  return text;
}

static int fail(const char *what) {
  perror(what);
  return 1;
}

int main(int argc, char **argv) {
  char program[4096];
  const char *runfiles = getenv("TEST_SRCDIR");
  const char *home = getenv("TEST_TMPDIR");
  if (argc < 2 || runfiles == NULL || home == NULL) {
    fprintf(stderr, "usage: bazel test, with a program and its dialogue as args\n");
    return 1;
  }
  snprintf(program, sizeof(program), "%s/%s", runfiles, argv[1]);

  /* No ~/.editrc, and the same output whatever terminal descriptions the machine has. */
  setenv("HOME", home, 1);
  setenv("TERM", "dumb", 1);
  unsetenv("EDITRC");

  int terminal = posix_openpt(O_RDWR | O_NOCTTY);
  if (terminal < 0 || grantpt(terminal) != 0 || unlockpt(terminal) != 0) {
    return fail("posix_openpt");
  }

  /* Ends the test, and with it the terminal, if the program stops answering. */
  alarm(30);
  pid_t child = fork();
  if (child < 0) {
    return fail("fork");
  }
  if (child == 0) {
    setsid();
    int tty = open(ptsname(terminal), O_RDWR);
    if (tty < 0 || dup2(tty, 0) < 0 || dup2(tty, 1) < 0 || dup2(tty, 2) < 0) {
      _exit(fail("ptsname"));
    }
    close(terminal);
    execl(program, program, (char *)NULL);
    _exit(fail(program));
  }

  static char output[1 << 16];
  size_t length = 0;
  size_t seen = 0;
  for (int i = 2; i + 1 < argc; i += 2) {
    const char *expected = unescape(argv[i]);
    const char *found;
    while ((found = strstr(output + seen, expected)) == NULL) {
      ssize_t n = read(terminal, output + length, sizeof(output) - 1 - length);
      if (n <= 0) {
        fprintf(stderr, "never printed: %s\nafter: %s\n", expected, output + seen);
        return 1;
      }
      length += (size_t)n;
      fprintf(stderr, "%.*s", (int)n, output + length - n);
    }
    seen = (size_t)(found - output) + strlen(expected);

    const char *keys = unescape(argv[i + 1]);
    if (*keys == '\0') {
      continue;
    }
    /* libedit prints its prompt before it takes over line editing from the terminal. */
    struct termios mode;
    while (tcgetattr(terminal, &mode) == 0 && (mode.c_lflag & ICANON) != 0) {
      usleep(1000);
    }
    if (write(terminal, keys, strlen(keys)) < 0) {
      return fail("write");
    }
  }

  /* Drain what is left, so that the program's exit never waits on a full terminal. */
  while (read(terminal, output, sizeof(output)) > 0) {
  }
  int status;
  if (waitpid(child, &status, 0) != child) {
    return fail("waitpid");
  }
  if (status != 0) {
    fprintf(stderr, "%s ended with wait status %d\n", program, status);
    return 1;
  }
  return 0;
}
