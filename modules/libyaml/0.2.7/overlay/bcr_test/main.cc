// Loads a small document into a node tree from C++, which needs yaml.h's declarations to link as C.
#include <yaml.h>

#include <cstdio>
#include <cstring>

int main() {
  static const char doc[] = "name: libyaml\nlevels: [1, 2]\n";
  yaml_parser_t parser;
  yaml_document_t document;
  if (!yaml_parser_initialize(&parser)) return 2;
  yaml_parser_set_input_string(&parser, reinterpret_cast<const unsigned char*>(doc),
                               std::strlen(doc));
  const bool loaded = yaml_parser_load(&parser, &document) != 0;
  yaml_parser_delete(&parser);
  if (!loaded) return 3;
  const yaml_node_t* root = yaml_document_get_root_node(&document);
  const bool ok = root != nullptr && root->type == YAML_MAPPING_NODE &&
                  root->data.mapping.pairs.top - root->data.mapping.pairs.start == 2;
  yaml_document_delete(&document);
  std::printf("libyaml %s from C++, root mapping of 2 pairs: %s\n", yaml_get_version_string(),
              ok ? "yes" : "no");
  return ok ? 0 : 1;
}
