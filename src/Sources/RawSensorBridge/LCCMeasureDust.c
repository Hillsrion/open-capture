#include "RawSensorBridge.h"
#include <dispatch/dispatch.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>

// ImageCore 16.7, GenerateDustRemovalModel. A tile owns its central
// 800 x 800 seeds, while their support may extend across the overlap.
#pragma clang fp contract(off)
enum { side = 1000, area = side * side, core = 800, border = 100,
       max_spots = 500, area_limit = 500000 };

typedef struct {
    int x, y, w, h, tile;
    float strength;
    float *gain;
} DustSpot;

typedef struct {
    int count;
    bool severe;
    DustSpot spots[max_spots + 1];
} SpotList;

typedef struct {
    float priority;
    int position;
} Candidate;

typedef struct {
    float score[area], background[area], weight[area], luma[area];
    uint8_t label[area];
    float inside[area], outside[area];
    Candidate *queue;
    int capacity, count;
} DustTile;

static int lesser(int a, int b) { return a < b ? a : b; }
static int greater(int a, int b) { return a > b ? a : b; }

static int reflect(int p, int length) {
    if (p < 1) p = 1 - p;
    return p < length - 1 ? p : 2 * length - 3 - p;
}

// CreateLumaImage_REF, 0x12286d8. Black is subtracted after the
// integer [1 2 1] x [1 2 1] filter, before unsigned conversion to float.
static void make_luma(float *luma, const uint16_t *pixels, int width, int height,
                      int left, int top, unsigned black) {
    int xs[side];
    for (int x = 1; x < side - 1; ++x) xs[x] = reflect(left + x, width);
    for (int y = 1; y < side - 1; ++y) {
        const uint16_t *row = pixels + (size_t)reflect(top + y, height) * width;
        for (int x = 1; x < side - 1; ++x) {
            const uint16_t *p = row + xs[x];
            unsigned sum = p[-width-1] + p[-width+1] + p[width-1] + p[width+1]
                + 2 * (p[-width] + p[width] + p[-1] + p[1]) + 4 * p[0];
            luma[y * side + x] = (float)(((sum + 8) >> 4) - black);
        }
    }
}

// 0x122698c..0x1226b08. Exponentially weighted local linear forecasts.
// The moments advance one pixel after every sample. The first six
// observations bootstrap the fit without attenuation or outlier rejection.
static void predict(DustTile *tile, int start, int step, int next_line) {
    for (int line = 0; line < side; ++line) {
        float value = 0, mass = 1e-6f, slope = 0, first = 0, second = 1e-6f;
        float confidence = 1e-6f;
        int p = start + line * next_line;
        for (int k = 0; k < side - 20; ++k, p += step) {
            float sample = tile->luma[p];
            float estimate = (value * second - slope * first) / (mass * second - first * first);
            if (estimate < 0) estimate = 0;
            tile->background[p] += confidence * estimate;
            tile->weight[p] += confidence;
            float w = 1;
            if (k >= 6) {
                float residual = sample - estimate;
                float scale = (estimate + 1) * (estimate + 1) * 0.000025f;
                w = scale / (residual * residual + scale);
                if (w < 0.01f) w = 0.01f;
                value *= 0.933f;
                mass *= 0.933f;
                slope *= 0.933f;
                first *= 0.933f;
                second *= 0.933f;
                confidence *= 0.933f;
            }
            value += sample * (w * w);
            mass += w * w;
            confidence += w;
            second = (second - (first + first)) + mass;
            first -= mass;
            slope -= value;
        }
    }
}

// ICPP_FilterGauss_32f_C1R, 0x61a52c. The caller supplies the halo.
// Both passes accumulate in increasing sample order without contraction.
static void smooth(float *restrict data, float *restrict scratch, int radius) {
    float kernel[41];
    double sigma = 0.6f * radius, sum = 0;
    for (int i = -radius; i <= radius; ++i) {
        float w = (float)exp(-(i * i) / (2 * sigma * sigma));
        kernel[i + radius] = w;
        sum += w;
    }
    for (int i = 0; i <= 2 * radius; ++i) kernel[i] *= (float)(1 / sum);
    for (int pass = 0; pass < 2; ++pass) {
        const float *source = pass ? scratch : data;
        float *dest = pass ? data : scratch;
        int step = pass ? 1 : side;
        int left = pass ? radius : 0;
        for (int y = radius; y < side - radius; ++y) {
            float *row = dest + y * side;
            memset(row + left, 0, (side - left * 2) * sizeof(float));
            for (int i = -radius; i <= radius; ++i) {
                const float *in = source + y * side + i * step + left;
                for (int x = left; x < side - left; ++x)
                    row[x] += kernel[i + radius] * in[x - left];
            }
        }
    }
}

