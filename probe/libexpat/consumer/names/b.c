#include <expat.h>

const XML_LChar *b_version(void);
const XML_LChar *b_version(void) { return XML_ExpatVersion(); }
