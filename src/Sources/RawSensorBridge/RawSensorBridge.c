#include "RawSensorBridge.h"
#include <libraw/libraw.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

enum { patch_radius = 2, demosaic_radius = 1 };
enum { eos_r_width = 6720, eos_r_height = 4480 };

typedef struct {
    const uint16_t *pixels;
    size_t stride;
    int black[4];
    int phase[2][2];
    double output_scale;
} BayerMosaic;

static bool describe_mosaic(libraw_data_t *raw, BayerMosaic *mosaic) {
    if (!raw->rawdata.raw_image || raw->idata.filters <= 9 || raw->idata.colors != 3 ||
        raw->sizes.raw_pitch % sizeof(uint16_t) != 0 ||
        raw->sizes.raw_pitch / sizeof(uint16_t) < raw->sizes.raw_width ||
        raw->color.maximum <= raw->color.black || raw->color.maximum > UINT16_MAX ||
        raw->color.cblack[4] != 0 || raw->color.cblack[5] != 0) {
        return false;
    }

    mosaic->pixels = raw->rawdata.raw_image;
    mosaic->stride = raw->sizes.raw_pitch / sizeof(uint16_t);
    mosaic->output_scale = (double)UINT16_MAX / (raw->color.maximum - raw->color.black);
    for (int channel = 0; channel < 4; channel++) {
        if (raw->color.cblack[channel] > UINT16_MAX) return false;
        mosaic->black[channel] = (int)(raw->color.black + raw->color.cblack[channel]);
    }

    int counts[3] = {0};
    for (int y = 0; y < 2; y++) {
        for (int x = 0; x < 2; x++) {
            const int row = (y + raw->sizes.top_margin) % 2;
            const int column = (x + raw->sizes.left_margin) % 2;
            const int channel = libraw_COLOR(raw, row, column);
            if (channel < 0 || channel > 3) return false;
            mosaic->phase[y][x] = channel;
            counts[channel == 3 ? 1 : channel]++;
        }
    }
    return counts[0] == 1 && counts[1] == 2 && counts[2] == 1;
}

static void add_bilinear_pixel(const BayerMosaic *mosaic, int x, int y, double sums[3]) {
    const int center = mosaic->phase[y % 2][x % 2];
    const int known = center == 3 ? 1 : center;
    double values[3] = {0};
    int counts[3] = {0};
    for (int row = y - demosaic_radius; row <= y + demosaic_radius; row++) {
        for (int column = x - demosaic_radius; column <= x + demosaic_radius; column++) {
            const int plane = mosaic->phase[row % 2][column % 2];
            const int channel = plane == 3 ? 1 : plane;
            if (channel == known && (row != y || column != x)) continue;
            const int corrected = mosaic->pixels[(size_t)row * mosaic->stride + column] - mosaic->black[plane];
            values[channel] += fmin(UINT16_MAX, fmax(0, corrected) * mosaic->output_scale);
            counts[channel]++;
        }
    }
    for (int channel = 0; channel < 3; channel++) {
        sums[channel] += values[channel] / counts[channel];
    }
}

static bool sample_mosaic(libraw_data_t *raw, int width, int height, double x, double y,
                          OpenC1WhiteBalanceGains *gains) {
    const libraw_raw_inset_crop_t crop = raw->sizes.raw_inset_crops[0];
    const int margin = patch_radius + demosaic_radius;
    if (crop.cwidth != width || crop.cheight != height || crop.cleft < margin || crop.ctop < margin ||
        crop.cleft + width + margin > raw->sizes.raw_width ||
        crop.ctop + height + margin > raw->sizes.raw_height) {
        return false;
    }
    BayerMosaic mosaic = {0};
    if (!describe_mosaic(raw, &mosaic)) return false;

    const int center_x = crop.cleft + (int)fmin(lround(x * width), width - 1);
    const int center_y = crop.ctop + (int)fmin(lround(y * height), height - 1);
    double rgb[3] = {0};
    for (int dy = -patch_radius; dy <= patch_radius; dy++) {
        for (int dx = -patch_radius; dx <= patch_radius; dx++) {
            add_bilinear_pixel(&mosaic, center_x + dx, center_y + dy, rgb);
        }
    }
    const int side = 2 * patch_radius + 1;
    const int pixels = side * side;
    if (rgb[1] <= 0) return false;
    gains->red = (float)(rgb[1] / fmax(rgb[0], pixels));
    gains->blue = (float)(rgb[1] / fmax(rgb[2], pixels));
    return true;
}