static bool score_tile(DustTile *tile, int width, int height, int left, int top) {
    memset(tile->background, 0, sizeof(tile->background));
    memset(tile->weight, 0, sizeof(tile->weight));
    predict(tile, 10, 1, side);
    predict(tile, side - 11, -1, side);
    predict(tile, 10 * side, side, 1);
    predict(tile, (side - 11) * side, -side, 1);
    smooth(tile->background, tile->inside, 20);
    smooth(tile->weight, tile->inside, 20);
    for (int y = 21; y < side - 21; ++y)
        for (int i = y * side + 21; i < (y + 1) * side - 21; ++i)
            tile->background[i] /= tile->weight[i];

    int x0 = greater(40, 4 - left), x1 = lesser(side - 40, width - left - 4);
    int y0 = greater(40, 4 - top), y1 = lesser(side - 40, height - top - 4);
    float total = 1e-6f, weighted = 0;
    for (int y = y0; y < y1; ++y) {
        for (int i = y * side + x0; i < y * side + x1; ++i) {
            float delta = fabsf(tile->background[i] - tile->luma[i]);
            weighted += delta * (delta / tile->background[i]);
            total += delta;
        }
    }
    float tolerance = weighted / total + 0.002f;
    if (tolerance > 0.25f) return false;
    for (int y = 1; y < side - 1; ++y) {
        for (int i = y * side + 1; i < (y + 1) * side - 1; ++i) {
            float model = tile->background[i], luma = tile->luma[i];
            float limit = tolerance * model;
            if (luma > model) limit = fmaxf(0, limit * (1.5f * model - luma));
            float delta = fabsf(model - luma);
            tile->score[i] = delta <= limit ? 0 : (delta >= 3 * limit ? 2 : delta / limit - 1);
        }
    }
    smooth(tile->score, tile->inside, 5);
    memset(tile->label, 4, sizeof(tile->label));
    for (int y = y0; y < y1; ++y) {
        for (int i = y * side + x0; i < y * side + x1; ++i) {
            float score = tile->score[i];
            tile->label[i] = score >= 0.75f ? 3 : score >= 0.5f ? 2 : score >= 0.1f ? 1 : 0;
        }
    }
    return true;
}

// Binary max-heap with strict comparison, including the native tie order.
static bool push(DustTile *tile, int p, float priority) {
    if (tile->count == tile->capacity) {
        int capacity = greater(5000, tile->capacity * 2);
        Candidate *queue = realloc(tile->queue, (size_t)capacity * sizeof(Candidate));
        if (!queue) return false;
        tile->queue = queue;
        tile->capacity = capacity;
    }
    int child = tile->count++;
    while (child > 0) {
        int parent = (child - 1) / 2;
        if (tile->queue[parent].priority >= priority) break;
        tile->queue[child] = tile->queue[parent];
        child = parent;
    }
    tile->queue[child] = (Candidate){ priority, p };
    return true;
}

static Candidate pop(DustTile *tile) {
    Candidate *queue = tile->queue;
    Candidate result = queue[0], tail = queue[--tile->count];
    int i = 0;
    while (2 * i + 1 < tile->count) {
        int child = 2 * i + 1;
        if (child + 1 < tile->count && queue[child + 1].priority > queue[child].priority) ++child;
        if (queue[child].priority <= tail.priority) break;
        queue[i] = queue[child];
        i = child;
    }
    queue[i] = tail;
    return result;
}

