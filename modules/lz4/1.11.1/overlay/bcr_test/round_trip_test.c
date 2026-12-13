#include <lz4.h>
#include <lz4frame.h>
#include <lz4hc.h>
#include <string.h>

int main(void) {
  static char in[64 * 1024], compressed[LZ4_COMPRESSBOUND(sizeof in) + 1024], out[sizeof in];
  size_t i, frame_size, out_size = sizeof out, in_size = 0;
  int n;
  LZ4F_dctx *dctx;
  for (i = 0; i < sizeof in; ++i) in[i] = "lz4 round trip "[i % 15];

  n = LZ4_compress_default(in, compressed, (int)sizeof in, (int)sizeof compressed);
  if (n <= 0 || LZ4_decompress_safe(compressed, out, n, (int)sizeof out) != (int)sizeof in ||
      memcmp(in, out, sizeof in) != 0)
    return 2;

  n = LZ4_compress_HC(in, compressed, (int)sizeof in, (int)sizeof compressed, LZ4HC_CLEVEL_DEFAULT);
  if (n <= 0 || LZ4_decompress_safe(compressed, out, n, (int)sizeof out) != (int)sizeof in ||
      memcmp(in, out, sizeof in) != 0)
    return 3;

  frame_size = LZ4F_compressFrame(compressed, sizeof compressed, in, sizeof in, NULL);
  if (LZ4F_isError(frame_size)) return 4;
  if (LZ4F_isError(LZ4F_createDecompressionContext(&dctx, LZ4F_VERSION))) return 5;
  in_size = frame_size;
  if (LZ4F_decompress(dctx, out, &out_size, compressed, &in_size, NULL) != 0) {
    LZ4F_freeDecompressionContext(dctx);
    return 6;
  }
  LZ4F_freeDecompressionContext(dctx);
  return out_size == sizeof in && memcmp(in, out, sizeof in) == 0 ? 0 : 1;
}
