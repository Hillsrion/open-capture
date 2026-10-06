// Isolated arm64 IC_MaskFeather oracle, never linked into the application.
// IC_MaskFeather 0x11d750c: source w0, output x1, radius s0; returns a new handle.
// IC_MaskCreateFromBitmap 0x11d4f68 -> MaskFromImage 0x1252928 reads this scalar view.
#include <dlfcn.h>
#include <errno.h>
#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

#if !defined(__aarch64__) && !defined(__arm64__)
#error "This oracle requires the inspected arm64 ImageCore bitmap ABI"
#endif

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
typedef int (*InitFn)(void);
typedef int (*BitmapFn)(const BitmapView *, uint32_t *);
typedef int (*FeatherFn)(uint32_t, uint32_t *, float);
typedef int (*SampleFn)(uint32_t, int, int, int *);
typedef int (*FreeFn)(uint32_t);

#define LOAD(name, type) \
    type name = (type)dlsym(library, #name); \
    if (!name) { fprintf(stderr, "Missing symbol: %s\n", #name); return 2; }
#define REQUIRE(call) \
    do { int code = (call); if (code) { \
        fprintf(stderr, "%s failed: %d\n", #call, code); goto cleanup; \
    } } while (0)

int main(int argc, char **argv) {
    if (argc != 7) {
        fprintf(stderr, "Usage: %s ImageCore input.gray output.gray width height radius\n", argv[0]);
        return 2;
    }
    char *end;
    errno = 0;
    long width = strtol(argv[4], &end, 10);
    if (errno || *end || end == argv[4] || width < 1 || width > 2048) return 2;
    long height = strtol(argv[5], &end, 10);
    if (errno || *end || end == argv[5] || height < 1 || height > 2048) return 2;
    float radius = strtof(argv[6], &end);
    if (errno || *end || end == argv[6] || !isfinite(radius) || radius < 0 || radius > 100) return 2;
    size_t count = (size_t)width * (size_t)height;
    void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!library) { fprintf(stderr, "%s\n", dlerror()); return 2; }
    LOAD(IC_StaticInit, InitFn);
    LOAD(IC_MaskCreateFromBitmap, BitmapFn);
    LOAD(IC_MaskFeather, FeatherFn);
    LOAD(IC_MaskSampleInt, SampleFn);
    LOAD(IC_MaskFree, FreeFn);
    uint8_t *input = malloc(count), *output = malloc(count);
    uint32_t source = 0, feathered = 0;
    FILE *file = NULL;
    int result = 1;
    if (!input || !output) goto cleanup;
    file = fopen(argv[2], "rb");
    if (!file || fread(input, 1, count, file) != count || fgetc(file) != EOF || ferror(file)) goto cleanup;
    fclose(file); file = NULL;
    REQUIRE(IC_StaticInit());
    BitmapView view = {0};
    view.outerWidth = view.width = (int32_t)width;
    view.outerHeight = view.height = (int32_t)height;
    view.format = 12; view.stride = (uint64_t)width; view.pixels = input;
    REQUIRE(IC_MaskCreateFromBitmap(&view, &source));
    REQUIRE(IC_MaskFeather(source, &feathered, radius));
    if (!feathered || feathered == source) goto cleanup;
    for (int y = 0; y < height; y++) for (int x = 0; x < width; x++) {
        int before = -1, after = -1;
        REQUIRE(IC_MaskSampleInt(source, x, y, &before));
        REQUIRE(IC_MaskSampleInt(feathered, x, y, &after));
        if (before != input[y * width + x] || after < 0 || after > 255) goto cleanup;
        output[y * width + x] = (uint8_t)after;
    }
    // Never overwrite output, nor alter the input, original app or any database.
    file = fopen(argv[3], "wbx");
    if (!file || fwrite(output, 1, count, file) != count) goto cleanup;
    int code = fclose(file); file = NULL;
    if (code) goto cleanup;
    printf("feather radius=%g width=%ld height=%ld pixels=%zu source=unchanged\n", radius, width, height, count);
    result = 0;
cleanup:
    if (file) fclose(file);
    if (feathered && feathered != source) IC_MaskFree(feathered);
    if (source) IC_MaskFree(source);
    free(input); free(output);
    // Native engine owns global threads/state; leave the framework loaded until exit.
    return result;
}
