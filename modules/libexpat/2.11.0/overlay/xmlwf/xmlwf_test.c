/* Runs xmlwf, named by its runfiles path in argv[1], on documents written to TEST_TMPDIR: a
   well-formed one must exit 0 and, with -d, be written out in xmlwf's canonical form; a malformed
   one must exit 2. Where symbolic links exist, -d must refuse to write through one that stands at
   the output path (exit 3) and leave its target alone: CVE-2026-128241, fixed in 2.11.0. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if defined(_WIN32)
#  include <direct.h>
#  include <process.h>
#else
#  include <sys/stat.h>
#  include <sys/types.h>
#  include <sys/wait.h>
#  include <unistd.h>
#endif

static char xmlwf[4096];
static int failures;

/* The runfiles manifest where there is one (as on Windows), else the runfiles tree. */
static int locate(const char *rlocation) {
  const char *manifest = getenv("RUNFILES_MANIFEST_FILE");
  const char *dir = getenv("TEST_SRCDIR");
  const size_t len = strlen(rlocation);
  char line[8192];
  FILE *f = manifest && *manifest ? fopen(manifest, "r") : NULL;
  if (f) {
    while (fgets(line, sizeof(line), f)) {
      if (strncmp(line, rlocation, len) == 0 && line[len] == ' ') {
        line[strcspn(line, "\r\n")] = '\0';
        snprintf(xmlwf, sizeof(xmlwf), "%s", line + len + 1);
        fclose(f);
        return 1;
      }
    }
    fclose(f);
  }
  if (dir && *dir) {
    snprintf(xmlwf, sizeof(xmlwf), "%s/%s", dir, rlocation);
    return 1;
  }
  return 0;
}

static int run(const char *a1, const char *a2, const char *a3) {
  const char *argv[] = {xmlwf, a1, a2, a3, NULL};
  fflush(stdout);
#if defined(_WIN32)
  return (int)_spawnv(_P_WAIT, xmlwf, argv);
#else
  int status;
  const pid_t pid = fork();
  if (pid == 0) {
    execv(xmlwf, (char *const *)argv);
    _exit(127);
  }
  if (pid < 0 || waitpid(pid, &status, 0) != pid || ! WIFEXITED(status))
    return -1;
  return WEXITSTATUS(status);
#endif
}

static void write_file(const char *path, const char *text) {
  FILE *f = fopen(path, "wb");
  if (! f || fputs(text, f) < 0 || fclose(f) != 0) {
    printf("FAIL: cannot write %s\n", path);
    exit(1);
  }
}

static void expect_file(const char *path, const char *text) {
  char got[256] = "";
  size_t n = 0;
  FILE *f = fopen(path, "rb");
  if (f) {
    n = fread(got, 1, sizeof(got) - 1, f);
    got[n] = '\0';
    fclose(f);
  }
  if (! f || strcmp(got, text) != 0) {
    printf("FAIL: %s holds \"%s\", expected \"%s\"\n", path, f ? got : "(missing)", text);
    failures++;
  }
}

static void expect_exit(const char *what, int got, int want) {
  printf("%s: exit %d, expected %d\n", what, got, want);
  if (got != want)
    failures++;
}

static void make_dir(const char *path) {
#if defined(_WIN32)
  _mkdir(path);
#else
  mkdir(path, 0700);
#endif
}

int main(int argc, char **argv) {
  const char *tmp = getenv("TEST_TMPDIR");
  char well[4096], bad[4096], out[4096], written[4096];
  if (argc != 2 || ! tmp || ! locate(argv[1])) {
    printf("usage: xmlwf_test <rlocation of xmlwf>, under bazel test\n");
    return 1;
  }
  snprintf(well, sizeof(well), "%s/well.xml", tmp);
  snprintf(bad, sizeof(bad), "%s/bad.xml", tmp);
  snprintf(out, sizeof(out), "%s/out", tmp);
  snprintf(written, sizeof(written), "%s/out/well.xml", tmp);
  write_file(well, "<doc a='1'><e/>&amp;</doc>\n");
  write_file(bad, "<doc><e></doc>\n");
  make_dir(out);

  expect_exit("well-formed, -d", run("-d", out, well), 0);
  expect_file(written, "<doc a=\"1\"><e></e>&amp;</doc>");
  expect_exit("malformed", run(bad, NULL, NULL), 2);

#if ! defined(_WIN32)
  {
    char linked[4096], victim[4096], target[4096];
    snprintf(linked, sizeof(linked), "%s/linked", tmp);
    snprintf(victim, sizeof(victim), "%s/victim", tmp);
    snprintf(target, sizeof(target), "%s/linked/well.xml", tmp);
    make_dir(linked);
    write_file(victim, "keep");
    if (symlink(victim, target) != 0) {
      printf("FAIL: cannot make the symbolic link %s\n", target);
      return 1;
    }
    expect_exit("-d onto a symbolic link", run("-d", linked, well), 3);
    expect_file(victim, "keep");
  }
#endif

  printf("%s\n", failures ? "FAILED" : "PASSED");
  return failures ? 1 : 0;
}