// Two chamfer scans. A weak pixel fades according to its distances
// to the strong interior and to the exterior of this component.
static void distances(float *d, int x0, int y0, int x1, int y1) {
    for (int step = 1; step >= -1; step -= 2) {
        for (int y = step > 0 ? y0 : y1; y >= y0 && y <= y1; y += step) {
            for (int x = step > 0 ? x0 : x1; x >= x0 && x <= x1; x += step) {
                int i = y * side + x, j = i - step * side;
                float cross = fminf(d[i - step], d[j]) + 1;
                float diagonal = fminf(d[j - 1], d[j + 1]) + 1.414f;
                d[i] = fminf(d[i], fminf(cross, diagonal));
            }
        }
    }
}

static void insert_spot(SpotList *list, DustSpot spot) {
    for (int i = 0; i < list->count;) {
        const DustSpot *prev = &list->spots[i];
        if (prev->tile == spot.tile || prev->x + prev->w <= spot.x || prev->x >= spot.x + spot.w ||
            prev->y + prev->h <= spot.y || prev->y >= spot.y + spot.h) {
            ++i;
            continue;
        }
        if (prev->strength > spot.strength) {
            free(spot.gain);
            return;
        }
        free(prev->gain);
        --list->count;
        memmove(list->spots + i, list->spots + i + 1, (list->count - i) * sizeof(DustSpot));
    }
    int i = list->count++;
    while (i > 0 && list->spots[i - 1].strength <= spot.strength) {
        list->spots[i] = list->spots[i - 1];
        --i;
    }
    list->spots[i] = spot;
    if (list->count > max_spots) free(list->spots[--list->count].gain);
}

static bool component(DustTile *tile, int seed, int left, int top, int id, SpotList *list) {
    int x0 = seed % side, x1 = x0, y0 = seed / side, y1 = y0;
    int strong = 0, weak = 0;
    tile->count = 0;
    if (!push(tile, seed, tile->score[seed])) return false;
    while (tile->count > 0) {
        Candidate best = pop(tile);
        int p = best.position;
        if (best.priority < 0.1f) break;
        if (tile->label[p] > 3) continue;
        if (best.priority > 0.5f) {
            ++strong;
            tile->label[p] = 8;
        } else {
            if (weak >= 2 * strong) break;
            ++weak;
            tile->label[p] = 9;
        }
        int x = p % side, y = p / side;
        x0 = lesser(x0, x); x1 = greater(x1, x);
        y0 = lesser(y0, y); y1 = greater(y1, y);
        float bonus = (best.priority - 0.1f) * 0.25f;
        const int steps[] = {-side, side, -1, 1};
        for (int k = 0; k < 4; ++k) {
            int q = p + steps[k];
            if (tile->label[q] > 3) continue;
            float priority = tile->score[q] + bonus;
            if (priority >= 0.1f && !push(tile, q, priority)) return false;
        }
    }

    int w = x1 + 1 - x0, h = y1 + 1 - y0;
    bool valid = strong >= 5 && w + h <= 400;
    float *gain = NULL;
    if (valid) {
        gain = malloc((size_t)w * h * sizeof(float));
        if (!gain) return false;
        for (int y = y0 - 2; y <= y1 + 2; ++y) {
            for (int i = y * side + x0 - 2; i <= y * side + x1 + 2; ++i) {
                tile->inside[i] = tile->label[i] == 8 ? 0 : 1000;
                tile->outside[i] = (tile->label[i] & 254) == 8 ? 1000 : 0;
            }
        }
        distances(tile->inside, x0, y0, x1, y1);
        distances(tile->outside, x0, y0, x1, y1);
    }
    int saturated = 0;
    float strength = 0;
    for (int y = y0; y <= y1; ++y) {
        for (int x = x0; x <= x1; ++x) {
            int i = y * side + x;
            float g = 1;
            if ((tile->label[i] & 254) == 8) {
                if (valid) {
                    g = (fmaxf(tile->background[i], 0) + 32) / (fmaxf(tile->luma[i], 0) + 32);
                    if (tile->label[i] == 9) {
                        float alpha = tile->outside[i] / (tile->inside[i] + tile->outside[i]);
                        g = g * alpha + (1 - alpha);
                    }
                    saturated += g > 4;
                    strength += fabsf(g - 1);
                }
                tile->label[i] += 2;
            }
            if (valid) gain[(y - y0) * w + x - x0] = g;
        }
    }
    if (strength < 0.5f) free(gain);
    else {
        // 0x1227e88 marks the calibration before overlap suppression.
        if (saturated > 10) list->severe = true;
        insert_spot(list, (DustSpot){left + x0, top + y0, w, h, id, strength, gain});
    }
    return true;
}