static libraw_data_t *unpack_mosaic(const char *path, const void *bytes, size_t byte_count) {
    if (!path && (!bytes || byte_count == 0)) return NULL;
    libraw_data_t *raw = libraw_init(0);
    if (!raw) return NULL;
    const int opened = path ? libraw_open_file(raw, path) : libraw_open_buffer(raw, bytes, byte_count);
    if (opened == 0 && libraw_unpack(raw) == 0) return raw;
    libraw_close(raw);
    return NULL;
}

bool OpenC1PickSensorWhiteBalance(const char *path, const void *bytes, size_t byte_count,
                                int width, int height, double x, double y,
                                OpenC1WhiteBalanceGains *gains) {
    if (!gains || width <= 0 || height <= 0 || !isfinite(x) || !isfinite(y) ||
        x < 0 || x > 1 || y < 0 || y > 1) return false;

    libraw_data_t *raw = unpack_mosaic(path, bytes, byte_count);
    if (!raw) return false;
    const bool success = sample_mosaic(raw, width, height, x, y, gains);
    libraw_close(raw);
    return success;
}

static int reflect_coordinate(int coordinate, int length) {
    if (coordinate < 0) return -coordinate;
    if (coordinate >= length) return 2 * (length - 1) - coordinate;
    return coordinate;
}

static bool describe_eos_r_mosaic(libraw_data_t *raw, BayerMosaic *mosaic, uint16_t *black_level) {
    const libraw_raw_inset_crop_t crop = raw->sizes.raw_inset_crops[0];
    if (crop.cwidth != eos_r_width || crop.cheight != eos_r_height ||
        crop.cleft + eos_r_width > raw->sizes.raw_width || crop.ctop + eos_r_height > raw->sizes.raw_height ||
        raw->color.maximum != 16383 || !describe_mosaic(raw, mosaic) ||
        mosaic->phase[crop.ctop % 2][crop.cleft % 2] != 0 ||
        mosaic->phase[(crop.ctop + 1) % 2][(crop.cleft + 1) % 2] != 2) {
        return false;
    }

    int black = raw->makernotes.canon.AverageBlackLevel;
    if (black <= 0) {
        black = 0;
        for (int plane = 0; plane < 4; plane++) {
            if (mosaic->black[plane] > black) black = mosaic->black[plane];
        }
    }
    if (black >= 16383) return false;
    *black_level = (uint16_t)(4 * black);
    return true;
}

static uint16_t scale_eos_r_sample(uint16_t value) {
    const unsigned sample = 4U * value;
    return sample <= UINT16_MAX ? (uint16_t)sample : UINT16_MAX;
}

bool OpenC1ReadEOSRBayerPatch(const char *path, const void *bytes, size_t byte_count,
                            int left, int top, int side, uint16_t *pixels,
                            size_t pixel_values, uint16_t *black_level) {
    const int width = eos_r_width;
    const int height = eos_r_height;
    const int maximum_side = 160;
    if (!pixels || !black_level || side <= 0 || side > maximum_side ||
        left < -maximum_side || left >= width || top < -maximum_side || top >= height ||
        pixel_values != (size_t)side * side) return false;

    libraw_data_t *raw = unpack_mosaic(path, bytes, byte_count);
    if (!raw) return false;
    const libraw_raw_inset_crop_t crop = raw->sizes.raw_inset_crops[0];
    BayerMosaic mosaic = {0};
    const bool matches = describe_eos_r_mosaic(raw, &mosaic, black_level);
    if (matches) {
        for (int row = 0; row < side; row++) {
            const int y = crop.ctop + reflect_coordinate(top + row, height);
            for (int column = 0; column < side; column++) {
                const int x = crop.cleft + reflect_coordinate(left + column, width);
                *pixels++ = scale_eos_r_sample(mosaic.pixels[(size_t)y * mosaic.stride + x]);
            }
        }
    }
    libraw_close(raw);
    return matches;
}

bool OpenC1ReadEOSRBayerMosaic(const char *path, const void *bytes, size_t byte_count,
                             uint16_t *pixels, size_t pixel_values, uint16_t *black_level) {
    if (!pixels || !black_level || pixel_values != (size_t)eos_r_width * eos_r_height) return false;
    libraw_data_t *raw = unpack_mosaic(path, bytes, byte_count);
    if (!raw) return false;
    BayerMosaic mosaic = {0};
    const bool matches = strcmp(raw->idata.make, "Canon") == 0 && strcmp(raw->idata.model, "EOS R") == 0 &&
        describe_eos_r_mosaic(raw, &mosaic, black_level);
    if (matches) {
        const libraw_raw_inset_crop_t crop = raw->sizes.raw_inset_crops[0];
        for (int row = 0; row < eos_r_height; row++) {
            const uint16_t *source = mosaic.pixels + (size_t)(crop.ctop + row) * mosaic.stride + crop.cleft;
            for (int column = 0; column < eos_r_width; column++) {
                *pixels++ = scale_eos_r_sample(source[column]);
            }
        }
    }
    libraw_close(raw);
    return matches;
}

