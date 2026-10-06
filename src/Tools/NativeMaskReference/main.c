// Optional reference oracle, never linked into the reconstructed app.
// Proven arm64 ImageCore ABI: create 0x11d4d40, fill 0x11d68b4,
// save/load64 0x11d8868/0x11d8228, userdata 0x11d7d14/0x11d7f04,
// next 0x11d902c, constant/sample 0x11d7ad4/0x11d7318.
#include <dlfcn.h>
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if !defined(__aarch64__) && !defined(__arm64__)
#error "This reference oracle requires the inspected arm64 ImageCore bitmap ABI"
#endif

typedef int (*InitFn)(void);
typedef int (*CreateFn)(uint32_t, uint32_t, uint32_t *);
typedef int (*HandleFn)(uint32_t);
typedef int (*NextFn)(uint32_t, uint32_t *);
typedef int (*SetFn)(uint32_t, uint32_t, uint64_t, const void *);
typedef int (*GetFn)(uint32_t, uint32_t, uint64_t *, uint64_t, void *);
typedef int (*SaveFn)(uint64_t *, void **, uint32_t, uint32_t);
typedef int (*SaveFreeFn)(void *);
typedef int (*LoadFn)(uint64_t, void *, uint32_t *, uint32_t);
typedef int (*ConstantFn)(uint32_t, int *, float *);
typedef int (*SampleFn)(uint32_t, int, int, int *);

// Read-only bitmap view: IC_MaskCreateFromBitmap (0x11d4f68) -> MaskFromImage
// (0x1252928) reads scalar fields only. Not an owned/private CImageBuffer object.
typedef struct {
    uint8_t reserved[0x10];
    int32_t outerWidth, outerHeight, originX, originY, width, height;
    uint32_t format, reserved2;
    uint64_t capacity, stride;
    const uint8_t *pixels;
} BitmapView;
_Static_assert(offsetof(BitmapView, width) == 0x20, "width ABI");
_Static_assert(offsetof(BitmapView, stride) == 0x38, "stride ABI");
_Static_assert(offsetof(BitmapView, pixels) == 0x40, "pixels ABI");
typedef int (*BitmapFn)(const BitmapView *, uint32_t *);

static uint8_t patternPixel(int x, int y) {
    return (uint8_t)(x * 17 + y * 29 + (x / 16) * 23 + (y / 16) * 37);
}

