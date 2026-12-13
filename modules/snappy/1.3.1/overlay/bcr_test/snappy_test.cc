#include <snappy.h>

#include <string>

int main() {
  std::string input;
  for (int i = 0; i < 10000; ++i) input.push_back(static_cast<char>('a' + (i * 7) % 13));
  std::string compressed, output;
  snappy::Compress(input.data(), input.size(), &compressed);
  if (!snappy::IsValidCompressedBuffer(compressed.data(), compressed.size())) return 2;
  if (!snappy::Uncompress(compressed.data(), compressed.size(), &output)) return 3;
  return output == input && compressed.size() < input.size() ? 0 : 1;
}