bool OpenC1ReadEOSRFocus(const char *path, const void *bytes, size_t byte_count,
                       uint8_t *output, size_t capacity) {
    if (!output || capacity != 1000 * 667) return false;
    libraw_data_t *raw = unpack_mosaic(path, bytes, byte_count);
    if (!raw) return false;
    BayerMosaic mosaic = {0};
    uint16_t black;
    if (strcmp(raw->idata.make, "Canon") || strcmp(raw->idata.model, "EOS R") ||
        !describe_eos_r_mosaic(raw, &mosaic, &black)) {
        libraw_close(raw);
        return false;
    }

    // Sample the two greens of each RGGB cell in column order. The focus
    // operation uses uncorrected 16-bit levels, including the black pedestal.
    enum { step = 8, rows = eos_r_height / step, stride = eos_r_width + 80,
           samples = stride * (rows + 80 / step), values = eos_r_width * rows };
    const libraw_raw_inset_crop_t crop = raw->sizes.raw_inset_crops[0];
    const float speed = raw->other.iso_speed;
    const int iso = speed > 0 && speed <= 1000000 ? (int)speed : 1600;
    uint16_t *green = malloc(samples * sizeof(uint16_t));
    if (!green) {
        libraw_close(raw);
        return false;
    }
    for (int row = 0; row < rows + 80 / step; row++) {
        int y = crop.ctop + step * reflect_coordinate(row - 40 / step, rows);
        const uint16_t *source = mosaic.pixels + (size_t)y * mosaic.stride + crop.cleft;
        for (int col = 0; col < stride; col++) {
            int x = reflect_coordinate(col - 40, eos_r_width);
            uint16_t value = source[x + (x % 2 ? 0 : mosaic.stride)];
            green[row * stride + col] = scale_eos_r_sample(value);
        }
    }
    libraw_close(raw);
    uint16_t *response = malloc(values * sizeof(uint16_t));
    bool ok = response && OpenC1FocusResponse(green, samples, eos_r_width, rows, step, 0,
                                             iso, response, values);
    free(green);
    if (ok) ok = OpenC1ReduceEOSRFocus(response, values, output, capacity);
    free(response);
    return ok;
}

static bool develop_eos_r(libraw_data_t *raw, uint16_t *pixels) {
    const libraw_image_sizes_t sizes = raw->sizes;
    const libraw_raw_inset_crop_t crop = sizes.raw_inset_crops[0];
    const unsigned white = raw->color.maximum;
    if (strcmp(raw->idata.make, "Canon") != 0 || strcmp(raw->idata.model, "EOS R") != 0 ||
        crop.cwidth != eos_r_width || crop.cheight != eos_r_height ||
        crop.cleft < sizes.left_margin || crop.ctop < sizes.top_margin ||
        crop.cleft + crop.cwidth > sizes.left_margin + sizes.width ||
        crop.ctop + crop.cheight > sizes.top_margin + sizes.height ||
        white != 16383 || white <= raw->color.black) return false;

    libraw_output_params_t *options = &raw->params;
    options->cropbox[0] = crop.cleft - sizes.left_margin;
    options->cropbox[1] = crop.ctop - sizes.top_margin;
    options->cropbox[2] = crop.cwidth;
    options->cropbox[3] = crop.cheight;
    options->user_flip = 0;
    options->user_qual = 3;
    options->output_color = 0;
    options->output_bps = 16;
    options->use_camera_matrix = 0;
    options->no_auto_bright = 1;
    options->adjust_maximum_thr = 0;
    options->gamm[0] = options->gamm[1] = 1;
    for (int channel = 0; channel < 4; ++channel) options->user_mul[channel] = 1;

    // LibRaw expands the black-subtracted signal to the full 16-bit range.
    // Capture One instead retains the sensor's black-subtracted headroom.
    const int average_black = raw->makernotes.canon.AverageBlackLevel;
    const unsigned black = average_black > 0 && (unsigned)average_black < white
        ? (unsigned)average_black : raw->color.black;
    const unsigned range = white - black;
    if (libraw_dcraw_process(raw) != 0 || !raw->image || raw->idata.colors != 3 ||
        raw->sizes.width != eos_r_width || raw->sizes.height != eos_r_height) return false;

    for (size_t i = 0; i < (size_t)eos_r_width * eos_r_height; ++i) {
        for (size_t channel = 0; channel < 3; ++channel) {
            pixels[i * 4 + channel] = (uint16_t)((raw->image[i][channel] * range + white / 2) / white);
        }
        pixels[i * 4 + 3] = UINT16_MAX;
    }
    return true;
}