#define LOAD(name, type) \
    type name = (type)dlsym(library, #name); \
    if (!name) { fprintf(stderr, "Missing native symbol: %s\n", #name); return 2; }
#define REQUIRE(call) \
    do { int code = (call); if (code) { \
        fprintf(stderr, "%s failed: %d\n", #call, code); goto cleanup; \
    } } while (0)

int main(int argc, char **argv) {
    if (argc < 4) {
        fprintf(stderr, "Usage: %s ImageCore generate-empty|generate-filled|generate-pattern|generate-edge output\n"
                        "       %s ImageCore check-empty|check-filled|check-pattern|check-edge input UUID...\n", argv[0], argv[0]);
        return 2;
    }
    int edge = !strcmp(argv[2], "generate-edge") || !strcmp(argv[2], "check-edge");
    int pattern = edge || !strcmp(argv[2], "generate-pattern") || !strcmp(argv[2], "check-pattern");
    int generate = !strcmp(argv[2], "generate-empty") || !strcmp(argv[2], "generate-filled") || !strcmp(argv[2], "generate-pattern") || !strcmp(argv[2], "generate-edge");
    int check = !strcmp(argv[2], "check-empty") || !strcmp(argv[2], "check-filled") || !strcmp(argv[2], "check-pattern") || !strcmp(argv[2], "check-edge");
    int filled = !strcmp(argv[2], "generate-filled") || !strcmp(argv[2], "check-filled");
    if ((!generate && !check) || (generate && argc != 4) || (check && argc < 5)) return 2;
    int width = pattern ? (edge ? 65 : 128) : 8;
    int height = pattern ? (edge ? 70 : 128) : 8;
    void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!library) { fprintf(stderr, "%s\n", dlerror()); return 2; }
    LOAD(IC_StaticInit, InitFn);
    LOAD(IC_MaskCreate, CreateFn);
    LOAD(IC_MaskCreateFromBitmap, BitmapFn);
    LOAD(IC_MaskFill, NextFn);
    LOAD(IC_MaskFree, HandleFn);
    LOAD(IC_GetNextMask, NextFn);
    LOAD(IC_MaskSetDataBlock64, SetFn);
    LOAD(IC_MaskGetDataBlock64, GetFn);
    LOAD(IC_MaskSave64, SaveFn);
    LOAD(IC_MaskSaveFree, SaveFreeFn);
    LOAD(IC_MaskLoad64, LoadFn);
    LOAD(IC_MaskIsConstant, ConstantFn);
    LOAD(IC_MaskSampleInt, SampleFn);
    // Keep ImageCore loaded until process exit; it owns global threads/state.
    uint32_t mask = 0, created = 0;
    uint64_t size = 0;
    void *bytes = NULL;
    int nativeAllocation = 0, result = 1;
    FILE *file = NULL;
    const char *seed = "11111111-1111-4111-8111-111111111111";
    REQUIRE(IC_StaticInit());
    if (generate) {
        if (pattern) {
            uint8_t pixels[128 * 128];
            for (int y = 0; y < height; y++) for (int x = 0; x < width; x++) {
                pixels[y * width + x] = patternPixel(x, y);
            }
            BitmapView view = {0};
            view.outerWidth = view.width = width;
            view.outerHeight = view.height = height;
            view.format = 12; view.stride = (uint64_t)width; view.pixels = pixels;
            REQUIRE(IC_MaskCreateFromBitmap(&view, &created));
        } else {
            REQUIRE(IC_MaskCreate(8, 8, &created));
        }
        REQUIRE(IC_MaskSetDataBlock64(created, 0, strlen(seed), seed));
        if (filled) {
            // IC_MaskFill returns a NEW handle, not an in-place float fill.
            REQUIRE(IC_MaskFill(created, &mask));
            REQUIRE(IC_MaskFree(created));
            created = 0;
        } else { mask = created; created = 0; }
        REQUIRE(IC_MaskSave64(&size, &bytes, mask, 0));
        nativeAllocation = 1;
        REQUIRE(IC_MaskFree(mask));
        mask = 0;
        REQUIRE(IC_MaskLoad64(size, bytes, &mask, 0));
    } else {
        file = fopen(argv[3], "rb");
        if (!file || fseek(file, 0, SEEK_END)) goto cleanup;
        long length = ftell(file);
        // Synthetic oracle inputs are small; bound hostile accidental inputs.
        if (length <= 0 || length > 64 * 1024 * 1024 || fseek(file, 0, SEEK_SET)) goto cleanup;
        size = (uint64_t)length;
        bytes = malloc((size_t)size);
        if (!bytes || fread(bytes, 1, (size_t)size, file) != size) goto cleanup;
        fclose(file); file = NULL;
        REQUIRE(IC_MaskLoad64(size, bytes, &mask, 0));
    }
    unsigned count = 0;
    while (mask) {
        if (count >= (generate ? 1U : (unsigned)(argc - 4))) goto cleanup;
        char uuid[37] = {0};
        uint64_t length = 0;
        int constant = 0;
        float value = -1;
        REQUIRE(IC_MaskGetDataBlock64(mask, 0, &length, 36, uuid));
        const char *expected = generate ? seed : argv[4 + count];
        if (length != 36 || strcmp(uuid, expected)) {
            fprintf(stderr, "Wrong UUID: %s, expected %s\n", uuid, expected); goto cleanup;
        }
        REQUIRE(IC_MaskIsConstant(mask, &constant, &value));
        if (pattern ? constant != 0 : (constant != 1 || value != (filled ? 1.0f : 0.0f))) goto cleanup;
        // Check every pixel, not just a successful load or one representative sample.
        for (int y = 0; y < height; y++) for (int x = 0; x < width; x++) {
            int sample = -1;
            REQUIRE(IC_MaskSampleInt(mask, x, y, &sample));
            int expectedSample = pattern ? patternPixel(x, y) : (filled ? 255 : 0);
            if (sample != expectedSample) {
                fprintf(stderr, "Wrong pixel (%d,%d): %d, expected %d\n", x, y, sample, expectedSample);
                goto cleanup;
            }
        }
        printf("mask[%u] uuid=%s isConstant=%d coverage=%g pixels=%d\n", count, uuid, constant, value, width * height);
        uint32_t next = 0;
        REQUIRE(IC_GetNextMask(mask, &next));
        REQUIRE(IC_MaskFree(mask));
        mask = next;
        count++;
    }
    if (count != (generate ? 1U : (unsigned)(argc - 4))) goto cleanup;
    if (generate) {
        // Never overwrite an existing file; no writes to original apps or databases.
        file = fopen(argv[3], "wbx");
        if (!file || fwrite(bytes, 1, (size_t)size, file) != size) goto cleanup;
        int code = fclose(file); file = NULL;
        if (code) goto cleanup;
    }
    printf("verified masks=%u bytes=%llu\n", count, (unsigned long long)size);
    result = 0;
cleanup:
    if (file) fclose(file);
    // Free every linked handle, including those not verified after a failure.
    while (mask) {
        uint32_t next = 0;
        if (IC_GetNextMask(mask, &next)) next = 0;
        IC_MaskFree(mask); mask = next;
    }
    if (created) IC_MaskFree(created);
    if (bytes) {
        if (nativeAllocation) IC_MaskSaveFree(bytes);
        else free(bytes);
    }
    return result;
}
