/* A fresh consumer of @libyaml, in C: parse a small document through the public API, count its
 * scalars, and require the version string 0.2.7 and the 0.2.6 nesting API with its default limit
 * of 1000. Exit 0 only when all hold. */
#include <stdio.h>
#include <string.h>
#include <yaml.h>

int main(void) {
  const char *doc = "a: [1, 2, {b: c}]\n";
  yaml_parser_t p;
  yaml_event_t e;
  int scalars = 0, done = 0;
  if (!yaml_parser_initialize(&p)) return 2;
  yaml_parser_set_input_string(&p, (const unsigned char *)doc, strlen(doc));
  while (!done) {
    if (!yaml_parser_parse(&p, &e)) {
      yaml_parser_delete(&p);
      return 3;
    }
    if (e.type == YAML_SCALAR_EVENT) scalars++;
    done = e.type == YAML_STREAM_END_EVENT;
    yaml_event_delete(&e);
  }
  yaml_parser_delete(&p);
#ifndef LIBYAML_FEATURE_NEST_DEPTH_CONTROL
  printf("libyaml %s: no nesting API\n", yaml_get_version_string());
  return 4;
#else
  printf("libyaml %s scalars=%d max_nest=%d\n", yaml_get_version_string(), scalars,
         yaml_get_max_nest_level());
  return (scalars == 5 && strcmp(yaml_get_version_string(), "0.2.7") == 0 &&
          yaml_get_max_nest_level() == 1000) ? 0 : 1;
#endif
}
