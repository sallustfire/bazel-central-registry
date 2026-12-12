#include <snappy-sinksource.h>
#include <snappy.h>

#include <cstdio>
#include <string>

int main() {
  std::string input;
  for (int i = 0; i < 10000; ++i) input.push_back(static_cast<char>('a' + (i * 7) % 13));

  for (int level = snappy::CompressionOptions::MinCompressionLevel();
       level <= snappy::CompressionOptions::MaxCompressionLevel(); ++level) {
    std::string compressed, output;
    snappy::Compress(input.data(), input.size(), &compressed, snappy::CompressionOptions(level));
    if (!snappy::Uncompress(compressed.data(), compressed.size(), &output) || output != input) {
      std::printf("level %d: round trip failed\n", level);
      return 1;
    }
  }

  std::string compressed(snappy::MaxCompressedLength(input.size()), '\0');
  snappy::ByteArraySource source(input.data(), input.size());
  snappy::UncheckedByteArraySink sink(&compressed[0]);
  compressed.resize(snappy::Compress(&source, &sink));
  std::string output;
  if (!snappy::IsValidCompressedBuffer(compressed.data(), compressed.size()) ||
      !snappy::Uncompress(compressed.data(), compressed.size(), &output) || output != input) {
    std::printf("Source and Sink: round trip failed\n");
    return 1;
  }
  std::printf("snappy %zu -> %zu bytes\n", input.size(), compressed.size());
  return 0;
}
