/* Parses a small document through the public API and prints what it saw. */
#include <expat.h>
#include <stdio.h>
#include <string.h>

static int depth, elements;

static void XMLCALL start(void *data, const XML_Char *name, const XML_Char **atts) {
  (void)data; (void)name; (void)atts;
  depth++;
  elements++;
}

static void XMLCALL end(void *data, const XML_Char *name) {
  (void)data; (void)name;
  depth--;
}

int main(void) {
  static const char doc[] = "<a xmlns='urn:x'><b c='1'/><b>&amp;</b></a>";
  XML_Parser parser = XML_ParserCreateNS(NULL, '|');
  XML_SetElementHandler(parser, start, end);
  if (XML_Parse(parser, doc, (int)strlen(doc), XML_TRUE) != XML_STATUS_OK) {
    printf("error: %s\n", XML_ErrorString(XML_GetErrorCode(parser)));
    return 1;
  }
  XML_ParserFree(parser);
  printf("%s, %d elements, depth %d\n", XML_ExpatVersion(), elements, depth);
  return elements == 3 && depth == 0 ? 0 : 1;
}
