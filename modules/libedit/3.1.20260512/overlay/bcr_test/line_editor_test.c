#include <editline/readline.h>
#include <histedit.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* The readline interface: expands a history reference. */
static int expands_history(void) {
  char last[] = "!!";
  char *line = NULL;
  using_history();
  add_history("make test");
  int expanded = history_expand(last, &line);
  int ok = expanded == 1 && line != NULL && strcmp(line, "make test") == 0;
  if (!ok) {
    fprintf(stderr, "history_expand returned %d and %s\n", expanded, line ? line : "NULL");
  }
  free(line);
  return ok;
}

static char *prompt(EditLine *el) {
  (void)el;
  return (char *)"> ";
}

/* libedit's own interface: reads a line that isn't typed at a terminal, and splits it. */
static int reads_and_splits_a_line(void) {
  FILE *in = tmpfile();
  FILE *out = tmpfile();
  if (in == NULL || out == NULL) {
    perror("tmpfile");
    return 0;
  }
  fputs("print 'two words'\n", in);
  rewind(in);

  EditLine *el = el_init("line_editor_test", in, out, stderr);
  Tokenizer *tokenizer = tok_init(NULL);
  if (el == NULL || tokenizer == NULL) {
    fprintf(stderr, "el_init or tok_init failed\n");
    return 0;
  }
  el_set(el, EL_PROMPT, prompt);

  int length = 0;
  int argc = 0;
  const char **argv = NULL;
  const char *line = el_gets(el, &length);
  int ok = line != NULL && length == 18 && tok_str(tokenizer, line, &argc, &argv) == 0 &&
           argc == 2 && strcmp(argv[0], "print") == 0 && strcmp(argv[1], "two words") == 0;
  if (!ok) {
    fprintf(stderr, "el_gets read %d bytes, and tok_str found %d words\n", length, argc);
  }
  tok_end(tokenizer);
  el_end(el);
  fclose(in);
  fclose(out);
  return ok;
}

int main(void) { return expands_history() && reads_and_splits_a_line() ? 0 : 1; }