// CImgOpApplyLCC::Run 0x132bf98..0x132c07c. Interpolate horizontally
// before vertically, truncating each signed Q13 increment separately.
static int interpolate_lcc(int a, int b, int fraction) {
    return a + (((b - a) * fraction) >> 13);
}

bool OpenC1ApplyLCC(uint16_t *pixels, size_t count, size_t stride, int width, int height,
                   unsigned black, unsigned scale, const uint16_t *gains, size_t gain_count) {
    if (!pixels || !gains || width < 128 || height < 128 || width > 65536 || height > 65536 ||
        (width & 1) || (height & 1) || stride < (size_t)width || count < (size_t)width ||
        stride > (count - width) / (height - 1) || black > 65535 || (scale != 1 && scale != 4)) return false;
    const int columns = width / 128 + 1, rows = height / 128 + 1;
    if (gain_count != (size_t)columns * rows * 2) return false;
    const int left = ((width % 128 + 2) / 4) * 2;
    const int top = ((height % 128 + 2) / 4) * 2;
    for (int y = 0; y < height; ++y) {
        int j = (y - top) / 128;
        if (j >= rows - 1) j = rows - 2;
        const int fy = (y - top - j * 128) * 64;
        const uint16_t *line = gains + 2 * columns * j;
        const int channel = y & 1;
        uint16_t *row = pixels + y * stride;
        for (int x = channel; x < width; x += 2) {
            int i = (x - left) / 128;
            if (i >= columns - 1) i = columns - 2;
            const int fx = (x - left - i * 128) * 64;
            const uint16_t *p = line + i * 2 + channel;
            const int a = interpolate_lcc(p[0], p[2], fx);
            const int b = interpolate_lcc(p[columns * 2], p[columns * 2 + 2], fx);
            const int gain = interpolate_lcc(a, b, fy);
            // Production uses 16-bit samples. Scale 4 reproduces the
            // historical 14-bit color-only conversion for comparison.
            int sample = (int)row[x] * (int)scale;
            if (sample > 65535) sample = 65535;
            const int64_t value = black + (((int64_t)gain * sample + 16384) >> 15)
                                        - (((int64_t)gain * black + 16384) >> 15);
            const unsigned bounded = value < 0 ? 0 : (value > 65535 ? 65535 : (unsigned)value);
            unsigned code = (bounded + scale / 2) / scale;
            row[x] = (uint16_t)(code > 65535 / scale ? 65535 / scale : code);
        }
    }
    return true;
}

bool OpenC1CalibrateEOSR16(uint16_t *plane, size_t count, size_t stride, uint16_t black,
                           const uint16_t *gains, size_t gain_count,
                           const uint16_t *records, size_t word_count,
                           const uint8_t *codes, size_t code_count) {
    if (!plane || stride < eos_r_width || count < eos_r_width ||
        stride > (count - eos_r_width) / (eos_r_height - 1) ||
        (!gain_count && !word_count) ||
        (gain_count && (!gains || gain_count != 2 * (eos_r_width / 128 + 1) * (eos_r_height / 128 + 1))) ||
        (!word_count && code_count) ||
        (word_count && (!codes || !OpenC1ValidateLCCDust(records, word_count, code_count,
                                                        eos_r_width, eos_r_height)))) return false;

    for (int y = 0; y < eos_r_height; ++y) {
        uint16_t *row = plane + (size_t)y * stride;
        for (int x = 0; x < eos_r_width; ++x) row[x] = scale_eos_r_sample(row[x]);
    }
    if (gain_count && !OpenC1ApplyLCC(plane, count, stride, eos_r_width, eos_r_height,
                                      black, 1, gains, gain_count)) return false;
    return !word_count || OpenC1ApplyLCCDust(plane, count, stride, eos_r_width, eos_r_height, black,
                                             156, 58, records, word_count, codes, code_count);
}

// dcraw_process restores its working color data from rawdata just before
// cropping. Scale that snapshot only. The output conversion in develop_eos_r
// still uses the original sensor range and Canon's average black level.
static bool scale_eos_r_levels(libraw_colordata_t *levels) {
    if (levels->maximum != 16383 || levels->black >= levels->maximum ||
        levels->cblack[4] || levels->cblack[5]) return false;
    for (int i = 0; i < 4; ++i) {
        if (levels->cblack[i] >= levels->maximum - levels->black) return false;
    }
    levels->maximum *= 4;
    levels->black *= 4;
    for (int i = 0; i < 4; ++i) levels->cblack[i] *= 4;
    return true;
}

