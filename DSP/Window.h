#include <stddef.h>
void resona_damage(const float *samples, size_t count, float *output);

#if defined(__aarch64__)
#include <arm_neon.h>
#include <stdint.h>

// One byte of the Core ML bitmap describes eight half-precision weights.
// TBL inserts zero bytes for the out-of-range indices of absent weights.
// Never load a vector past the end of the packed data, including malformed tails.
static inline int resona_unpack_half(const uint8_t *mask, size_t groups,
                                     const uint16_t *packed, size_t count, float *output) {
    uint8_t indices[256][16];
    for (unsigned m = 0; m < 256; ++m) {
        unsigned cursor = 0;
        for (unsigned j = 0; j < 16; ++j)
            indices[m][j] = (m & (1u << (j / 2))) ? cursor++ : 255;
    }
    for (size_t i = 0; i < groups; ++i) {
        unsigned bits = mask[i];
        unsigned used = __builtin_popcount(bits);
        if (used > count) return 0;
        uint16_t tail[8] = {0};
        const uint16_t *src = packed;
        if (count < 8) {
            for (unsigned j = 0; j < used; ++j) tail[j] = packed[j];
            src = tail;
        }
        uint8x16_t bytes = vqtbl1q_u8(vld1q_u8((const uint8_t *)src), vld1q_u8(indices[bits]));
        float16x8_t values = vreinterpretq_f16_u8(bytes);
        vst1q_f32(output + 8*i, vcvt_f32_f16(vget_low_f16(values)));
        vst1q_f32(output + 8*i + 4, vcvt_f32_f16(vget_high_f16(values)));
        packed += used;
        count -= used;
    }
    return count == 0;
}
#endif
