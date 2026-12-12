// A fresh consumer of @libyaml, in C++: emit a small document to memory through the emitter (the
// part dtc uses), load it back through the loader (the part rtipc uses), and check both.
#include <cstdio>
#include <cstring>
#include <string>

#include <yaml.h>

namespace {

int Write(void *data, unsigned char *buffer, size_t size) {
  static_cast<std::string *>(data)->append(reinterpret_cast<char *>(buffer), size);
  return 1;
}

bool Emit(yaml_emitter_t *emitter, yaml_event_t *event) {
  return yaml_emitter_emit(emitter, event) != 0;
}

}  // namespace

int main() {
  std::string out;
  yaml_emitter_t emitter;
  yaml_event_t event;
  if (!yaml_emitter_initialize(&emitter)) return 2;
  yaml_emitter_set_output(&emitter, Write, &out);
  bool ok = true;
  ok = ok && yaml_stream_start_event_initialize(&event, YAML_UTF8_ENCODING) && Emit(&emitter, &event);
  ok = ok && yaml_document_start_event_initialize(&event, nullptr, nullptr, nullptr, 1) &&
       Emit(&emitter, &event);
  ok = ok && yaml_mapping_start_event_initialize(&event, nullptr, nullptr, 1,
                                                 YAML_BLOCK_MAPPING_STYLE) &&
       Emit(&emitter, &event);
  const char *kv[] = {"name", "libyaml", "version", yaml_get_version_string()};
  for (const char *s : kv) {
    ok = ok && yaml_scalar_event_initialize(&event, nullptr, nullptr,
                                            reinterpret_cast<const yaml_char_t *>(s),
                                            static_cast<int>(std::strlen(s)), 1, 1,
                                            YAML_PLAIN_SCALAR_STYLE) &&
         Emit(&emitter, &event);
  }
  ok = ok && yaml_mapping_end_event_initialize(&event) && Emit(&emitter, &event);
  ok = ok && yaml_document_end_event_initialize(&event, 1) && Emit(&emitter, &event);
  ok = ok && yaml_stream_end_event_initialize(&event) && Emit(&emitter, &event);
  yaml_emitter_delete(&emitter);
  if (!ok) return 3;
  std::printf("%s", out.c_str());

  yaml_parser_t parser;
  yaml_document_t doc;
  if (!yaml_parser_initialize(&parser)) return 4;
  yaml_parser_set_input_string(&parser, reinterpret_cast<const unsigned char *>(out.data()),
                               out.size());
  if (!yaml_parser_load(&parser, &doc)) {
    yaml_parser_delete(&parser);
    return 5;
  }
  yaml_node_t *root = yaml_document_get_root_node(&doc);
  bool good = root != nullptr && root->type == YAML_MAPPING_NODE &&
              root->data.mapping.pairs.top - root->data.mapping.pairs.start == 2;
  if (good) {
    yaml_node_t *v = yaml_document_get_node(&doc, root->data.mapping.pairs.start[1].value);
    good = v != nullptr && v->type == YAML_SCALAR_NODE &&
           std::string(reinterpret_cast<char *>(v->data.scalar.value), v->data.scalar.length) ==
               "0.2.7";
  }
  yaml_document_delete(&doc);
  yaml_parser_delete(&parser);
  return good ? 0 : 1;
}
