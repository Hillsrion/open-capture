#include "RawSensorBridge.h"
#include <dispatch/dispatch.h>
#include <math.h>

// GenerateLightFalloffModel 0x121bbe4 and ProcessTile_LightFalloff_REF
// 0x122186c. A green site and its four green diagonal neighbours estimate
// log2(signal / 256). Fit z = a + b*x + c*y in local grid coordinates.
typedef struct {
    const uint16_t *pixels;
    int width, height, black, columns, rows, step, left, top;
    uint16_t *model;
    double *peaks;
} LightGrid;

static int slope(double value) {
    return value < -32767 ? -32767 : (value > 32767 ? 32767 : (int)value);
}

static void fit_row(void *context, size_t index) {
    const LightGrid *g = context;
    const int w = g->width, step = g->step;
    const int cy = g->top + (int)index * step;
    const int top = cy - step < 1 ? 1 : cy - step;
    const int bottom = cy + step > g->height - 2 ? g->height - 2 : cy + step;
    double peak = 0;
    for (int i = 0; i < g->columns; ++i) {
        const int cx = g->left + i * step;
        const int left = cx - step < 1 ? 1 : cx - step;
        const int right = cx + step > w - 2 ? w - 2 : cx + step;
        double n = 0, sx = 0, sy = 0, sxx = 0, syy = 0, sxy = 0, sz = 0, sxz = 0, syz = 0;
        for (int y = top; y < bottom; ++y) {
            const uint16_t *p = g->pixels + (size_t)y * w;
            const double dy = y - cy;
            for (int x = left + ((left + y + 1) & 1); x < right; x += 2) {
                const int signal = 4 * p[x] + p[x-w-1] + p[x-w+1] + p[x+w-1] + p[x+w+1] - 8 * g->black;
                const double z = log2f((float)(signal > 1 ? signal : 1)) - 11.0f;
                const double dx = x - cx;
                ++n;
                sx += dx; sy += dy; sz += z;
                sxx += dx * dx; syy += dy * dy; sxy += dx * dy;
                sxz += dx * z; syz += dy * z;
            }
        }
        // Eliminate the constant term before solving the two gradient
        // equations. Every valid window contains non-collinear green sites.
        sxx -= sx * sx / n; syy -= sy * sy / n; sxy -= sx * sy / n;
        sxz -= sx * sz / n; syz -= sy * sz / n;
        const double determinant = sxx * syy - sxy * sxy;
        const double b = (sxz * syy - syz * sxy) / determinant;
        const double c = (syz * sxx - sxz * sxy) / determinant;
        const double a = (sz - b * sx - c * sy) / n;
        if (a > peak) peak = a;
        uint16_t *out = g->model + 3 * (index * g->columns + i);
        out[0] = (uint16_t)fmin(65535, fmax(0, a * 8192 + 0.5));
        out[1] = (uint16_t)slope(b * 8192 * step);
        out[2] = (uint16_t)slope(c * 8192 * step);
    }
    g->peaks[index] = peak;
}

int OpenC1MeasureLCCLight(const uint16_t *pixels, size_t count, int width, int height,
                          uint16_t black, int step, uint16_t clip, uint16_t *model, size_t words) {
    if (!pixels || !model || width < 128 || height < 128 || width > 65536 || height > 65536 ||
        (width & 1) || (height & 1) || count != (size_t)width * height ||
        step < 64 || step > 4096 || (step & 1)) return -1;
    const int columns = (width + step / 2) / step, rows = (height + step / 2) / step;
    if (columns < 1 || rows < 1 || columns > 64 || rows > 64 ||
        words != (size_t)3 * columns * rows) return -1;
    double peaks[64];
    LightGrid grid = {pixels, width, height, black, columns, rows, step,
                      (width - step * (columns - 1)) / 4 * 2,
                      (height - step * (rows - 1)) / 4 * 2, model, peaks};
    dispatch_apply_f(rows, DISPATCH_APPLY_AUTO, &grid, fit_row);
    // SetExposureWarnings 0x121c55c. Check the original plane, excluding
    // the final column and row. Clipping takes priority over poor exposure.
    int clipped = 0;
    for (int y = 0; y < height - 1; ++y) {
        const uint16_t *p = pixels + (size_t)y * width;
        for (int x = 0; x < width - 1; ++x) clipped += p[x] > clip;
        if (clipped > 100) return 45;
    }
    for (int j = 0; j < rows; ++j) if (peaks[j] >= 2.0) return 0;
    return 46;
}

// CImgOpLensLight::Run 0x141dc04..0x141df6c. Keep the CPU operation's
// multiply and add boundaries for the signed gradients and interpolation.
#pragma clang fp contract(off)
static float plane_at(const uint16_t *p, float x, float y, float half_inverse) {
    return p[0] + (half_inverse * (y * (int16_t)p[2]) + half_inverse * (x * (int16_t)p[1]));
}

bool OpenC1LCCLightTile(float *pixels, size_t stride, int x, int y, int width, int height,
                        const uint16_t *model, size_t words, int columns, int rows, int step,
                        int left, int top, float amount) {
    if (!pixels || !model || columns < 2 || rows < 2 || columns > 64 || rows > 64 ||
        step < 64 || step > 4096 || left < 0 || top < 0 || left > step || top > step ||
        words != (size_t)columns * rows * 3 || x < 0 || y < 0 || width < 1 || height < 1 ||
        x > 65536 - width || y > 65536 - height || stride < (size_t)width ||
        stride > SIZE_MAX / sizeof(float) / height || !isfinite(amount) || amount < 0 || amount > 100)
        return false;
    unsigned maximum = 0;
    for (size_t i = 0; i < words; i += 3) if (model[i] > maximum) maximum = model[i];
    const float peak = maximum * (1.f / 8192);
    const float inverse = 1.f / step, half_inverse = .5f / step, strength = amount * .01f;
    for (int v = 0; v < height; ++v) {
        float *row = pixels + v * stride;
        const float dy = y + v - top, ty = dy * inverse;
        int j = (int)(ty + 100.f) - 100;
        j = j < 0 ? 0 : (j > rows - 2 ? rows - 2 : j);
        const float fy = ty - j, y0 = dy - step * j, y1 = y0 - step;
        for (int u = 0; u < width; ++u) {
            const float dx = x + u - left, tx = dx * inverse;
            int i = (int)(tx + 100.f) - 100;
            i = i < 0 ? 0 : (i > columns - 2 ? columns - 2 : i);
            const float fx = tx - i, x0 = dx - step * i, x1 = x0 - step;
            const uint16_t *a = model + 3 * (j * columns + i), *b = a + 3 * columns;
            const float l = (1 - fy) * plane_at(a, x0, y0, half_inverse) + fy * plane_at(b, x0, y1, half_inverse);
            const float r = (1 - fy) * plane_at(a+3, x1, y0, half_inverse) + fy * plane_at(b+3, x1, y1, half_inverse);
            const float light = (1 - fx) * l + fx * r;
            float stops = strength * (peak - light * (1.f / 8192));
            if (stops > 5) stops = 4;
            else if (stops > 3) stops -= (stops - 3) * .25f * (stops - 3);
            row[u] = exp2f(stops);
        }
    }
    return true;
}
