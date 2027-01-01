/* Fails unless the library it runs with is the one its header names, 2.11.0: a system's own libexpat,
   which has the same file name on Linux and macOS, is older. */
#include <expat.h>
#include <stdio.h>
#include <string.h>

int main(void) {
  XML_Expat_Version v = XML_ExpatVersionInfo();
  printf("header %d.%d.%d, library %s\n", XML_MAJOR_VERSION, XML_MINOR_VERSION, XML_MICRO_VERSION, XML_ExpatVersion());
  return v.major == XML_MAJOR_VERSION && v.minor == XML_MINOR_VERSION && v.micro == XML_MICRO_VERSION
                 && strcmp(XML_ExpatVersion(), "expat_2.11.0") == 0
             ? 0
             : 1;
}
