#ifndef OPENC1_RAW_SENSOR_BRIDGE_H
#define OPENC1_RAW_SENSOR_BRIDGE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct {
    float red;
    float blue;
} OpenC1WhiteBalanceGains;

/* Specify a file path or a buffer containing the original RAW member. */
bool OpenC1PickSensorWhiteBalance(const char *path, const void *bytes, size_t byte_count,
                                int width, int height, double normalized_x, double normalized_y,
                                OpenC1WhiteBalanceGains *gains);

/* Canon EOS R RGGB samples in sensor orientation, scaled to 16 bits. */
bool OpenC1ReadEOSRBayerPatch(const char *path, const void *bytes, size_t byte_count,
                            int left, int top, int side, uint16_t *pixels,
                            size_t pixel_values, uint16_t *black_level);

/* Full active Canon EOS R RGGB mosaic, in the same 16-bit domain as the patch. */
bool OpenC1ReadEOSRBayerMosaic(const char *path, const void *bytes, size_t byte_count,
                             uint16_t *pixels, size_t pixel_values, uint16_t *black_level);

/* Return 0 for normal exposure, 45 for clipping, 46 for low light, -1 for invalid buffers. */
int OpenC1MeasureLCCLight(const uint16_t *pixels, size_t count, int width, int height,
                          uint16_t black, int step, uint16_t clip, uint16_t *model, size_t words);

/* Evaluate the model on a sensor-space region. Stride is in floats. */
bool OpenC1LCCLightTile(float *pixels, size_t stride, int x, int y, int width, int height,
                        const uint16_t *model, size_t words, int columns, int rows, int step,
                        int left, int top, float amount);

/* Full-size Canon EOS R camera-linear RGBA16, in source orientation. */
bool OpenC1DevelopEOSRCameraRGB(const char *path, const void *bytes, size_t byte_count,
                              uint16_t *pixels, size_t pixel_values);

/* Expand the active 14-bit crop in place. Black and corrected output
 * are in 16-bit units. Row padding is untouched. */
bool OpenC1CalibrateEOSR16(uint16_t *plane, size_t count, size_t stride, uint16_t black,
                           const uint16_t *gains, size_t gain_count,
                           const uint16_t *records, size_t word_count,
                           const uint8_t *codes, size_t code_count);

/* Interleaved R/B Q15 table over the active EOS R sensor. */
bool OpenC1DevelopEOSRWithLCC(const char *path, const void *bytes, size_t byte_count,
                            uint16_t *pixels, size_t pixel_values,
                            const uint16_t *gains, size_t gain_count,
                            const uint16_t *records, size_t word_count,
                            const uint8_t *codes, size_t code_count);

/* Provide 4000 words and 540000 bytes. Counts on return are the actual
 * sizes, both zero for a valid calibration with no detected regions. */
bool OpenC1MeasureLCCDust(const uint16_t *pixels, size_t count, int width, int height, uint16_t black,
                          uint16_t *records, size_t *words, uint8_t *codes, size_t *bytes, bool *severe);

/* The SpotList records have eight little-endian words in host order.
 * Origin is the top left of this tile in uncropped sensor coordinates. */
bool OpenC1ValidateLCCDust(const uint16_t *records, size_t word_count, size_t byte_count,
                           int width, int height);
bool OpenC1ApplyLCCDust(uint16_t *pixels, size_t count, size_t stride, int width, int height,
                        unsigned black, int origin_x, int origin_y,
                        const uint16_t *records, size_t word_count,
                        const uint8_t *codes, size_t byte_count);

/* Same interpolation and pedestal correction as the decoder, on a packed RGGB plane. */
bool OpenC1ApplyLCC(uint16_t *pixels, size_t count, size_t stride, int width, int height,
                   unsigned black, unsigned scale, const uint16_t *gains, size_t gain_count);

/* Camera-linear RGB16, in source orientation, interleaved R, G, B. */
bool OpenC1ReadSensorProxy(const char *path, const void *bytes, size_t byte_count,
                         int width, int height, int proxy_width, int proxy_height,
                         uint16_t *pixels, size_t pixel_values);

/* Green samples include 40 horizontal and 40 / step vertical halo pixels per side. */
bool OpenC1FocusResponse(const uint16_t *green, size_t count, int width, int height,
                        int step, int gainShift, int iso, uint16_t *output, size_t capacity);

/* 6720 x 560 high-frequency response to 1000 x 667 monochrome, before JPEG. */
bool OpenC1ReduceEOSRFocus(const uint16_t *response, size_t count, uint8_t *output, size_t capacity);
bool OpenC1ReadEOSRFocus(const char *path, const void *bytes, size_t byte_count,
                       uint8_t *output, size_t capacity);

#endif
