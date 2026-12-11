/* Compresses a buffer into a .xz stream with the default preset and decompresses it again. */
#include <lzma.h>
#include <stdio.h>
#include <string.h>

int main(void) {
    static uint8_t in[64 * 1024];
    for (size_t i = 0; i < sizeof(in); ++i) in[i] = (uint8_t)("liblzma round trip "[i % 19]);

    static uint8_t compressed[sizeof(in) + 1024];
    size_t compressed_size = 0;
    lzma_ret ret = lzma_easy_buffer_encode(LZMA_PRESET_DEFAULT, LZMA_CHECK_CRC64, NULL, in,
                                           sizeof(in), compressed, &compressed_size,
                                           sizeof(compressed));
    if (ret != LZMA_OK) {
        fprintf(stderr, "lzma_easy_buffer_encode: %d\n", (int)ret);
        return 1;
    }

    static uint8_t out[sizeof(in)];
    uint64_t memlimit = UINT64_MAX;
    size_t in_pos = 0;
    size_t out_pos = 0;
    ret = lzma_stream_buffer_decode(&memlimit, 0, NULL, compressed, &in_pos, compressed_size, out,
                                    &out_pos, sizeof(out));
    if (ret != LZMA_OK) {
        fprintf(stderr, "lzma_stream_buffer_decode: %d\n", (int)ret);
        return 1;
    }
    if (in_pos != compressed_size || out_pos != sizeof(in) || memcmp(in, out, sizeof(in)) != 0) {
        fprintf(stderr, "decoded data differs from the input\n");
        return 1;
    }
    return 0;
}
