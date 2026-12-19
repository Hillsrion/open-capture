#include "RawSensorBridge.h"
#include <math.h>

// CLCCData::LoadLCC 0x1219120. Code zero is neutral. The last positive
// code is per region, so the byte is not generally an int8_t.
static uint16_t expand_code(int code, int threshold, int step) {
#pragma clang fp contract(off)
    int value = (code > threshold ? code - 256 : code) * step;
    const float factor = 0x1.62e43p-13f; // 0x39317218, log(2)/4096
    const float unity = 0x1.0a2b24p+3f;   // 0x41051592, log(4096)
    return (uint16_t)(uint32_t)(expf(value * factor + unity) + 0.5f);
}

bool OpenC1ValidateLCCDust(const uint16_t *records, size_t word_count, size_t byte_count,
                           int width, int height) {
    if (!records || !word_count || word_count % 8 || word_count > 500 * 8 || byte_count > 540000) return false;
    // Check the entire stream before touching the destination, including
    // rectangles outside this tile. The producer concatenates packed rasters.
    size_t cursor = 0;
    for (size_t i = 0; i < word_count; i += 8) {
        const uint16_t *r = records + i;
        size_t offset = r[4] | ((uint32_t)r[5] << 16);
        size_t area = (size_t)r[2] * r[3];
        if (r[0] + r[2] > width || r[1] + r[3] > height ||
            !area || offset != cursor || area > byte_count - cursor || r[6] > 255 ||
            !r[7] || r[7] > 65) return false;
        cursor += area;
    }
    return cursor == byte_count;
}

bool OpenC1ApplyLCCDust(uint16_t *pixels, size_t count, size_t stride, int width, int height,
                        unsigned black, int origin_x, int origin_y,
                        const uint16_t *records, size_t word_count,
                        const uint8_t *codes, size_t byte_count) {
    if (!pixels || !codes ||
        width < 1 || height < 1 || width > 65536 || height > 65536 ||
        origin_x < 0 || origin_y < 0 || origin_x > 65535 || origin_y > 65535 ||
        stride < (size_t)width || count < (size_t)width || black > 65535 ||
        (height > 1 && stride > (count - width) / (height - 1))) return false;

    if (!OpenC1ValidateLCCDust(records, word_count, byte_count, 65536, 65536)) return false;

    // CImgOpApplyLCC::Run 0x132baa4..0x132bcfc. Overlaps compose in list
    // order, with two distinct truncations and saturation after each spot.
    for (size_t i = 0; i < word_count; i += 8) {
        const uint16_t *r = records + i;
        const int left = (int)r[0] - origin_x, top = (int)r[1] - origin_y;
        const int right = left + r[2] < width ? left + r[2] : width;
        const int bottom = top + r[3] < height ? top + r[3] : height;
        const int x0 = left > 0 ? left : 0, y0 = top > 0 ? top : 0;
        if (x0 >= right || y0 >= bottom) continue;
        size_t offset = r[4] | ((uint32_t)r[5] << 16);
        uint16_t gains[256];
        for (int j = 0; j < 256; ++j) gains[j] = expand_code(j, r[6], r[7]);
        for (int y = y0; y < bottom; ++y) {
            uint16_t *row = pixels + (size_t)y * stride;
            const uint8_t *src = codes + offset + (size_t)(y - top) * r[2] + (x0 - left);
            for (int x = x0; x < right; ++x) {
                unsigned gain = gains[*src++];
                int correction = (int)(black * gain) / 4096;
                int value = (int)black - correction + (int)(((unsigned)row[x] * gain) >> 12);
                row[x] = value < 0 ? 0 : (value > 65535 ? 65535 : (uint16_t)value);
            }
        }
    }
    return true;
}
