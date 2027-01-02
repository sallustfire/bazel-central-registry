#include <editline/readline.h>
#include <histedit.h>

#include <cstdio>
#include <cstdlib>
#include <cstring>

int main() {
  // The matches, after the longest text they share.
  char word[] = "h";
  char** matches = rl_completion_matches(word, [](const char*, int state) -> char* {
    const char* commands[] = {"help", "hello"};
    return state < 2 ? strdup(commands[state]) : nullptr;
  });
  if (matches == nullptr || std::strcmp(matches[0], "hel") != 0) {
    std::fprintf(stderr, "completed to %s\n", matches == nullptr ? "nothing" : matches[0]);
    return 1;
  }
  for (char** match = matches; *match != nullptr; ++match) {
    std::free(*match);
  }
  std::free(matches);

  HistEvent event;
  History* entries = history_init();
  const char* newest = nullptr;
  if (entries != nullptr && history(entries, &event, H_SETSIZE, 10) == 0 &&
      history(entries, &event, H_ENTER, "help") >= 0 && history(entries, &event, H_FIRST) >= 0) {
    newest = event.str;
  }
  return newest != nullptr && std::strcmp(newest, "help") == 0 ? 0 : 1;
}
