// The same parse from C++, as exempi and teckit use Expat, with the installed config header too.
#include <expat.h>
#include <expat_config.h>

#include <cstdio>
#include <cstring>

int main() {
  static const char doc[] = "<a><b/></a>";
  XML_Parser parser = XML_ParserCreate(nullptr);
  const bool ok = XML_Parse(parser, doc, static_cast<int>(std::strlen(doc)), XML_TRUE) == XML_STATUS_OK;
  XML_ParserFree(parser);
  std::printf("%s from C++, XML_CONTEXT_BYTES %d\n", PACKAGE_STRING, XML_CONTEXT_BYTES);
  return ok && XML_CONTEXT_BYTES == 1024 ? 0 : 1;
}
