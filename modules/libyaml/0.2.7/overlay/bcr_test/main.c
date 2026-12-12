/* Parses a small document through <yaml.h>, as the registry's users do, and checks that the
   library is 0.2.7 with the default nesting limit of 1000 levels that 0.2.6 added. */
#include <stdio.h>
#include <string.h>
#include <yaml.h>

int main(void) {
  static const char doc[] = "a: [1, 2, {b: c}]\n";
  yaml_parser_t parser;
  yaml_event_t event;
  int scalars = 0;
  int done = 0;
  if (!yaml_parser_initialize(&parser)) return 2;
  yaml_parser_set_input_string(&parser, (const unsigned char *)doc, strlen(doc));
  while (!done) {
    if (!yaml_parser_parse(&parser, &event)) {
      yaml_parser_delete(&parser);
      return 3;
    }
    if (event.type == YAML_SCALAR_EVENT) scalars++;
    done = event.type == YAML_STREAM_END_EVENT;
    yaml_event_delete(&event);
  }
  yaml_parser_delete(&parser);
  printf("libyaml %s, %d scalars, nesting limit %d\n", yaml_get_version_string(), scalars,
         yaml_get_max_nest_level());
  return scalars == 5 && strcmp(yaml_get_version_string(), "0.2.7") == 0 &&
                 yaml_get_max_nest_level() == 1000
             ? 0
             : 1;
}
