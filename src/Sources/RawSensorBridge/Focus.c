#include "RawSensorBridge.h"
#include <math.h>
#include <stdlib.h>

// The arm64 reference rounds the product before the add in both filters.
// Fusing them changes a few samples at half-integer boundaries.
#pragma clang fp contract(off)

// 16.7 arm64 CImgOpFindHighFreqGrey16. Arithmetic between the passes is
// integral, including the division before saturation and the local range.
static void gaussian(float *taps, int radius, double sigma) {
    double sum = 0;
    for (int i = -radius; i <= radius; i++) {
        taps[i + radius] = (float)exp(-(i * i) / (2 * sigma * sigma));
        sum += taps[i + radius];
    }
    const float reciprocal = (float)(1 / sum);
    for (int i = 0; i <= 2 * radius; i++) taps[i] *= reciprocal;
}

bool OpenC1FocusResponse(const uint16_t *green, size_t count, int width, int height,
                        int step, int gainShift, int iso, uint16_t *output, size_t capacity) {
    if (!green || !output || width < 1 || height < 1 || width > 16384 || height > 16384 ||
        (step != 2 && step != 4 && step != 8) || gainShift < 0 || gainShift > 4 ||
        capacity != (size_t)width * height || capacity > 16000000) return false;
    const int stride = width + 80, rows = height + 80 / step, border = 40 / step;
    if (count != (size_t)stride * rows) return false;
    uint16_t *workspace = calloc(4 * count, sizeof(uint16_t));
    if (!workspace) return false;
    uint16_t *light = workspace, *mean = light + count, *response = mean + count;
    uint16_t *vertical = response + count;
    for (size_t i = 0; i < count; i++) {
        const unsigned level = ((unsigned)green[i] << gainShift) >> 1;
        light[i] = gainShift > 0 && level > 30000 ? 30000 : level;
    }

    // ExtractGreen16s filters at log2(ISO/100) >= 3 for a standard camera.
    if (iso >= 800) {
        for (int y = 1; y < rows - 1; y++) {
            for (int x = 1; x < stride - 1; x++) {
                int i = y * stride + x, sum = 0;
                for (int j = i - stride; j <= i + stride; j += stride)
                    sum += light[j - 1] + light[j] + light[j + 1];
                vertical[i] = sum / 9;
            }
        }
        uint16_t *swap = light;
        light = vertical;
        vertical = swap;
    }

    uint16_t lut[32768];
    for (int i = 0; i < 32768; i++)
        lut[i] = (uint16_t)fmaxf(1, 1 / (0.04f + powf(i / 65536.f, 1.2f)));
    const int radius = 8 / step;
    for (int y = radius; y < rows - radius; y++) {
        int base = y * stride, total = 8;
        for (int i = 0; i < 16; i++) total += light[base + i];
        mean[base + 8] = total / 16;
        for (int x = 9; x < stride - 8; x++) {
            total += light[base + x + 7] - light[base + x - 9];
            mean[base + x] = total / 16;
        }
    }

    // Separate the two dimensions of the 17 by (2 * radius + 1)
    // min/max window. Reuse the scratch row for the next scanline.
    uint16_t *low = vertical, *high = vertical + stride;
    for (int y = 2 * radius; y < rows - 2 * radius; y++) {
        int base = y * stride;
        for (int x = 8; x < stride - 8; x++) {
            int lo = 32767, hi = 0;
            for (int j = -radius; j <= radius; j++) {
                int v = mean[base + x + j * stride];
                lo = v < lo ? v : lo;
                hi = v > hi ? v : hi;
            }
            low[x] = lo;
            high[x] = hi;
        }
        for (int x = 16; x < stride - 16; x++) {
            int lo = 32767, hi = 0;
            for (int j = x - 8; j <= x + 8; j++) {
                lo = low[j] < lo ? low[j] : lo;
                hi = high[j] > hi ? high[j] : hi;
            }
            int i = base + x;
            int edge = x == 16 ? 0 : abs(light[i] - light[i - 1]);
            int scaled = (edge * lut[mean[i]] / 16) * 128;
            int divisor = (hi - lo) / 4;
            response[i] = (scaled > 32767 ? 32767 : scaled) / (divisor > 200 ? divisor : 200);
        }
    }

    float col[3], row[49];
    gaussian(col, 1, 0.6);
    gaussian(row, 24, 14.4);
    for (int y = 0; y < height; y++) {
        int base = (y + border) * stride;
        for (int x = 16; x < stride - 16; x++) {
            int i = base + x;
            float v = response[i - stride] * col[0] + response[i] * col[1] + response[i + stride] * col[2];
            vertical[i] = (uint16_t)nearbyintf(v);
        }
        for (int x = 0; x < width; x++) {
            float v = 0;
            for (int j = 0; j < 49; j++) v += vertical[base + x + 16 + j] * row[j];
            output[y * width + x] = (uint16_t)nearbyintf(v);
        }
    }
    free(workspace);
    return true;
}

// CImgOpResize maps a 64-pixel tile to an enclosing source rectangle.
// Its far end includes one additional destination pixel before clipping.
// The bilinear footprint may cross a tile boundary. Only the outer edges
// of the full response reflect samples.
static double coordinate(int index, int size, int source, double scale) {
    const int start = index / 64 * 64;
    const int end = start + 64 < size ? start + 64 : size;
    const int first = (int)floor(start * scale);
    const int limit = (int)fmin(source, ceil((end + 1) * scale));
    double v = first + (index - start + 0.5) * (limit - first) / (end - start) - 0.5;
    if (v < 0) return -v;
    if (v > source - 1) return 2 * (source - 1) - v;
    return v;
}

bool OpenC1ReduceEOSRFocus(const uint16_t *response, size_t count, uint8_t *output, size_t capacity) {
    enum { width = 6720, rows = 4480 / 8, w = 1000, h = 667 };
    if (!response || !output || count != width * rows || capacity != w * h) return false;
    const double scale = (double)width / w;
    int left[w];
    float dx[w];
    for (int x = 0; x < w; x++) {
        double u = coordinate(x, w, width, scale);
        left[x] = (int)u;
        dx[x] = u - left[x];
    }
    for (int y = 0; y < h; y++) {
        double v = coordinate(y, h, rows, scale / 8);
        int top = (int)v;
        float dy = v - top;
        const uint16_t *a = response + top * width;
        const uint16_t *b = top + 1 < rows ? a + width : a;
        for (int x = 0; x < w; x++) {
            int i = left[x], j = i + 1 < width ? i + 1 : i;
            float first = (1 - dx[x]) * a[i] + dx[x] * a[j];
            float second = (1 - dx[x]) * b[i] + dx[x] * b[j];
            float value = roundf((1 - dy) * first + dy * second);
            output[y * w + x] = value > 255 ? 255 : (uint8_t)value;
        }
    }
    return true;
}
