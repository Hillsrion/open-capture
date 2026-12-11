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

/* Full-size Canon EOS R camera-linear RGBA16, in source orientation. */
bool OpenC1DevelopEOSRCameraRGB(const char *path, const void *bytes, size_t byte_count,
                              uint16_t *pixels, size_t pixel_values);

/* Camera-linear RGB16, in source orientation, interleaved R, G, B. */
bool OpenC1ReadSensorProxy(const char *path, const void *bytes, size_t byte_count,
                         int width, int height, int proxy_width, int proxy_height,
                         uint16_t *pixels, size_t pixel_values);

#endif