bool OpenC1DevelopEOSRWithLCC(const char *path, const void *bytes, size_t byte_count,
                            uint16_t *pixels, size_t pixel_values, const uint16_t *gains, size_t gain_count,
                            const uint16_t *records, size_t word_count,
                            const uint8_t *codes, size_t code_count) {
    if (!pixels || pixel_values != (size_t)eos_r_width * eos_r_height * 4) return false;
    libraw_data_t *raw = unpack_mosaic(path, bytes, byte_count);
    if (!raw) return false;
    bool calibrated = !gain_count && !word_count && !code_count;
    if (gain_count || word_count) {
        BayerMosaic mosaic = {0};
        uint16_t black;
        if (describe_eos_r_mosaic(raw, &mosaic, &black)) {
            const libraw_raw_inset_crop_t crop = raw->sizes.raw_inset_crops[0];
            const size_t start = (size_t)crop.ctop * mosaic.stride + crop.cleft;
            calibrated = scale_eos_r_levels(&raw->rawdata.color) &&
                OpenC1CalibrateEOSR16(raw->rawdata.raw_image + start,
                                      raw->sizes.raw_height * mosaic.stride - start, mosaic.stride, black,
                                      gains, gain_count, records, word_count, codes, code_count);
        }
    }
    const bool success = calibrated && develop_eos_r(raw, pixels);
    libraw_close(raw);
    return success;
}

bool OpenC1DevelopEOSRCameraRGB(const char *path, const void *bytes, size_t byte_count,
                              uint16_t *pixels, size_t pixel_values) {
    return OpenC1DevelopEOSRWithLCC(path, bytes, byte_count, pixels, pixel_values, NULL, 0, NULL, 0, NULL, 0);
}

static bool sensor_proxy(libraw_data_t *raw, int width, int height, int proxy_width, int proxy_height,
                         uint16_t *pixels) {
    const libraw_raw_inset_crop_t crop = raw->sizes.raw_inset_crops[0];
    BayerMosaic mosaic = {0};
    if (crop.cwidth != width || crop.cheight != height ||
        crop.cleft + width > raw->sizes.raw_width || crop.ctop + height > raw->sizes.raw_height ||
        !describe_mosaic(raw, &mosaic)) return false;

    const double scale = (double)UINT16_MAX / raw->color.maximum;
    for (int y = 0; y < proxy_height; y++) {
        const int top = crop.ctop + height * y / proxy_height;
        const int bottom = crop.ctop + height * (y + 1) / proxy_height;
        for (int x = 0; x < proxy_width; x++) {
            const int left = crop.cleft + width * x / proxy_width;
            const int right = crop.cleft + width * (x + 1) / proxy_width;
            uint64_t totals[3] = {0};
            int counts[3] = {0};
            for (int row = top; row < bottom; row++) {
                for (int column = left; column < right; column++) {
                    const int plane = mosaic.phase[row % 2][column % 2];
                    const int color = plane == 3 ? 1 : plane;
                    const int signal = mosaic.pixels[(size_t)row * mosaic.stride + column] - mosaic.black[plane];
                    if (signal > 0) totals[color] += (unsigned)signal;
                    counts[color]++;
                }
            }
            for (int color = 0; color < 3; color++) {
                *pixels++ = counts[color] ? (uint16_t)fmin(lround(scale * totals[color] / counts[color]), UINT16_MAX) : 0;
            }
        }
    }
    return true;
}

bool OpenC1ReadSensorProxy(const char *path, const void *bytes, size_t byte_count,
                         int width, int height, int proxy_width, int proxy_height,
                         uint16_t *pixels, size_t pixel_values) {
    if (!pixels || width <= 0 || height <= 0 || width > UINT16_MAX || height > UINT16_MAX ||
        proxy_width <= 0 || proxy_height <= 0 || proxy_width > 2048 || proxy_height > 2048 ||
        width < 2 * proxy_width || height < 2 * proxy_height ||
        pixel_values != (size_t)proxy_width * proxy_height * 3) return false;
    libraw_data_t *raw = unpack_mosaic(path, bytes, byte_count);
    if (!raw) return false;
    const bool success = sensor_proxy(raw, width, height, proxy_width, proxy_height, pixels);
    libraw_close(raw);
    return success;
}
