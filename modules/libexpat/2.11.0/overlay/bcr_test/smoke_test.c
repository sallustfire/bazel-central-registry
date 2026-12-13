#include <expat.h>
#include <string.h>

static int depth, elements;

static void XMLCALL start(void *data, const XML_Char *name, const XML_Char **atts) {
  (void)data;
  (void)name;
  (void)atts;
  depth++;
  elements++;
}

static void XMLCALL end(void *data, const XML_Char *name) {
  (void)data;
  (void)name;
  depth--;
}

int main(void) {
  static const char doc[] = "<a xmlns='urn:x'><b c='1'/><b>&amp;</b></a>";
  XML_Parser parser = XML_ParserCreateNS(NULL, '|');
  enum XML_Status status;
  if (parser == NULL) return 2;
  XML_SetElementHandler(parser, start, end);
  status = XML_Parse(parser, doc, (int)strlen(doc), XML_TRUE);
  XML_ParserFree(parser);
  if (status != XML_STATUS_OK) return 3;
  return elements == 3 && depth == 0 ? 0 : 1;
}
