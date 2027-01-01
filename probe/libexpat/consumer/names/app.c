/* Both shared libraries must run the one copy of libexpat that the first exports: XML_ExpatVersion
   returns the address of a string in the copy it belongs to. */
#include <stdio.h>
#include <string.h>

const char *a_version(void);
const char *b_version(void);

int main(void) {
  const char *a = a_version(), *b = b_version();
  printf("a: %s, b: %s, %s\n", a, b, a == b ? "one copy" : "two copies");
  return a == b && strcmp(a, "expat_2.11.0") == 0 ? 0 : 1;
}
