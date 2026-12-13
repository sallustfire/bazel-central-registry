#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "snappy-c.h"

int main(void) {
  char input[10000];
  size_t i;
  for (i = 0; i < sizeof input; ++i) input[i] = (char)('a' + (i * 7) % 13);

  size_t compressed_length = snappy_max_compressed_length(sizeof input);
  char* compressed = malloc(compressed_length);
  char output[sizeof input];
  size_t output_length = sizeof output;
  int ok = compressed != NULL &&
           snappy_compress(input, sizeof input, compressed, &compressed_length) == SNAPPY_OK &&
           snappy_validate_compressed_buffer(compressed, compressed_length) == SNAPPY_OK &&
           snappy_uncompress(compressed, compressed_length, output, &output_length) == SNAPPY_OK &&
           output_length == sizeof input && memcmp(output, input, sizeof input) == 0;
  printf("snappy-c %zu -> %zu bytes: %s\n", sizeof input, compressed_length, ok ? "ok" : "FAILED");
  free(compressed);
  return ok ? 0 : 1;
}