static void pack(const DustSpot *spot, uint16_t *record, uint8_t *codes, int cursor) {
    record[0] = spot->x;
    record[1] = spot->y;
    record[2] = spot->w;
    record[3] = spot->h;
    record[4] = (uint16_t)cursor;
    record[5] = cursor >> 16;
    float lo = 0, hi = 0;
    int count = spot->w * spot->h;
    for (int i = 0; i < count; ++i) {
        float value = log2f(fminf(4, fmaxf(0.25f, spot->gain[i]))) * 4096;
        lo = fminf(value, lo);
        hi = fmaxf(value, hi);
        spot->gain[i] = value;
    }
    int step = greater(1, (int)ceilf((hi - lo) / 255));
    while (roundf(hi / step) - roundf(lo / step) > 255) ++step;
    record[6] = (uint16_t)roundf(hi / step);
    record[7] = step;
    for (int i = 0; i < count; ++i) codes[cursor + i] = (uint8_t)(int)roundf(spot->gain[i] / step);
}

// Keep a bounded working set. The expensive predictions are independent.
// Merge in raster order so tile overlaps and equal-strength ties are stable.
enum { workers = 6 };
typedef struct {
    DustTile *tiles;
    const uint16_t *pixels;
    int width, height, columns, first;
    unsigned black;
    bool valid[workers];
} DustBatch;

static void measure_tile(void *context, size_t index) {
    DustBatch *batch = context;
    DustTile *tile = batch->tiles + index;
    int id = batch->first + (int)index;
    int left = (id % batch->columns) * core - border;
    int top = (id / batch->columns) * core - border;
    make_luma(tile->luma, batch->pixels, batch->width, batch->height, left, top, batch->black);
    batch->valid[index] = score_tile(tile, batch->width, batch->height, left, top);
}

bool OpenC1MeasureLCCDust(const uint16_t *pixels, size_t count, int width, int height, uint16_t black,
                          uint16_t *records, size_t *words, uint8_t *codes, size_t *bytes, bool *severe) {
    // At most 500 entries. Including the last region can take the running
    // total past 500000 by at most 200 * 200 samples (w + h <= 400).
    if (!pixels || !records || !words || !codes || !bytes || !severe ||
        width < side || height < side || width > 8192 || height > 8192 ||
        count != (size_t)width * height || *words < 8 * max_spots || *bytes < area_limit + 40000) return false;
    int columns = (width + core - 1) / core;
    int total = columns * ((height + core - 1) / core);
    int slots = lesser(workers, total);
    DustTile *tiles = calloc(slots, sizeof(DustTile));
    if (!tiles) return false;
    DustBatch batch = { tiles, pixels, width, height, columns, 0, black, {false} };
    SpotList list = {0};
    bool success = false;
    for (int first = 0; first < total; first += slots) {
        batch.first = first;
        int n = lesser(slots, total - first);
        dispatch_apply_f(n, DISPATCH_APPLY_AUTO, &batch, measure_tile);
        for (int k = 0; k < n; ++k) {
            if (!batch.valid[k]) continue;
            DustTile *tile = tiles + k;
            int id = first + k, left = (id % columns) * core - border, top = (id / columns) * core - border;
            for (int y = border; y < side - border; ++y) {
                for (int x = border; x < side - border; ++x) {
                    int p = y * side + x;
                    if (tile->label[p] == 3 && !component(tile, p, left, top, id, &list)) goto cleanup;
                }
            }
        }
    }

    int cursor = 0, n = 0;
    while (n < list.count && cursor < area_limit) {
        DustSpot *spot = &list.spots[n];
        pack(spot, records + 8 * n, codes, cursor);
        cursor += spot->w * spot->h;
        ++n;
    }
    *severe = list.severe;
    *words = n * 8;
    *bytes = cursor;
    success = true;
cleanup:
    for (int k = 0; k < slots; ++k) free(tiles[k].queue);
    free(tiles);
    for (int i = 0; i < list.count; ++i) free(list.spots[i].gain);
    return success;
}
