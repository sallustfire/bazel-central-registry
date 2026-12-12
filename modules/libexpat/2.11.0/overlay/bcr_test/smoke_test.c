/* Parses a small namespaced document through <expat.h>, as the registry's users do, and checks
   that the library it links is 2.11.0, the version its header names. */
#include <expat.h>
#include <stdio.h>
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
  const XML_Expat_Version v = XML_ExpatVersionInfo();
  XML_Parser parser;
  if (XML_MAJOR_VERSION != 2 || XML_MINOR_VERSION != 11 || XML_MICRO_VERSION != 0 ||
      v.major != 2 || v.minor != 11 || v.micro != 0) {
    printf("expected 2.11.0, header %d.%d.%d, library %s\n", XML_MAJOR_VERSION,
           XML_MINOR_VERSION, XML_MICRO_VERSION, XML_ExpatVersion());
    return 1;
  }
  parser = XML_ParserCreateNS(NULL, '|');
  XML_SetElementHandler(parser, start, end);
  if (XML_Parse(parser, doc, (int)strlen(doc), XML_TRUE) != XML_STATUS_OK) {
    printf("error: %s\n", XML_ErrorString(XML_GetErrorCode(parser)));
    XML_ParserFree(parser);
    return 1;
  }
  XML_ParserFree(parser);
  printf("%s, %d elements, depth %d\n", XML_ExpatVersion(), elements, depth);
  return elements == 3 && depth == 0 ? 0 : 1;
}
