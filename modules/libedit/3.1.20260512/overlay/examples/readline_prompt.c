#include <editline/readline.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static char *complete(const char *text, int state) {
  return state == 0 && strncmp(text, "hello", strlen(text)) == 0 ? strdup("hello") : NULL;
}

int main(void) {
  char *line;
  rl_completion_entry_function = complete;
  while ((line = readline("prompt> ")) != NULL) {
    printf("read [%s]\n", line);
    add_history(line);
    free(line);
  }
  return 0;
}
