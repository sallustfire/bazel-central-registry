#include <lzma.h>
#include <string.h>

int main(void) {
    static uint8_t in[64 * 1024], compressed[sizeof(in) + 1024], out[sizeof(in)];
    size_t compressed_size = 0, in_pos = 0, out_pos = 0;
    uint64_t memlimit = UINT64_MAX;
    for (size_t i = 0; i < sizeof(in); ++i) in[i] = (uint8_t)("liblzma round trip "[i % 19]);
    if (lzma_easy_buffer_encode(LZMA_PRESET_DEFAULT, LZMA_CHECK_CRC64, NULL, in, sizeof(in),
                                compressed, &compressed_size, sizeof(compressed)) != LZMA_OK)
        return 2;
    if (lzma_stream_buffer_decode(&memlimit, 0, NULL, compressed, &in_pos, compressed_size, out,
                                  &out_pos, sizeof(out)) != LZMA_OK)
        return 3;
    return in_pos == compressed_size && out_pos == sizeof(in) && memcmp(in, out, sizeof(in)) == 0
               ? 0
               : 1;
}
