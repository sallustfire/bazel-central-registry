#include <cstdio>
#include <string>
#include "snappy.h"
#include "snappy-c.h"
int main() {
  std::string in(10000, 'a'), out, back;
  for (int level = snappy::CompressionOptions::MinCompressionLevel(); level <= snappy::CompressionOptions::MaxCompressionLevel(); ++level) {
    snappy::Compress(in.data(), in.size(), &out, snappy::CompressionOptions{level});
    if (!snappy::Uncompress(out.data(), out.size(), &back) || back != in) return 1;
  }
  char buf[1024]; size_t n = sizeof buf;
  if (snappy_compress_with_level("hello hello hello", 17, 2, buf, &n) != SNAPPY_OK) return 2;
  std::printf("snappy %d.%d.%d round-trip ok, %zu -> %zu bytes\n", SNAPPY_MAJOR, SNAPPY_MINOR, SNAPPY_PATCHLEVEL, in.size(), out.size());
  return 0;
}
