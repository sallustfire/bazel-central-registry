#include <snappy.h>
#include <snappy-c.h>
#include <snappy-sinksource.h>

#include <cstdio>
#include <string>

int main() {
  std::string in(5000, 'b'), out, back;
  snappy::Compress(in.data(), in.size(), &out);
  if (!snappy::Uncompress(out.data(), out.size(), &back) || back != in) return 1;
  snappy::ByteArraySource src(out.data(), out.size());
  uint32_t n = 0;
  if (!snappy::GetUncompressedLength(&src, &n) || n != in.size()) return 2;
  size_t len = 0;
  if (snappy_uncompressed_length(out.data(), out.size(), &len) != SNAPPY_OK || len != in.size()) return 3;
  std::printf("angle includes ok, snappy %d.%d.%d\n", SNAPPY_MAJOR, SNAPPY_MINOR, SNAPPY_PATCHLEVEL);
  return 0;
}
