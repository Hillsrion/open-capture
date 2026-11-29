// Isolated, synthetic-only oracle for the UUID-pinned public ImageCore POD ABI.
// See GEOMETRY_NOTES.md for original layout, initializer, and ownership proof.
#include <dlfcn.h>
#include <mach-o/loader.h>
#include <math.h>
#include <signal.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <unistd.h>

#if !defined(__aarch64__) && !defined(__arm64__)
#error "Requires the inspected arm64 ImageCore ABI"
#endif

enum {
    SETTINGS_SIZE = 0x12af0, RAW_SIZE = 0xebb4, PIXEL_SIZE = 0xebbc,
    ROTATION = 0xebc4, FLIP = 0xebc8, KEYSTONE = 0xebd8,
    CLIPPING = 0xebf4, LENS_GEOMETRY = 0x10140, FILM_REF = 0x11aa8,
    CROP_RELATIVE = 0x12acc, CROP_X = 0x12ad0, CROP_Y = 0x12ad4,
    CROP_W = 0x12ad8, CROP_H = 0x12adc, SCALE = 0x12ae0,
    SCALE_VIEW = 0x12ae4, LAYER0_HANDLE = 0x264, LAYER0_OPACITY = 0x268,
    // AppCoreShared fills slot i at 0x264 + i*0xca0 (handle) and 0x268 + i*0xca0
    // (opacity), in layer order, skipping disabled layers, for at most 16 layers.
    LAYER_STRIDE = 0xca0, LAYER_SLOTS = 16
};

// Incomplete public C POD, NOT IC_ProcessSettingsEx or a private C++ object.
typedef struct IC_ProcessSettings ICSettings;
typedef struct { float x, y; } Point;
typedef struct { float x, y, w, h; } Box;
typedef int (*InitFn)(void);
typedef int (*DefaultsFn)(ICSettings *);
typedef int (*MapFn)(ICSettings *, int32_t, int32_t, Point, Point *);
typedef int (*SizeFn)(ICSettings *, int32_t, int32_t, Point *);
typedef int (*LimitFn)(const ICSettings *, const Box *, int32_t, int32_t, Box *);
typedef struct IC_ImageFile ICImageFile;
typedef struct IC_Bitmap ICBitmap;
typedef struct {
    uint32_t type, options;
    int32_t id;
    Point source, destination;
} Arrow;
typedef struct {
    int32_t (*loadConfig)(const char *);
    ICImageFile *(*createSource)(const char *, const char *);
    void (*releaseSource)(ICImageFile *);
    int32_t (*createProcessor)(const char *);
    int32_t (*setSource)(int32_t, ICImageFile *, const char *, int32_t);
    int32_t (*releaseProcessor)(int32_t);
    ICBitmap *(*createBitmap)(int32_t, int32_t, int32_t);
    void (*releaseBitmap)(ICBitmap *);
    int32_t (*width)(ICBitmap *);
    int32_t (*height)(ICBitmap *);
    int32_t (*stride)(ICBitmap *);
    int32_t (*format)(ICBitmap *);
    unsigned char *(*data)(ICBitmap *);
    // x4 and x5 are unused by this pinned export. Supply zero in both.
    int32_t (*process)(int32_t, const ICSettings *, int32_t, ICBitmap *, uintptr_t, uintptr_t, int32_t);
    int32_t (*createMask)(ICBitmap *, uint32_t *);
    int32_t (*freeMask)(uint32_t);
    int32_t (*saveMask)(uint64_t *, void **, uint32_t, uint32_t);
    int32_t (*setMaskData)(uint32_t, uint32_t, uint64_t, const void *);
    int32_t (*setNextMask)(uint32_t, uint32_t);
    int32_t (*loadMask)(uint64_t, void *, uint32_t *, uint32_t);
    int32_t (*freeSavedMask)(void *);
    int32_t (*updateCover)(uint32_t, ICImageFile *);
    int32_t (*setCover)(uint32_t, uint32_t *, uint32_t);
    int32_t (*coverType)(uint32_t, uint32_t *);
    int32_t (*insertArrow)(uint32_t, uint32_t *, uint32_t, Point, Point, int32_t *);
    int32_t (*deleteArrow)(uint32_t, uint32_t *, int32_t);
    int32_t (*placeArrow)(uint32_t, uint32_t *, int32_t, Point, Point, uint32_t);
    int32_t (*getArrow)(uint32_t, uint32_t, Arrow *, uint32_t *);
    int32_t (*sampleMask)(uint32_t, int32_t, int32_t, int32_t *);
    int32_t (*beginPath)(uint32_t, uint32_t, ICImageFile *, const void *, const ICSettings *, int32_t);
    int32_t (*drawPath)(uint32_t, int32_t, int32_t, const float *, const int32_t *,
                        const int32_t *, const int32_t *, int32_t *);
    int32_t (*endPath)(uint32_t);
    int32_t (*getNextMask)(uint32_t, uint32_t *);
    int32_t (*composeMask)(uint32_t, uint32_t *, const void *);
    int32_t (*buildComposite)(const uint32_t *, int32_t, uint32_t *);
    int32_t (*rasterizeMask)(uint32_t, uint32_t *);
} BitmapAPI;
typedef struct ICSegmentationSession ICSegmentationSession;
typedef struct ICSegmentationMask ICSegmentationMask;
// IC_SegmentationMaskGetBounds returns the four int32s packed into x0/x1.
typedef struct { int32_t x, y, w, h; } ICRect;
_Static_assert(sizeof(ICRect) == 16 && _Alignof(ICRect) == 4, "packed bounds POD");
typedef struct {
    ICSegmentationSession *(*sessionCreate)(const ICSettings *);
    int32_t (*sessionPreflight)(ICSegmentationSession *, int32_t, int32_t);
    int32_t (*sessionIsReady)(ICSegmentationSession *, int32_t);
    int32_t (*findAtPoint)(ICSegmentationSession *, ICSegmentationMask **, float, float);
    int32_t (*findFromRectangle)(ICSegmentationSession *, ICSegmentationMask **,
                                  float, float, float, float);
    int32_t (*findSubject)(ICSegmentationSession *, int32_t, int32_t, ICSegmentationMask **);
    int32_t (*findSkin)(ICSegmentationSession *, int32_t, const void *, ICSegmentationMask **);
    ICRect (*maskBounds)(ICSegmentationMask *);
    int32_t (*maskTouching)(ICSegmentationMask *);
    ICBitmap *(*maskBitmap)(ICSegmentationMask *);
    ICBitmap *(*maskFullBitmap)(ICSegmentationMask *);
    int32_t (*maskRefine)(ICSegmentationMask *, ICBitmap **, ICImageFile *, const ICSettings *,
                          uint64_t, uint64_t);
    void (*maskFree)(ICSegmentationMask *);
    int32_t (*sessionTerminate)(ICSegmentationSession *);
    void (*sessionFree)(ICSegmentationSession *);
} SegmentationAPI;
typedef struct {
    InitFn init;
    DefaultsFn defaults;
    MapFn raw, canvas;
    SizeFn size;
    LimitFn limit;
    BitmapAPI bitmap;
    SegmentationAPI seg;
} API;

_Static_assert(sizeof(Point) == 8 && _Alignof(Point) == 4, "two-float HFA");
_Static_assert(sizeof(Box) == 16 && _Alignof(Box) == 4, "crop box POD");
_Static_assert(sizeof(int32_t) == 4 && sizeof(void *) == 8, "arm64 POD ABI");
_Static_assert(sizeof(Arrow) == 28 && offsetof(Arrow, source) == 12 &&
               offsetof(Arrow, destination) == 20, "Cover GetInfo POD");

static void require(int ok, const char *message) {
    if (!ok) { fprintf(stderr, "FAIL: %s\n", message); exit(1); }
}

static int inspected(const struct mach_header_64 *h) {
    const unsigned char uuid[16] = {
        0xdf, 0xac, 0xe8, 0xcc, 0x18, 0x9a, 0x35, 0x59,
        0xbf, 0x5b, 0xa7, 0xa6, 0x52, 0xff, 0xcb, 0xbb
    };
    if (!h || h->magic != MH_MAGIC_64 || h->cputype != CPU_TYPE_ARM64 ||
        h->sizeofcmds > 1024 * 1024) return 0;
    const unsigned char *p = (const unsigned char *)(h + 1);
    size_t left = h->sizeofcmds;
    int found = 0;
    for (uint32_t i = 0; i < h->ncmds; ++i) {
        if (left < sizeof(struct load_command)) return 0;
        const struct load_command *c = (const struct load_command *)p;
        if (c->cmdsize < sizeof(*c) || c->cmdsize > left) return 0;
        if (c->cmd == LC_UUID) {
            if (found || c->cmdsize != sizeof(struct uuid_command) ||
                memcmp(((const struct uuid_command *)p)->uuid, uuid, 16)) return 0;
            found = 1;
        }
        left -= c->cmdsize;
        p += c->cmdsize;
    }
    return found && !left;
}

static void *symbol(void *lib, const void *base, const char *name, uintptr_t offset) {
    void *p = dlsym(lib, name);
    Dl_info info = {0};
    require(p && dladdr(p, &info) && info.dli_fbase == base &&
            (uintptr_t)p - (uintptr_t)base == offset, "missing/foreign/moved export");
    return p;
}

static API load(const char *path, int limitCrop, int bitmapControl, int brushControl,
               int segmentationControl) {
    void *lib = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (!lib) { fprintf(stderr, "%s\n", dlerror()); exit(1); }
    void *init = dlsym(lib, "IC_StaticInit");
    Dl_info info = {0};
    require(init && dladdr(init, &info) && inspected(info.dli_fbase),
            "requires arm64 LC_UUID DFACE8CC-189A-3559-BF5B-A7A652FFCBBB");
    void *base = info.dli_fbase;
    API api = {
        (InitFn)symbol(lib, base, "IC_StaticInit", 0x11bac24),
        (DefaultsFn)symbol(lib, base, "IC_GetDefaultProcessSettings", 0x11bcb94),
        (MapFn)symbol(lib, base, "IC_Raw2Canvas", 0x11d08a0),
        (MapFn)symbol(lib, base, "IC_Canvas2Raw", 0x11d09e4),
        (SizeFn)symbol(lib, base, "IC_CanvasSize", 0x11d0308),
        limitCrop ? (LimitFn)symbol(lib, base, "IC_LimitCropSize", 0x11d0b28) : NULL,
        {0}, {0}
    };
    if (segmentationControl) {
#define SEGBIND(field, name, offset) api.seg.field = (__typeof__(api.seg.field))symbol(lib, base, name, offset)
        SEGBIND(sessionCreate, "IC_SegmentationSessionCreateV1", 0x11e173c);
        SEGBIND(sessionPreflight, "IC_SegmentationSessionPreflight", 0x11e21c4);
        SEGBIND(sessionIsReady, "IC_SegmentationSessionIsReady", 0x11e2558);
        SEGBIND(findAtPoint, "IC_SegmentationSessionFindMaskAtPoint", 0x11e25ec);
        SEGBIND(findFromRectangle, "IC_SegmentationSessionFindMaskFromRectangle", 0x11e2964);
        SEGBIND(findSkin, "IC_SegmentationSessionFindMaskForSkinV1", 0x11e2cf4);
        SEGBIND(findSubject, "IC_SegmentationSessionFindMaskForSubjectV1", 0x11e315c);
        SEGBIND(maskBounds, "IC_SegmentationMaskGetBounds", 0x11e13fc);
        SEGBIND(maskTouching, "IC_SegmentationMaskIsTouchingEdge", 0x11e1544);
        SEGBIND(maskBitmap, "IC_SegmentationMaskGetBitmap", 0x11e14d0);
        SEGBIND(maskFullBitmap, "IC_SegmentationMaskCreateFullResolutionBitmap", 0x11e15d4);
        SEGBIND(maskRefine, "IC_SegmentationMaskRefine", 0x11e35d0);
        SEGBIND(maskFree, "IC_SegmentationMaskFree", 0x11e1668);
        SEGBIND(sessionTerminate, "IC_SegmentationSessionTerminate", 0x11e1e24);
        SEGBIND(sessionFree, "IC_SegmentationSessionFree", 0x11e3558);
#undef SEGBIND
    }
    if (bitmapControl || brushControl) {
#define BIND(field, name, offset) api.bitmap.field = (__typeof__(api.bitmap.field))symbol(lib, base, name, offset)
        BIND(loadConfig, "IC_LoadConfigFile", 0x11bc610);
        BIND(createSource, "ICIF_Create", 0x11c6c30);
        BIND(releaseSource, "ICIF_Release", 0x11c70d0);
        BIND(createProcessor, "ICP_Create", 0x11c7a24);
        BIND(setSource, "ICP_SetSource", 0x11c8050);
        BIND(releaseProcessor, "ICP_Release", 0x11c7f38);
        BIND(createBitmap, "ICB_CreateAlloc", 0x11d0ee0);
        BIND(releaseBitmap, "ICB_Release", 0x11d0fa8);
        BIND(width, "ICB_GetWidth", 0x11d13d8);
        BIND(height, "ICB_GetHeight", 0x11d1450);
        BIND(stride, "ICB_GetStride", 0x11d11d8);
        BIND(format, "ICB_GetPixelFormat", 0x11d1250);
        BIND(data, "ICB_GetData", 0x11d12c8);
        BIND(process, "ICP_ProcessToBitmap", 0x11c87e8);
        BIND(createMask, "IC_MaskCreateFromBitmap", 0x11d4f68);
        BIND(freeMask, "IC_MaskFree", 0x11d521c);
        BIND(saveMask, "IC_MaskSave64", 0x11d8868);
        BIND(setMaskData, "IC_MaskSetDataBlock64", 0x11d7d14);
        BIND(setNextMask, "IC_SetNextMask", 0x11d8720);
        BIND(loadMask, "IC_MaskLoad64", 0x11d8228);
        BIND(freeSavedMask, "IC_MaskSaveFree", 0x11d8f0c);
        BIND(updateCover, "IC_MaskCoverUpdate", 0x11db134);
        BIND(setCover, "IC_MaskCoverSetType", 0x11d9c68);
        BIND(coverType, "IC_MaskCoverGetType", 0x11d9ac0);
        BIND(insertArrow, "IC_MaskCoverArrowsInsert", 0x11da198);
        BIND(deleteArrow, "IC_MaskCoverArrowsDelete", 0x11da560);
        BIND(placeArrow, "IC_MaskCoverArrowsSetPlacement", 0x11da9e8);
        BIND(getArrow, "IC_MaskCoverArrowsGetInfo", 0x11da068);
        BIND(sampleMask, "IC_MaskSampleInt", 0x11d7318);
        BIND(getNextMask, "IC_GetNextMask", 0x11d902c);
        BIND(composeMask, "IC_MaskCompositionSet", 0x11dd43c);
        BIND(buildComposite, "IC_MaskCompositeBuild", 0x11dc744);
        BIND(rasterizeMask, "IC_MaskRasterize", 0x11dd8d8);
        if (brushControl) {
            BIND(beginPath, "IC_MaskBeginPath", 0x11d625c);
            BIND(drawPath, "IC_MaskDrawPath", 0x11d639c);
            BIND(endPath, "IC_MaskEndPath", 0x11d64f4);
        }
#undef BIND
    }
    // Match existing StaticInit tools: no patching, no dlclose of live globals.
    return api;
}

typedef struct {
    unsigned char *mapping, *accessible, *data;
    size_t mapped, rounded, size;
} Guard;

static Guard guarded(size_t size, int atEnd) {
    long page = sysconf(_SC_PAGESIZE);
    require(page > 0 && size > 0 && size <= SETTINGS_SIZE, "guard size");
    size_t rounded = ((size + (size_t)page - 1) / (size_t)page) * (size_t)page;
    size_t mapped = rounded + 2 * (size_t)page;
    unsigned char *p = mmap(NULL, mapped, PROT_NONE, MAP_ANON | MAP_PRIVATE, -1, 0);
    require(p != MAP_FAILED, "guard allocation");
    Guard g = {p, p + page, p + page, mapped, rounded, size};
    require(!mprotect(g.accessible, rounded, PROT_READ | PROT_WRITE), "guard protection");
    memset(g.accessible, 0xa5, rounded);
    if (atEnd) g.data += rounded - size;
    require(!((uintptr_t)g.data % 8), "POD alignment");
    return g;
}

static void protect(const Guard *g, int writable) {
    require(!mprotect(g->accessible, g->rounded,
                      PROT_READ | (writable ? PROT_WRITE : 0)), "POD protection");
}

static void check(const Guard *g) {
    for (const unsigned char *p = g->accessible; p < g->data; ++p)
        require(*p == 0xa5, "write before logical buffer");
    for (const unsigned char *p = g->data + g->size;
         p < g->accessible + g->rounded; ++p)
        require(*p == 0xa5, "write after logical buffer");
}

static void release(Guard *g) {
    check(g);
    require(!munmap(g->mapping, g->mapped), "guard release");
}

static void put(void *data, size_t off, const void *value, size_t size) {
    require(off <= SETTINGS_SIZE && size <= SETTINGS_SIZE - off, "field write bounds");
    memcpy((unsigned char *)data + off, value, size);
}

static void integer(void *p, size_t off, int32_t n) { put(p, off, &n, sizeof(n)); }
static void real(void *p, size_t off, float n) { put(p, off, &n, sizeof(n)); }

static int zeros(const unsigned char *p, size_t n) {
    for (size_t i = 0; i < n; ++i) if (p[i]) return 0;
    return 1;
}

static void defaults(API api, unsigned char *out, int edge) {
    Guard g = guarded(SETTINGS_SIZE, edge);
    // Different poison proves the exported initializer defines all POD bytes.
    memset(g.data, edge ? 0x3c : 0xc3, SETTINGS_SIZE);
    require(!api.defaults((ICSettings *)g.data), "default settings status");
    check(&g);
    for (size_t i = 0; i < 16; ++i)
        require(zeros(g.data + 0x10 + i * 32, 8), "default overlay pointer is nonnull");
    require(zeros(g.data + FILM_REF, 8), "default film curve requires ownership");
    float amount;
    int32_t clipping;
    memcpy(&amount, g.data + KEYSTONE + 0x14, 4);
    memcpy(&clipping, g.data + CLIPPING, 4);
    require(zeros(g.data + KEYSTONE, 0x14) && amount == 100 &&
            zeros(g.data + KEYSTONE + 0x18, 4), "unexpected default keystone");
    require(zeros(g.data + LENS_GEOMETRY, 12), "default lens geometry not disabled");
    require(clipping == 1, "unexpected default canvas clipping");
    memcpy(out, g.data, SETTINGS_SIZE);
    release(&g);
}

typedef struct {
    const char *name;
    int32_t w, h, flip, crop, capture;
    float rotation, scale;
} Case;

static const Case cases[] = {
    {"identity-640x480", 640, 480, 0, 0, 0, 0, 1},
    {"identity-3x2", 3, 2, 0, 0, 0, 0, 1},
    {"identity-65x70", 65, 70, 0, 0, 0, 0, 1},
    {"stored-crop-absolute", 640, 480, 0, 1, 0, 0, 1},
    {"stored-crop-relative", 640, 480, 0, 2, 0, 0, 1},
    {"capture-window", 640, 480, 0, 0, 1, 0, 1},
    {"scale-half", 640, 480, 0, 0, 0, 0, 0.5f},
    {"rotate-90", 640, 480, 0, 0, 0, 90, 1},
    {"rotate-minus90", 640, 480, 0, 0, 0, -90, 1},
    {"rotate-180", 640, 480, 0, 0, 0, 180, 1},
    {"rotate-270", 640, 480, 0, 0, 0, 270, 1},
    {"rotate-17.5", 640, 480, 0, 0, 0, 17.5f, 1},
    {"flip-1", 640, 480, 1, 0, 0, 0, 1},
    {"flip-2", 640, 480, 2, 0, 0, 0, 1},
    {"rotate-90-flip-1", 640, 480, 1, 0, 0, 90, 1},
    {"rotate-90-flip-2", 640, 480, 2, 0, 0, 90, 1}
};

static void configure(unsigned char *p, const Case *c) {
    integer(p, RAW_SIZE, c->w); integer(p, RAW_SIZE + 4, c->h);
    real(p, PIXEL_SIZE, 1); real(p, PIXEL_SIZE + 4, 1);
    real(p, ROTATION, c->rotation); integer(p, FLIP, c->flip);
    real(p, SCALE, c->scale); real(p, SCALE_VIEW, 1);
    if (c->crop) {
        integer(p, CROP_RELATIVE, c->crop == 2);
        real(p, CROP_X, c->crop == 2 ? 0.4f : 256);
        real(p, CROP_Y, c->crop == 2 ? 0.6f : 288);
        real(p, CROP_W, c->crop == 2 ? 0.5f : 320);
        real(p, CROP_H, c->crop == 2 ? 0.5f : 240);
    }
    if (c->capture) {
        integer(p, 0, 80); integer(p, 4, 560);
        integer(p, 8, 60); integer(p, 12, 420);
    }
}

static Point mapping(MapFn fn, Guard *settings, Guard *output, Point input) {
    memset(output->data, 0xcc, sizeof(Point));
    require(!fn((ICSettings *)settings->data, 0, 0, input, (Point *)output->data),
            "coordinate export status");
    check(settings); check(output);
    Point result;
    memcpy(&result, output->data, sizeof(result));
    require(isfinite(result.x) && isfinite(result.y), "nonfinite coordinate");
    return result;
}

static void runCase(API api, const unsigned char *seed, const Case *c, int edge) {
    Guard s = guarded(SETTINGS_SIZE, edge), out = guarded(sizeof(Point), edge);
    memcpy(s.data, seed, SETTINGS_SIZE);
    configure(s.data, c);
    unsigned char *before = malloc(SETTINGS_SIZE);
    require(before != NULL, "snapshot allocation");
    memcpy(before, s.data, SETTINGS_SIZE);
    // Width/height 0 skip the public wrapper's raw-size store: physically read-only.
    protect(&s, 0);
    require(!api.size((ICSettings *)s.data, 0, 0, (Point *)out.data), "canvas size status");
    Point size;
    memcpy(&size, out.data, sizeof(size));
    check(&out); check(&s);
    require(isfinite(size.x) && isfinite(size.y) && size.x > 0 && size.y > 0, "canvas size");
    printf("{\"case\":\"%s\",\"edge\":%d,\"rawSize\":[%d,%d],\"canvasSize\":[%.9g,%.9g],"
           "\"rotation\":%.9g,\"flip\":%d,\"scale\":%.9g}\n",
           c->name, edge, c->w, c->h, size.x, size.y, c->rotation, c->flip, c->scale);
    // Reproduce only the statically proven transformer bridge, not GUI hit testing.
    const Point viewer = {size.x * 0.2f, size.y * 0.3f};
    const Point coreCanvas = {viewer.x, size.y - viewer.y};
    Point viewerRaw = mapping(api.canvas, &s, &out, coreCanvas);
    Point coreBack = mapping(api.raw, &s, &out, viewerRaw);
    require(fabsf(coreBack.x - coreCanvas.x) <= 0.001f &&
            fabsf(coreBack.y - coreCanvas.y) <= 0.001f, "viewer bridge round trip");
    printf("{\"case\":\"%s\",\"edge\":%d,\"viewerInput\":[%.9g,%.9g],"
           "\"coreCanvasInput\":[%.9g,%.9g],\"rawShouldFlipFalse\":[%.9g,%.9g]}\n",
           c->name, edge, viewer.x, viewer.y, coreCanvas.x, coreCanvas.y,
           viewerRaw.x, viewerRaw.y);
    const Point points[] = {
        {0, 0}, {(float)c->w, 0}, {0, (float)c->h}, {(float)c->w, (float)c->h},
        {c->w * 0.5f, c->h * 0.5f}, {c->w * 0.2f, c->h * 0.3f},
        {0.25f, 0.75f}, {-1, -2}, {c->w + 1.0f, c->h + 2.0f}
    };
    for (size_t i = 0; i < sizeof(points) / sizeof(points[0]); ++i) {
        const Point input = points[i];
        Point canvas = mapping(api.raw, &s, &out, input);
        Point back = mapping(api.canvas, &s, &out, canvas);
        float error = fmaxf(fabsf(back.x - input.x), fabsf(back.y - input.y));
        require(error <= 0.001f, "round-trip error > 0.001 raw pixels");
        // Independent Canvas2Raw sample; not just the inverse of a previous call.
        Point canvasIn = {size.x * (float)i / 8, size.y * (float)(8 - i) / 8};
        Point raw = mapping(api.canvas, &s, &out, canvasIn);
        printf("{\"case\":\"%s\",\"edge\":%d,\"raw\":[%.9g,%.9g],"
               "\"canvas\":[%.9g,%.9g],\"roundTrip\":[%.9g,%.9g],\"error\":%.9g,"
               "\"canvasInput\":[%.9g,%.9g],\"rawOutput\":[%.9g,%.9g]}\n",
               c->name, edge, input.x, input.y, canvas.x, canvas.y,
               back.x, back.y, error, canvasIn.x, canvasIn.y, raw.x, raw.y);
    }
    require(!memcmp(before, s.data, SETTINGS_SIZE), "read-only settings changed");
    free(before);
    release(&s); release(&out);
}

static void mutation(API api, const unsigned char *seed, int edge) {
    Guard s = guarded(SETTINGS_SIZE, edge), out = guarded(sizeof(Point), edge);
    unsigned char *expected = malloc(SETTINGS_SIZE);
    require(expected != NULL, "mutation snapshot");
    MapFn fns[] = {api.raw, api.canvas};
    for (size_t i = 0; i < 3; ++i) {
        memcpy(s.data, seed, SETTINGS_SIZE);
        configure(s.data, &cases[0]);
        integer(s.data, RAW_SIZE, 7); integer(s.data, RAW_SIZE + 4, 9);
        memcpy(expected, s.data, SETTINGS_SIZE);
        integer(expected, RAW_SIZE, 640); integer(expected, RAW_SIZE + 4, 480);
        Point input = {128, 144};
        int status = i < 2 ? fns[i]((ICSettings *)s.data, 640, 480, input, (Point *)out.data)
                           : api.size((ICSettings *)s.data, 640, 480, (Point *)out.data);
        require(!status, "positive-dimension status");
        require(!memcmp(expected, s.data, SETTINGS_SIZE), "unexpected settings mutation");
        check(&s); check(&out);
    }
    printf("{\"mutationAudit\":\"only settings[0xebb4,0xebbc)\",\"edge\":%d,\"exports\":3}\n", edge);
    free(expected);
    release(&s); release(&out);
}

// AppCoreShared CalculateConstrainCrop passes an already projected center,
// center anchor 0 and resize type 0. No call to the mutating IC_SetCrop.
static void runCropLimits(API api, const unsigned char *seed, int edge) {
    static const struct {
        const char *name;
        Point rawCenter, dimensions;
        float rotation;
        int32_t flip;
    } crops[] = {
        {"identity-fits", {50, 40}, {60, 40}, 0, 0},
        {"identity-exact-bounds", {50, 40}, {100, 80}, 0, 0},
        {"identity-limits-left", {20, 40}, {80, 40}, 0, 0},
        {"identity-limits-top", {50, 65}, {80, 60}, 0, 0},
        {"identity-center-on-boundary", {0, 40}, {80, 40}, 0, 0},
        {"identity-center-outside", {50, 81}, {80, 40}, 0, 0},
        {"identity-near-boundary", {0.0625f, 40}, {80, 40}, 0, 0},
        {"rotate-90-limits-left", {20, 40}, {40, 80}, 90, 0},
        {"rotate-90-flip-1-limits-left", {20, 40}, {40, 80}, 90, 1},
        {"rotate-17.5-fits", {50, 40}, {20, 15}, 17.5f, 0},
        {"rotate-17.5-center-footprint", {50, 40}, {100, 80}, 17.5f, 0},
        {"rotate-17.5-offset-footprint", {20, 62}, {80, 52}, 17.5f, 0},
        {"rotate-17.5-flip-2-footprint", {20, 62}, {80, 52}, 17.5f, 2},
        {"rotate-17.5-center-outside-footprint", {-5, 40}, {30, 20}, 17.5f, 0}
    };
    Guard s = guarded(SETTINGS_SIZE, edge), point = guarded(sizeof(Point), edge);
    Guard input = guarded(sizeof(Box), edge), output = guarded(sizeof(Box), edge);
    unsigned char *before = malloc(SETTINGS_SIZE);
    require(before != NULL, "crop settings snapshot");
    for (size_t i = 0; i < sizeof(crops) / sizeof(crops[0]); ++i) {
        const Case c = {crops[i].name, 100, 80, crops[i].flip, 0, 0, crops[i].rotation, 1};
        protect(&s, 1);
        memcpy(s.data, seed, SETTINGS_SIZE);
        configure(s.data, &c);
        memcpy(before, s.data, SETTINGS_SIZE);
        protect(&s, 0);
        const Point center = mapping(api.raw, &s, &point, crops[i].rawCenter);
        const Box box = {center.x, center.y, crops[i].dimensions.x, crops[i].dimensions.y};
        protect(&input, 1);
        memcpy(input.data, &box, sizeof(box));
        protect(&input, 0);
        memset(output.data, 0xcc, sizeof(Box));
        require(!api.limit((const ICSettings *)s.data, (const Box *)input.data,
                           0, 0, (Box *)output.data), "centered crop limit status");
        check(&s); check(&input); check(&output);
        require(!memcmp(before, s.data, SETTINGS_SIZE), "crop limiter wrote settings");
        require(!memcmp(&box, input.data, sizeof(box)), "crop limiter wrote input");
        Box result;
        memcpy(&result, output.data, sizeof(result));
        require(isfinite(result.x) && isfinite(result.y) && isfinite(result.w) &&
                isfinite(result.h) && result.w >= 0 && result.h >= 0, "invalid crop limit output");
        const Point raw = mapping(api.canvas, &s, &point, (Point){result.x, result.y});
        printf("{\"case\":\"%s\",\"edge\":%d,\"rawSize\":[%d,%d],\"rotation\":%.9g,\"flip\":%d,"
               "\"rawCenter\":[%.9g,%.9g],\"input\":[%.9g,%.9g,%.9g,%.9g],"
               "\"limited\":[%.9g,%.9g,%.9g,%.9g],\"limitedRawCenter\":[%.9g,%.9g]}\n",
               c.name, edge, c.w, c.h, c.rotation, c.flip, crops[i].rawCenter.x, crops[i].rawCenter.y,
               box.x, box.y, box.w, box.h, result.x, result.y, result.w, result.h, raw.x, raw.y);
    }
    free(before);
    release(&s); release(&point); release(&input); release(&output);
}

// General RAW camera axes, part 1: the settings carry a PIXEL_SIZE float pair
// (0xebbc) alongside RAW_SIZE. The native stores the camera's sensor pitch
// there; the canvas mappings must compose it. This probe measures
// IC_CanvasSize / IC_Raw2Canvas / IC_Canvas2Raw under non-unit pixel sizes.
static void runPixelAxes(API api, const unsigned char *seed, int edge) {
    static const struct { const char *name; float px, py; } sizes[] = {
        {"pixel-unit", 1, 1},
        {"pixel-y-1.25", 1, 1.25f},
        {"pixel-y-0.8", 1, 0.8f},
        {"pixel-x-1.25", 1.25f, 1},
        {"pixel-x-0.8", 0.8f, 1},
        {"pixel-73-89", 0.73f, 0.89f},
        {"pixel-x2-y-half", 2, 0.5f},
    };
    unsigned char *before = malloc(SETTINGS_SIZE);
    require(before != NULL, "pixel axes snapshot allocation");
    for (size_t i = 0; i < sizeof(sizes) / sizeof(sizes[0]); ++i) {
        Guard s = guarded(SETTINGS_SIZE, edge), out = guarded(sizeof(Point), edge);
        memcpy(s.data, seed, SETTINGS_SIZE);
        const Case c = {"pixel-axes-640x480", 640, 480, 0, 0, 0, 0, 1};
        configure(s.data, &c);
        real(s.data, PIXEL_SIZE, sizes[i].px);
        real(s.data, PIXEL_SIZE + 4, sizes[i].py);
        memcpy(before, s.data, SETTINGS_SIZE);
        // Width/height 0 skip the public wrapper's raw-size store.
        protect(&s, 0);
        require(!api.size((ICSettings *)s.data, 0, 0, (Point *)out.data), "canvas size status");
        Point size;
        memcpy(&size, out.data, sizeof(size));
        check(&out); check(&s);
        require(isfinite(size.x) && isfinite(size.y) && size.x > 0 && size.y > 0, "canvas size");
        printf("{\"case\":\"%s\",\"edge\":%d,\"rawSize\":[%d,%d],\"pixelSize\":[%.9g,%.9g],"
               "\"canvasSize\":[%.9g,%.9g]}\n",
               sizes[i].name, edge, 640, 480, sizes[i].px, sizes[i].py, size.x, size.y);
        const Point points[] = {
            {0, 0}, {640, 0}, {0, 480}, {640, 480}, {320, 240}, {1, 1}, {639, 479}
        };
        for (size_t j = 0; j < sizeof(points) / sizeof(points[0]); ++j) {
            const Point input = points[j];
            Point canvas = mapping(api.raw, &s, &out, input);
            Point back = mapping(api.canvas, &s, &out, canvas);
            const float error = fmaxf(fabsf(back.x - input.x), fabsf(back.y - input.y));
            require(error <= 0.001f, "pixel-axes round trip > 0.001 raw pixels");
            printf("{\"case\":\"%s\",\"edge\":%d,\"raw\":[%.9g,%.9g],\"canvas\":[%.9g,%.9g],"
                   "\"back\":[%.9g,%.9g],\"error\":%.9g}\n",
                   sizes[i].name, edge, input.x, input.y, canvas.x, canvas.y, back.x, back.y, error);
        }
        require(!memcmp(before, s.data, SETTINGS_SIZE), "read-only settings changed");
        release(&s); release(&out);
    }
    free(before);
}

enum { dngWidth = 320, dngHeight = 256, argb8 = 5, gray8 = 12, fullResolution = 1 };
static int bitmapWidth = 128, bitmapHeight = 96;
static const Point cloneSource = {32, 48}, cloneDestination = {96, 48};

static void fixtureRGB(int x, int y, unsigned char rgb[3]) {
    rgb[0] = x < bitmapWidth / 2 ? 192 : 48;
    rgb[1] = y < bitmapHeight / 2 ? 64 : 176;
    rgb[2] = (unsigned char)(32 + (x + y) % 96);
}

static void writeFixtureTIFF(const char *path) {
    // Baseline little-endian RGB8 TIFF, one uncompressed contiguous strip.
    // The memory-backed ICIF_CreateFromBitmap path returns success without
    // pixels on this binary; ICIF_Create on a real TIFF has a source chain.
    const unsigned char header[] = {'I', 'I', 42, 0, 8, 0, 0, 0};
    enum { tagCount = 10, bitsOffset = 8 + 2 + tagCount * 12 + 4, stripOffset = bitsOffset + 6 };
    const uint16_t count = tagCount, bits[] = {8, 8, 8};
    const uint32_t nextIFD = 0;
    const struct { uint16_t tag, type; uint32_t count, value; } tags[tagCount] = {
        {256, 4, 1, bitmapWidth}, {257, 4, 1, bitmapHeight}, {258, 3, 3, bitsOffset},
        {259, 3, 1, 1}, {262, 3, 1, 2}, {273, 4, 1, stripOffset}, {277, 3, 1, 3},
        {278, 4, 1, bitmapHeight}, {279, 4, 1, bitmapWidth * bitmapHeight * 3}, {284, 3, 1, 1}
    };
    _Static_assert(sizeof(tags) == tagCount * 12 && __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__, "TIFF encoding");
    FILE *file = fopen(path, "wbx");
    require(file && fwrite(header, sizeof(header), 1, file) == 1 &&
            fwrite(&count, sizeof(count), 1, file) == 1 && fwrite(tags, sizeof(tags), 1, file) == 1 &&
            fwrite(&nextIFD, sizeof(nextIFD), 1, file) == 1 && fwrite(bits, sizeof(bits), 1, file) == 1,
            "synthetic TIFF header");
    for (int y = 0; y < bitmapHeight; ++y) {
        unsigned char row[bitmapWidth * 3];
        for (int x = 0; x < bitmapWidth; ++x) fixtureRGB(x, y, row + x * 3);
        require(fwrite(row, sizeof(row), 1, file) == 1, "synthetic TIFF pixels");
    }
    require(fclose(file) == 0, "close synthetic TIFF");
}

// General RAW camera axes: the DNG's ActiveArea (50829, top/left/bottom/
// right), DefaultCropOrigin (50719, top/left) and DefaultCropSize (50720,
// width/height). The unit writer keeps the full-sensor values; camera
// variants override them to measure what the native decodes.
typedef struct {
    uint32_t activeTop, activeLeft, activeBottom, activeRight;
    uint32_t cropOriginTop, cropOriginLeft, cropWidth, cropHeight;
} CameraAxes;

static void writeFixtureDNGEx(const char *path, int diagonal, int textured, int differentProfile,
                               const CameraAxes *axes, uint32_t width, uint32_t height) {
    // One uncompressed 16-bit RGGB strip; no embedded JPEG or RGB preview.
    const unsigned char header[] = {'I', 'I', 42, 0, 8, 0, 0, 0};
    const char make[] = "Synthetic Test Camera", model[] = "RGGB 320x256";
    const char unique[] = "Synthetic Test Camera RGGB 320x256";
    const int32_t matrix[] = {differentProfile ? 3610550 : 3240454, 1000000,
                            differentProfile ? -1750000 : -1537139, 1000000,
                            differentProfile ? -400000 : -498531, 1000000,
                            -969266, 1000000, 1876011, 1000000, 41556, 1000000,
                            55643, 1000000, -204026, 1000000, 1057225, 1000000};
    const uint32_t black[] = {64, 1}, unit[] = {1, 1, 1, 1, 1, 1}, zero[] = {0, 1};
    const uint32_t crop[] = {axes->cropWidth, axes->cropHeight};
    const uint32_t area[] = {axes->activeTop, axes->activeLeft, axes->activeBottom, axes->activeRight};
    const uint32_t nextIFD = 0;
    enum {
        count = 36, makeOffset = 8 + 2 + count * 12 + 4,
        modelOffset = makeOffset + ((sizeof(make) + 1) & ~1),
        uniqueOffset = modelOffset + ((sizeof(model) + 1) & ~1),
        blackOffset = uniqueOffset + ((sizeof(unique) + 1) & ~1),
        scaleOffset = blackOffset + sizeof(black), cropOffset = scaleOffset + 4 * sizeof(uint32_t),
        matrixOffset = cropOffset + sizeof(crop), neutralOffset = matrixOffset + sizeof(matrix),
        exposureOffset = neutralOffset + sizeof(unit), noiseOffset = exposureOffset + sizeof(zero),
        sharpnessOffset = noiseOffset + 2 * sizeof(uint32_t), linearOffset = sharpnessOffset + 2 * sizeof(uint32_t),
        areaOffset = linearOffset + 2 * sizeof(uint32_t), stripOffset = areaOffset + sizeof(area)
    };
    const uint16_t tagCount = count;
    const struct { uint16_t tag, type; uint32_t count, value; } tags[] = {
        {254, 4, 1, 0}, {256, 4, 1, width}, {257, 4, 1, height}, {258, 3, 1, 16},
        {259, 3, 1, 1}, {262, 3, 1, 32803}, {271, 2, sizeof(make), makeOffset},
        {272, 2, sizeof(model), modelOffset}, {273, 4, 1, stripOffset}, {274, 3, 1, 1},
        {277, 3, 1, 1}, {278, 4, 1, height}, {279, 4, 1, width * height * 2},
        {284, 3, 1, 1}, {339, 3, 1, 1}, {33421, 3, 2, 0x00020002}, {33422, 1, 4, 0x02010100},
        {50706, 1, 4, 0x401}, {50707, 1, 4, 0x101}, {50708, 2, sizeof(unique), uniqueOffset},
        {50710, 1, 3, 0x020100}, {50711, 3, 1, 1}, {50713, 3, 2, 0x00010001},
        {50714, 5, 1, blackOffset}, {50717, 4, 1, 65535}, {50718, 5, 2, scaleOffset},
        {50719, 3, 2, axes->cropOriginTop | (axes->cropOriginLeft << 16)},
        {50720, 4, 2, cropOffset}, {50721, 10, 9, matrixOffset},
        {50728, 5, 3, neutralOffset}, {50730, 10, 1, exposureOffset}, {50731, 5, 1, noiseOffset},
        {50732, 5, 1, sharpnessOffset}, {50734, 5, 1, linearOffset}, {50778, 3, 1, 21},
        {50829, 4, 4, areaOffset}
    };
    _Static_assert(sizeof(tags) == count * 12 && __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__, "DNG encoding");
    unsigned char metadata[stripOffset] = {0};
    memcpy(metadata, header, sizeof(header));
    memcpy(metadata + 8, &tagCount, sizeof(tagCount));
    memcpy(metadata + 10, tags, sizeof(tags));
    memcpy(metadata + 10 + sizeof(tags), &nextIFD, sizeof(nextIFD));
    memcpy(metadata + makeOffset, make, sizeof(make));
    memcpy(metadata + modelOffset, model, sizeof(model));
    memcpy(metadata + uniqueOffset, unique, sizeof(unique));
    memcpy(metadata + blackOffset, black, sizeof(black));
    memcpy(metadata + scaleOffset, unit, 4 * sizeof(uint32_t));
    memcpy(metadata + cropOffset, crop, sizeof(crop));
    memcpy(metadata + matrixOffset, matrix, sizeof(matrix));
    const uint32_t nonUnit[] = {73,100,1,1,89,100};
    memcpy(metadata + neutralOffset, differentProfile ? nonUnit : unit, sizeof(unit));
    memcpy(metadata + exposureOffset, zero, sizeof(zero));
    memcpy(metadata + noiseOffset, unit, sizeof(unit));
    memcpy(metadata + areaOffset, area, sizeof(area));
    FILE *file = fopen(path, "wbx");
    require(file && fwrite(metadata, sizeof(metadata), 1, file) == 1, "synthetic DNG metadata");
    for (uint32_t y = 0; y < height; ++y) {
        uint16_t row[width];
        for (uint32_t x = 0; x < width; ++x) {
            const uint16_t pigments[2][3] = {{13000, 23000, 10000}, {27000, 16000, 21000}};
            const int channel = (x & 1) + (y & 1);
            const int vertical = diagonal ? (y < 40 ? 8500 : (y >= 64 ? 5000 : 0)) : 0;
            if (textured) {
                const int xm = (int)(x & 31) - 16, ym = (int)(y & 31) - 16;
                const int reference = 9000 + (xm < 0 ? -xm : xm) * 330 + (ym < 0 ? -ym : ym) * 470;
                const int intensity = x < 96 ? 96 : (100 + channel * 8);
                row[x] = (uint16_t)(reference * intensity / 100 + 500);
            } else row[x] = (uint16_t)(pigments[x >= 64][channel] + vertical + (y / 16) * 100);
        }
        require(fwrite(row, sizeof(row), 1, file) == 1, "synthetic DNG pixels");
    }
    require(fclose(file) == 0, "close synthetic DNG");
}

static void writeFixtureDNG(const char *path, int diagonal, int textured, int differentProfile) {
    static const CameraAxes unit = {0, 0, dngHeight, dngWidth, 0, 0, dngWidth, dngHeight};
    writeFixtureDNGEx(path, diagonal, textured, differentProfile, &unit, dngWidth, dngHeight);
}

// The AI segmentation engine refuses images under the 1000-pixel proxy on
// both axes (SegmentationProcessSettingsProvider::GetSettings compares the
// RAW size against 1000.0f), so its fixture is a 1280x960 variant of the
// same synthetic RGGB law.
enum { segWidth = 1280, segHeight = 960 };

static int insideClone(int x, int y) {
    return x >= 92 && x < 100 && y >= 44 && y < 52;
}

static unsigned char *bitmapPixels(BitmapAPI api, ICBitmap *bitmap, int format, int pixelSize, int32_t *stride) {
    require(api.width(bitmap) == bitmapWidth && api.height(bitmap) == bitmapHeight &&
            api.format(bitmap) == format, "unexpected bitmap layout");
    *stride = api.stride(bitmap);
    unsigned char *pixels = api.data(bitmap);
    require(pixels && *stride >= bitmapWidth * pixelSize && *stride <= bitmapWidth * pixelSize + 128,
            "unexpected bitmap buffer");
    return pixels;
}

static void releaseHandles(BitmapAPI api, const uint32_t handles[4], int count) {
    int ok = 1;
    for (int i = 0; i < count; ++i) {
        int unique = handles[i] != 0;
        for (int j = 0; j < i; ++j) if (handles[i] == handles[j]) unique = 0;
        if (unique && api.freeMask(handles[i]) != 0) ok = 0;
    }
    require(ok, "IC_MaskFree failed");
}

static int squareContains(int x, int y, Point center, int radius) {
    const int dx = x - (int)center.x, dy = y - (int)center.y;
    return dx >= -radius && dx < radius && dy >= -radius && dy < radius;
}

static int initialCoverage(int x, int y, const Point *partialCenter, Point destination, int radius) {
    if (squareContains(x, y, destination, radius)) return 255;
    if (partialCenter) {
        int dx = x - (int)partialCenter->x, dy = y - (int)partialCenter->y;
        if (abs(dx) <= 9 && abs(dy) <= 9) return 1 + ((dx + 9) * 17 + (dy + 9) * 31) % 254;
    }
    return 0;
}

static uint32_t createRepairMaskWithCoverage(BitmapAPI api, const Point *partialCenter, Point source,
                                            Point destination, int radius, uint32_t repairType) {
    ICBitmap *mask = api.createBitmap(bitmapWidth, bitmapHeight, gray8);
    require(mask != NULL, "Gray8 allocation");
    int32_t stride;
    unsigned char *pixels = bitmapPixels(api, mask, gray8, 1, &stride);
    for (int y = 0; y < bitmapHeight; ++y) for (int x = 0; x < bitmapWidth; ++x)
        pixels[y * stride + x] = (unsigned char)initialCoverage(x, y, partialCenter, destination, radius);
    uint32_t handles[4] = {0}, type = 0, count = 0;
    int32_t id = 0;
    Arrow record = {0};
    const int32_t status = api.createMask(mask, &handles[0]);
    api.releaseBitmap(mask); // The native drawing buffer copies the pixels.
    if (status || !handles[0] ||
        api.setCover(handles[0], &handles[1], repairType) || !handles[1] || handles[1] == handles[0] ||
        api.insertArrow(handles[1], &handles[2], (int32_t)repairType, source, destination, &id) ||
        !handles[2] || handles[2] == handles[1] || handles[2] == handles[0] || id <= 0 ||
        api.placeArrow(handles[2], &handles[3], id, source, destination, 0) ||
        !handles[3] || handles[3] == handles[2] || handles[3] == handles[1] || handles[3] == handles[0] ||
        api.coverType(handles[3], &type) || type != repairType ||
        api.getArrow(handles[3], 1, &record, &count) || count != 1 ||
        record.type != repairType || record.options != 0x10 || record.id != id ||
        memcmp(&record.source, &source, sizeof(Point)) ||
        memcmp(&record.destination, &destination, sizeof(Point))) {
        // Copy-returning exports can publish an owned handle even on error.
        releaseHandles(api, handles, 4);
        require(0, "synthetic Cover or arrow not accepted");
    }
    for (int y = 0; y < bitmapHeight; ++y) for (int x = 0; x < bitmapWidth; ++x) {
        int32_t value = -1;
        if (api.sampleMask(handles[3], x, y, &value) ||
            value != initialCoverage(x, y, partialCenter, destination, radius)) {
            releaseHandles(api, handles, 4);
            require(0, "placed Cover changed raw Gray8 coverage");
        }
    }
    releaseHandles(api, handles, 3);
    return handles[3];
}

static uint32_t createCloneMask(BitmapAPI api) {
    return createRepairMaskWithCoverage(api, NULL, cloneSource, cloneDestination, 4, 1);
}

typedef struct {
    const char *name;
    float brush[4];
    int32_t x, y, time;
    int zeroCoverage;
} BrushCase;

static const BrushCase baseBrush = {"base", {7, 50, 100, 100}, 80, 60, 100, 0};
static const BrushCase brushCases[] = {
    {"base",          {7,   50, 100, 100}, 80, 60, 100, 0},
    {"size-small",    {3,   50, 100, 100}, 80, 60, 100, 0},
    {"size-half",     {7.5, 50, 100, 100}, 80, 60, 100, 0},
    {"size-large",    {10,  50, 100, 100}, 80, 60, 100, 0},
    {"soft",          {7,    0, 100, 100}, 80, 60, 100, 0},
    {"hard",          {7,  100, 100, 100}, 80, 60, 100, 0},
    {"third-zero",    {7,   50,   0, 100}, 80, 60, 100, 1},
    {"fourth-zero",   {7,   50, 100,   0}, 80, 60, 100, 1},
    {"third-quarter", {7,   50,  25, 100}, 80, 60, 100, 0},
    {"fourth-quarter",{7,   50, 100,  25}, 80, 60, 100, 0},
    {"both-half",     {7,   50,  50,  50}, 80, 60, 100, 0},
    {"late",          {7,   50, 100, 100}, 80, 60, 1000, 0},
    {"overlap",       {7,   50,  25, 100}, 92, 48, 100, 0},
    {"clipped",       {7,   50, 100, 100},  1,  1, 100, 0}
};

static const BrushCase blendCases[] = {
    {"partial-overlap", {7.5, 30, 73, 44}, 64, 63, 100, 0},
    {"partial-corner", {9, 40, 88, 100}, 126, 94, 100, 0}
};

enum { pathSamples = 4 };
typedef struct {
    BrushCase capture;
    int32_t xs[pathSamples], ys[pathSamples], times[pathSamples];
    float brushes[pathSamples][4];
    int32_t split;
    // The low 32-bit BeginPath parameter word: the airbrush dab period in
    // the timestamps' unit. Zero keeps the movement-only spacing law.
    int32_t rate;
} BrushPathCase;

static const BrushPathCase pathCases[] = {
    {{"short-segments", {4, 50, 90, 30}, 77, 60, 100, 0},
     {70, 71, 72, 84}, {60, 60, 60, 60}, {100, 102, 104, 110},
     {{4, 50, 90, 30}, {4, 50, 90, 30}, {4, 50, 90, 30}, {4, 50, 90, 30}}, 0, 0},
    {{"turn-and-continued-batch", {7, 25, 80, 45}, 64, 63, 100, 0},
     {53, 63, 70, 73}, {58, 60, 65, 56}, {100, 112, 124, 136},
     {{7, 25, 80, 45}, {7, 25, 80, 45}, {7, 25, 80, 45}, {7, 25, 80, 45}}, 2, 0},
    {{"changed-tip", {3, 92, 50, 35}, 28, 31, 100, 0},
     {15, 22, 32, 40}, {28, 30, 32, 34}, {100, 115, 119, 138},
     {{3, 92, 50, 35}, {4.5, 100, 85, 40}, {8, 15, 55, 65}, {5, 35, 100, 80}}, 1, 0},
    {{"backward-time-and-clipping", {6, 50, 100, 55}, 5, 5, 100, 0},
     {1, 5, 4, 13}, {1, 3, 14, 7}, {100, 110, 105, 121},
     {{6, 50, 100, 55}, {6, 50, 100, 55}, {6, 50, 100, 55}, {6, 50, 100, 55}}, 0, 0}
};

// The airbrush clock (DrawPath 0x12524e8..0x1252688): with a nonzero rate
// the dabs also fire on a TIME schedule - the next dab is due at the last
// dab's time plus the period, and a sample whose timestamp has reached the
// due time emits even when the movement spacing is not satisfied. The
// clock jumps to the sample's time (the fit fraction is 1 for a short
// segment), so a stationary hold emits one dab every period. The deposit
// law per dab is unchanged: the build-up comes from repeated dabs
// approaching the falloff-scaled target with the gain field. These cases
// freeze that law: a stationary hold at three rates (25/60/0), and a slow
// one-pixel-per-sample move whose spacing (2.625 px for size 7, hardness
// 50) only the clock can satisfy, with its rate-0 control. The partial
// opacity target (25) makes the per-dab build-up visible in the window.
static const BrushPathCase airbrushCases[] = {
    {{"hold-rate25", {7, 50, 25, 100}, 80, 60, 100, 0},
     {80, 80, 80, 80}, {60, 60, 60, 60}, {100, 130, 160, 190},
     {{7, 50, 25, 100}, {7, 50, 25, 100}, {7, 50, 25, 100}, {7, 50, 25, 100}}, 0, 25},
    {{"hold-rate60", {7, 50, 25, 100}, 80, 60, 100, 0},
     {80, 80, 80, 80}, {60, 60, 60, 60}, {100, 130, 160, 190},
     {{7, 50, 25, 100}, {7, 50, 25, 100}, {7, 50, 25, 100}, {7, 50, 25, 100}}, 0, 60},
    {{"hold-rate0", {7, 50, 25, 100}, 80, 60, 100, 0},
     {80, 80, 80, 80}, {60, 60, 60, 60}, {100, 130, 160, 190},
     {{7, 50, 25, 100}, {7, 50, 25, 100}, {7, 50, 25, 100}, {7, 50, 25, 100}}, 0, 0},
    {{"slow-move-rate25", {7, 50, 25, 100}, 80, 60, 100, 0},
     {80, 81, 82, 83}, {60, 60, 60, 60}, {100, 130, 160, 190},
     {{7, 50, 25, 100}, {7, 50, 25, 100}, {7, 50, 25, 100}, {7, 50, 25, 100}}, 0, 25},
    {{"slow-move-rate0", {7, 50, 25, 100}, 80, 60, 100, 0},
     {80, 81, 82, 83}, {60, 60, 60, 60}, {100, 130, 160, 190},
     {{7, 50, 25, 100}, {7, 50, 25, 100}, {7, 50, 25, 100}, {7, 50, 25, 100}}, 0, 0},
    // A 10-pixel jump per sample: the movement spacing and the clock are
    // both due, discriminating how the two fractions merge. The window
    // centers on (85,60) so the whole path stays inside it.
    {{"fast-move-rate25", {7, 50, 25, 100}, 85, 60, 100, 0},
     {70, 80, 90, 100}, {60, 60, 60, 60}, {100, 130, 160, 190},
     {{7, 50, 25, 100}, {7, 50, 25, 100}, {7, 50, 25, 100}, {7, 50, 25, 100}}, 0, 25},
    // A 300ms segment with a 25ms period: the due-time fraction is tiny,
    // discriminating whether the time fraction clamps against the fit.
    {{"slow-clock-move", {7, 50, 25, 100}, 80, 60, 100, 0},
     {80, 81, 82, 83}, {60, 60, 60, 60}, {100, 400, 700, 1000},
     {{7, 50, 25, 100}, {7, 50, 25, 100}, {7, 50, 25, 100}, {7, 50, 25, 100}}, 0, 25}
};

static void runCoverBrush(BitmapAPI api, int edge, const BrushCase *test, int differential,
                          int partial, const BrushPathCase *path, uint32_t mode) {
    const Point centerPoint = {(float)test->x, (float)test->y};
    const Point *partialCenter = partial ? &centerPoint : NULL;
    const uint32_t handle = createRepairMaskWithCoverage(api, partialCenter, cloneSource, cloneDestination, 4, 1);
    uint32_t count = 0;
    Arrow before = {0}, after = {0};
    require(api.getArrow(handle, 1, &before, &count) == 0 && count == 1 && before.id > 0,
            "read Cover arrow before brush");
    // The native direct path reads two 32-bit words; the second is the
    // runtime arrow ID returned by GetInfo, not a persisted Vec ordinal.
    // The first is the airbrush rate (the dab period); zero keeps the
    // movement-only spacing law (CDrawBuf::BeginPath 0x1250b10 stores the
    // pair at drawBuf+0xdc; DrawPath gates the time-scheduled dabs on it).
    Guard parameters = guarded(8, edge);
    integer(parameters.data, 0, path ? path->rate : 0);
    integer(parameters.data, 4, before.id);
    protect(&parameters, 0);
    const int32_t x = test->x, y = test->y, time = test->time;
    int32_t redraw = 0;
    const int32_t begin = api.beginPath(handle, mode, NULL, parameters.data, NULL, 0);
    int32_t draw = -1;
    if (!begin) {
        if (path) {
            const int32_t firstCount = path->split ? path->split : pathSamples;
            draw = api.drawPath(handle, 3, firstCount, path->brushes[0],
                                path->xs, path->ys, path->times, &redraw);
            if (!draw && path->split) {
                int32_t continued = 0;
                draw = api.drawPath(handle, 2, pathSamples - firstCount, path->brushes[firstCount],
                                    path->xs + firstCount, path->ys + firstCount,
                                    path->times + firstCount, &continued);
                redraw |= continued;
            }
        } else draw = api.drawPath(handle, 3, 1, test->brush, &x, &y, &time, &redraw);
    }
    const int32_t end = begin ? -1 : api.endPath(handle);
    release(&parameters);
    require(begin == 0 && draw == 0 && end == 0, "Cover brush begin/draw/end");
    require(api.getArrow(handle, 1, &after, &count) == 0 && count == 1 &&
            !memcmp(&before, &after, sizeof(Arrow)), "stroke changed the stored arrow");
    // Emit a bounded window and check every pixel outside it, not just the
    // center. The pre-existing coverage must be untouched outside this dab.
    enum { maxSide = 45 };
    const int radius = path ? 22 : (differential ? 10 : 8), side = radius * 2 + 1;
    unsigned char window[maxSide * maxSide] = {0};
    int changed = 0, center = -1;
    for (int row = 0; row < bitmapHeight; ++row) for (int col = 0; col < bitmapWidth; ++col) {
        int32_t pixel = -1;
        require(api.sampleMask(handle, col, row, &pixel) == 0 && pixel >= 0 && pixel <= 255, "brush sample");
        const int dx = col - x, dy = row - y, initial = initialCoverage(col, row, partialCenter, cloneDestination, 4);
        if (abs(dx) <= radius && abs(dy) <= radius) {
            window[(dy + radius) * side + dx + radius] = (unsigned char)pixel;
            if (pixel != initial) ++changed;
        } else require(pixel == initial, "brush changed pixels outside the comparison window");
        if (!dx && !dy) center = pixel;
    }
    require(api.freeMask(handle) == 0, "stroke mask release");
    require(test->zeroCoverage ? changed == 0 : changed > 0 && redraw != 0, "unexpected brush change");
    if (differential) {
        printf("{\"case\":\"%s\",\"edge\":%d,\"mode\":%u,%s\"brush\":[%g,%g,%g,%g],"
               "\"time\":%d,\"redraw\":%d,\"center\":%d,\"point\":[%d,%d],"
               "\"window\":[%d,%d,%d,%d],\"changed\":%d,",
               test->name, edge, mode, partial ? "\"partial\":true," : "",
               test->brush[0], test->brush[1], test->brush[2], test->brush[3],
               time, redraw, center, x, y, x - radius, y - radius, side, side, changed);
    } else {
        require(changed == 101 && center == 255, "unexpected stroke footprint");
        printf("{\"case\":\"cover-brush\",\"edge\":%d,\"mode\":102,\"brush\":[7,50,100,100],"
               "\"point\":[%d,%d],\"window\":[%d,%d,%d,%d],\"changed\":%d,\"gray8\":\"",
               edge, x, y, x - radius, y - radius, side, side, changed);
    }
    if (path) {
        printf("\"split\":%d,\"rate\":%d,\"samples\":[", path->split, path->rate);
        for (int i = 0; i < pathSamples; ++i) {
            const float *brush = path->brushes[i];
            printf("%s[%d,%d,%d,%g,%g,%g,%g]", i ? "," : "", path->xs[i], path->ys[i], path->times[i],
                   brush[0], brush[1], brush[2], brush[3]);
        }
        printf("],");
    }
    if (differential) printf("\"gray8\":\"");
    for (int i = 0; i < side * side; ++i) printf("%02x", (unsigned int)window[i]);
    printf("\"}\n");
}

static int32_t renderFixture(BitmapAPI api, const char *path, const unsigned char *seed, int edge,
                             uint32_t handle, float opacity, unsigned char *output) {
    Guard settings = guarded(SETTINGS_SIZE, edge);
    memcpy(settings.data, seed, SETTINGS_SIZE);
    integer(settings.data, RAW_SIZE, bitmapWidth); integer(settings.data, RAW_SIZE + 4, bitmapHeight);
    real(settings.data, PIXEL_SIZE, 1); real(settings.data, PIXEL_SIZE + 4, 1);
    put(settings.data, LAYER0_HANDLE, &handle, sizeof(handle));
    real(settings.data, LAYER0_OPACITY, opacity);
    protect(&settings, 0);
    ICImageFile *file = api.createSource(path, NULL);
    require(file != NULL, "ICIF_Create failed");
    const int32_t processor = api.createProcessor("synthetic TIFF oracle");
    require(processor >= 0, "ICP_Create failed");
    require(api.setSource(processor, file, "", 0) == 0, "ICP_SetSource failed");
    ICBitmap *destination = api.createBitmap(bitmapWidth, bitmapHeight, argb8);
    require(destination != NULL, "ICB_CreateAlloc failed");
    const int32_t status = api.process(processor, (const ICSettings *)settings.data, fullResolution,
                                       destination, 0, 0, 0);
    if (status == 0) {
        int32_t stride;
        const unsigned char *pixels = bitmapPixels(api, destination, argb8, 4, &stride);
        for (int y = 0; y < bitmapHeight; ++y)
            memcpy(output + y * bitmapWidth * 4, pixels + y * stride, bitmapWidth * 4);
    }
    api.releaseBitmap(destination);
    require(api.releaseProcessor(processor) == 0, "ICP_Release failed");
    api.releaseSource(file);
    release(&settings);
    return status;
}

// Same synchronous full-resolution render as renderFixture, with up to two
// public layer slots filled in order. slotCount 0 renders the unmasked control.
static int32_t renderLayeredFixture(BitmapAPI api, const char *path, const unsigned char *seed, int edge,
                                     const uint32_t *handles, const float *opacities, int slotCount,
                                     unsigned char *output) {
    require(slotCount >= 0 && slotCount <= 2, "bounded public layer slot count");
    Guard settings = guarded(SETTINGS_SIZE, edge);
    memcpy(settings.data, seed, SETTINGS_SIZE);
    integer(settings.data, RAW_SIZE, bitmapWidth); integer(settings.data, RAW_SIZE + 4, bitmapHeight);
    real(settings.data, PIXEL_SIZE, 1); real(settings.data, PIXEL_SIZE + 4, 1);
    for (int i = 0; i < slotCount; ++i) {
        put(settings.data, LAYER0_HANDLE + (size_t)i * LAYER_STRIDE, &handles[i], sizeof(handles[i]));
        real(settings.data, LAYER0_OPACITY + (size_t)i * LAYER_STRIDE, opacities[i]);
    }
    protect(&settings, 0);
    ICImageFile *file = api.createSource(path, NULL);
    require(file != NULL, "ICIF_Create failed");
    const int32_t processor = api.createProcessor("synthetic TIFF oracle");
    require(processor >= 0, "ICP_Create failed");
    require(api.setSource(processor, file, "", 0) == 0, "ICP_SetSource failed");
    ICBitmap *destination = api.createBitmap(bitmapWidth, bitmapHeight, argb8);
    require(destination != NULL, "ICB_CreateAlloc failed");
    const int32_t status = api.process(processor, (const ICSettings *)settings.data, fullResolution,
                                       destination, 0, 0, 0);
    if (status == 0) {
        int32_t stride;
        const unsigned char *pixels = bitmapPixels(api, destination, argb8, 4, &stride);
        for (int y = 0; y < bitmapHeight; ++y)
            memcpy(output + y * bitmapWidth * 4, pixels + y * stride, bitmapWidth * 4);
    }
    api.releaseBitmap(destination);
    require(api.releaseProcessor(processor) == 0, "ICP_Release failed");
    api.releaseSource(file);
    release(&settings);
    return status;
}

static void runBitmapControl(BitmapAPI api, const char *path, const unsigned char *seed, int edge, int withClone) {
    unsigned char control[bitmapWidth * bitmapHeight * 4];
    require(renderFixture(api, path, seed, edge, 0, 0, control) == 0, "unmasked TIFF render failed");
    for (int y = 0; y < bitmapHeight; ++y) for (int x = 0; x < bitmapWidth; ++x) {
        unsigned char expected[4] = {255};
        fixtureRGB(x, y, expected + 1);
        require(!memcmp(control + (y * bitmapWidth + x) * 4, expected, 4),
                "unmasked TIFF control did not reproduce source pixels");
    }
    printf("{\"case\":\"bitmap-control\",\"edge\":%d,\"format\":%d,\"size\":[%d,%d],\"exactPixels\":%d}\n",
           edge, argb8, bitmapWidth, bitmapHeight, bitmapWidth * bitmapHeight);
    if (!withClone) return;

    // TODO(native parity): the original synchronous and viewer job paths fail
    // on this TIFF after preclone source substitution. Establish a valid
    // masked source chain before treating this comparison as a pixel golden.
    unsigned char clone[sizeof(control)];
    const uint32_t handle = createCloneMask(api);
    const int32_t status = renderFixture(api, path, seed, edge, handle, 1, clone);
    require(api.freeMask(handle) == 0, "placed mask release");
    if (status != 0) fprintf(stderr, "clone-bitmap: ICP_ProcessToBitmap status=%d\n", status);
    require(status == 0, "single Clone TIFF render failed");
    int changed = 0, exact = 0, outside = 0;
    for (int y = 0; y < bitmapHeight; ++y) for (int x = 0; x < bitmapWidth; ++x) {
        const unsigned char *original = control + (y * bitmapWidth + x) * 4;
        const unsigned char *repaired = clone + (y * bitmapWidth + x) * 4;
        if (memcmp(original, repaired, 4)) {
            ++changed;
            if (!insideClone(x, y)) ++outside;
        }
        if (insideClone(x, y) && !memcmp(repaired, original - 64 * 4, 4)) ++exact;
    }
    const unsigned char *center = clone + (48 * bitmapWidth + 96) * 4;
    fprintf(stderr, "clone-bitmap: changed=%d exactClone=%d outside=%d center=%u/%u/%u/%u\n",
            changed, exact, outside, center[0], center[1], center[2], center[3]);
    require(changed == 64 && exact == 64 && outside == 0, "expected exactly 64 shifted source pixels");
    printf("{\"case\":\"single-clone\",\"edge\":%d,\"changed\":%d,\"exactClone\":%d,\"outside\":%d,"
           "\"centerARGB\":[%u,%u,%u,%u]}\n",
           edge, changed, exact, outside, center[0], center[1], center[2], center[3]);
}

// General RAW camera axes, part 2: what the native decodes from a DNG whose
// ActiveArea or DefaultCrop is not the full sensor. Renders the control at
// the full sensor grid, then each camera variant at the full grid AND at the
// variant's own active/crop grid, printing status and the first pixel
// differences so the placement law (trim? shift? ignore?) is measurable.
static int32_t renderDiagnostic(BitmapAPI api, const char *path, const unsigned char *seed, int edge,
                                int requestW, int requestH, unsigned char *output, size_t outputBytes,
                                int *actualW, int *actualH, int32_t *actualStride) {
    Guard settings = guarded(SETTINGS_SIZE, edge);
    memcpy(settings.data, seed, SETTINGS_SIZE);
    integer(settings.data, RAW_SIZE, requestW);
    integer(settings.data, RAW_SIZE + 4, requestH);
    real(settings.data, PIXEL_SIZE, 1); real(settings.data, PIXEL_SIZE + 4, 1);
    protect(&settings, 0);
    ICImageFile *file = api.createSource(path, NULL);
    require(file != NULL, "ICIF_Create failed");
    const int32_t processor = api.createProcessor("synthetic camera-axes oracle");
    require(processor >= 0, "ICP_Create failed");
    require(api.setSource(processor, file, "", 0) == 0, "ICP_SetSource failed");
    ICBitmap *destination = api.createBitmap(requestW, requestH, argb8);
    require(destination != NULL, "ICB_CreateAlloc failed");
    const int32_t status = api.process(processor, (const ICSettings *)settings.data, fullResolution,
                                       destination, 0, 0, 0);
    *actualW = api.width(destination);
    *actualH = api.height(destination);
    *actualStride = api.stride(destination);
    if (status == 0 && (size_t)*actualW * *actualH * 4 <= outputBytes) {
        const unsigned char *pixels = api.data(destination);
        require(pixels != NULL, "bitmap data");
        for (int y = 0; y < *actualH; ++y)
            memcpy(output + (size_t)y * *actualW * 4, pixels + (size_t)y * *actualStride,
                   (size_t)*actualW * 4);
    }
    api.releaseBitmap(destination);
    require(api.releaseProcessor(processor) == 0, "ICP_Release failed");
    api.releaseSource(file);
    release(&settings);
    return status;
}

static void runCameraAxesDNG(BitmapAPI api, const char *seedDir, const unsigned char *seed, int edge) {
    static const struct {
        const char *name;
        CameraAxes axes;
        int destW, destH;  // the variant's own active/crop grid
    } variants[] = {
        {"crop-only", {0, 0, 256, 320, 16, 12, 288, 232}, 288, 232},
        {"crop-centered", {0, 0, 256, 320, 24, 20, 272, 216}, 272, 216},
        // ActiveArea order discrimination: the DNG spec says (top, left,
        // bottom, right); a reader expecting (left, top, right, bottom)
        // rejects the spec-ordered inset and accepts the swapped one.
        {"inset-spec-order", {16, 12, 240, 308, 0, 0, 320, 256}, 296, 224},
        {"inset-alt-order", {12, 16, 304, 240, 0, 0, 320, 256}, 308, 224},
        {"inset-both-valid", {16, 12, 240, 304, 12, 16, 292, 224}, 292, 224},
    };
    char controlPath[4096], variantPath[4096];
    require(snprintf(controlPath, sizeof(controlPath), "%s/camera-axes-control.dng", seedDir) > 0,
            "control path");
    writeFixtureDNG(controlPath, 0, 0, 0);
    const int savedW = bitmapWidth, savedH = bitmapHeight;
    bitmapWidth = dngWidth; bitmapHeight = dngHeight;
    unsigned char *control = malloc((size_t)bitmapWidth * bitmapHeight * 4);
    require(control != NULL, "control render allocation");
    const int32_t controlStatus = renderFixture(api, controlPath, seed, edge, 0, 0, control);
    printf("{\"cameraAxes\":\"control\",\"edge\":%d,\"status\":%d,\"grid\":[%d,%d]}\n",
           edge, controlStatus, bitmapWidth, bitmapHeight);
    require(controlStatus == 0, "unit camera control render failed");
    // The DNG control renders through the native RAW chain (demosaic and
    // color matrix), so the variants are measured against this reference
    // render, not against the TIFF fixture's synthetic RGB law.
    for (size_t i = 0; i < sizeof(variants) / sizeof(variants[0]); ++i) {
        require(snprintf(variantPath, sizeof(variantPath), "%s/camera-axes-%s.dng",
                         seedDir, variants[i].name) > 0, "variant path");
        writeFixtureDNGEx(variantPath, 0, 0, 0, &variants[i].axes, dngWidth, dngHeight);
        // Source acceptance is itself part of the camera-axes law: measure
        // which camera geometries the native opens at all.
        ICImageFile *probe = api.createSource(variantPath, NULL);
        if (probe == NULL) {
            printf("{\"cameraAxes\":\"%s\",\"edge\":%d,\"source\":\"rejected\"}\n",
                   variants[i].name, edge);
            require(unlink(variantPath) == 0, "remove variant DNG");
            continue;
        }
        api.releaseSource(probe);
        for (int pass = 0; pass < 2; ++pass) {
            const int requestW = pass == 0 ? dngWidth : variants[i].destW;
            const int requestH = pass == 0 ? dngHeight : variants[i].destH;
            unsigned char *output = malloc((size_t)dngWidth * dngHeight * 4);
            require(output != NULL, "variant render allocation");
            memset(output, 0, (size_t)dngWidth * dngHeight * 4);
            int actualW = 0, actualH = 0;
            int32_t actualStride = 0;
            const int32_t status = renderDiagnostic(api, variantPath, seed, edge, requestW, requestH,
                                                    output, (size_t)dngWidth * dngHeight * 4,
                                                    &actualW, &actualH, &actualStride);
            int changed = 0, minX = -1, minY = -1, maxX = -1, maxY = -1;
            if (status == 0 && actualW > 0 && actualH > 0 &&
                (size_t)actualW * actualH * 4 <= (size_t)dngWidth * dngHeight * 4) {
                const int compareW = actualW < dngWidth ? actualW : dngWidth;
                const int compareH = actualH < dngHeight ? actualH : dngHeight;
                for (int y = 0; y < compareH; ++y) for (int x = 0; x < compareW; ++x) {
                    if (memcmp(output + (y * actualW + x) * 4,
                               control + (y * dngWidth + x) * 4, 4)) {
                        ++changed;
                        if (minX < 0 || x < minX) minX = x;
                        if (minY < 0 || y < minY) minY = y;
                        if (x > maxX) maxX = x;
                        if (y > maxY) maxY = y;
                    }
                }
                // Placement scan: for each shift, count pixels where the
                // variant render equals the control shifted by (dx, dy).
                int bestDx = -999, bestDy = -999, bestMatch = -1;
                for (int dy = -40; dy <= 40; ++dy) for (int dx = -40; dx <= 40; ++dx) {
                    const int overlapW = actualW - abs(dx), overlapH = actualH - abs(dy);
                    if (overlapW <= 0 || overlapH <= 0) continue;
                    int match = 0;
                    for (int y = 0; y < overlapH; y += 2) {
                        const int vy = y + (dy < 0 ? 0 : dy), cy = y + (dy < 0 ? -dy : 0);
                        if (cy < 0 || cy + overlapW > dngHeight) continue;
                        for (int x = 0; x < overlapW; x += 2) {
                            const int vx = x + (dx < 0 ? 0 : dx), cx = x + (dx < 0 ? -dx : 0);
                            if (cx < 0 || cx + overlapW > dngWidth) continue;
                            if (!memcmp(output + ((vy) * actualW + vx) * 4,
                                        control + ((cy) * dngWidth + cx) * 4, 4)) ++match;
                        }
                    }
                    if (match > bestMatch) { bestMatch = match; bestDx = dx; bestDy = dy; }
                }
                printf("{\"cameraAxes\":\"%s\",\"edge\":%d,\"placementShift\":[%d,%d],"
                       "\"shiftMatches\":%d}\n", variants[i].name, edge, bestDx, bestDy, bestMatch);
            }
            printf("{\"cameraAxes\":\"%s\",\"edge\":%d,\"status\":%d,\"requested\":[%d,%d],"
                   "\"actual\":[%d,%d],\"stride\":%d,"
                   "\"changedVsControlSameOrigin\":%d,\"bbox\":[%d,%d,%d,%d]}\n",
                   variants[i].name, edge, status, requestW, requestH, actualW, actualH, actualStride,
                   changed, minX, minY, maxX, maxY);
            free(output);
        }
        require(unlink(variantPath) == 0, "remove variant DNG");
    }
    require(unlink(controlPath) == 0, "remove control DNG");
    free(control);
    bitmapWidth = savedW; bitmapHeight = savedH;
}

static void runRepairDNG(BitmapAPI api, const char *path, const unsigned char *seed, int edge, int diagonal, int heal) {
    const size_t frameBytes = dngWidth * dngHeight * 4;
    unsigned char *frames = malloc((heal ? 5 : 4) * frameBytes);
    require(frames != NULL, "synthetic DNG destination frames");
    unsigned char *control = frames, *zero = frames + frameBytes;
    unsigned char *half = zero + frameBytes, *full = half + frameBytes;
    unsigned char *uncorrected = heal ? full + frameBytes : NULL;
    const int32_t baseline = renderFixture(api, path, seed, edge, 0, 0, control);
    const Point source = {32, diagonal ? 24 : 48};
    const int dy = (int)(source.y - cloneDestination.y);
    const uint32_t handle = createRepairMaskWithCoverage(api, NULL, source, cloneDestination, 4, heal ? 2 : 1);
    ICImageFile *analysisSource = NULL;
    if (heal) {
        require(renderFixture(api, path, seed, edge, handle, 1, uncorrected) == 0, "unanalysed Heal render");
        analysisSource = api.createSource(path, NULL);
        require(analysisSource != NULL && api.updateCover(handle, analysisSource) == 0, "Heal analysis");
        for (int y = 0; y < dngHeight; ++y) for (int x = 0; x < dngWidth; ++x) {
            int32_t value = -1;
            require(api.sampleMask(handle, x, y, &value) == 0 && value == initialCoverage(x, y, NULL, cloneDestination, 4),
                    "Heal analysis changed raw Gray8 coverage");
        }
    }
    const int32_t s0 = renderFixture(api, path, seed, edge, handle, 0, zero);
    const int32_t s50 = renderFixture(api, path, seed, edge, handle, 0.5f, half);
    const int32_t s100 = renderFixture(api, path, seed, edge, handle, 1, full);
    require(api.freeMask(handle) == 0, "placed DNG mask release");
    if (analysisSource) api.releaseSource(analysisSource);
    require(baseline == 0 && s0 == 0 && s50 == 0 && s100 == 0, "DNG opacity controls failed");
    int zeroChanged = 0, outside = 0, outsideMax = 0, fullMax = 0, inside = 0, halfOrder = 0;
    int expectedDistance = 0, wrongYDistance = 0, analysisChanged = 0, analysisMax = 0;
    for (int y = 0; y < dngHeight; ++y) for (int x = 0; x < dngWidth; ++x) {
        const int o = (y * dngWidth + x) * 4;
        require(control[o] == 255 && zero[o] == 255 && half[o] == 255 && full[o] == 255 &&
                (!heal || uncorrected[o] == 255), "DNG alpha");
        zeroChanged += memcmp(control + o, zero + o, 4) != 0;
        const int in = insideClone(x, y);
        inside += in && memcmp(zero + o, full + o, 4) != 0;
        outside += !in && memcmp(zero + o, full + o, 4) != 0;
        analysisChanged += heal && in && memcmp(uncorrected + o, full + o, 4) != 0;
        for (int c = 1; c < 4; ++c) {
            const int dst = o + c;
            if (in) {
                const int error = abs(zero[dst + (dy * dngWidth - 64) * 4] - full[dst]);
                expectedDistance += error;
                wrongYDistance += abs(zero[dst + (-dy * dngWidth - 64) * 4] - full[dst]);
                if (error > fullMax) fullMax = error;
                const int lo = zero[dst] < full[dst] ? zero[dst] : full[dst];
                const int hi = zero[dst] > full[dst] ? zero[dst] : full[dst];
                halfOrder += half[dst] < lo - 1 || half[dst] > hi + 1;
                const int gain = heal ? abs(uncorrected[dst] - full[dst]) : 0;
                if (gain > analysisMax) analysisMax = gain;
            } else {
                const int error = abs(zero[dst] - full[dst]);
                if (error > outsideMax) outsideMax = error;
            }
        }
    }
    require(inside == 64 && outsideMax <= (diagonal ? 5 : 1) && halfOrder == 0,
            "DNG repair changed the wrong pixels");
    if (heal) {
        fprintf(stderr, "Heal analysis: changed=%d maxDelta=%d sourceMax=%d sourceError=%d reversedYError=%d\n",
                analysisChanged, analysisMax, fullMax, expectedDistance, wrongYDistance);
        require(analysisChanged == 48 && analysisMax > 9 && fullMax <= 24 &&
                wrongYDistance > 3 * expectedDistance, "DNG Heal did not show its analysed source");
    } else {
        require(fullMax <= (diagonal ? 9 : 2), "DNG Clone changed the wrong source");
        if (diagonal) require(wrongYDistance > 4 * expectedDistance, "DNG did not disambiguate Y");
    }
    printf("{\"case\":\"%s\",\"edge\":%d,\"size\":[%d,%d],"
           "\"window\":[92,44,8,8],\"arrow\":[32,%d,96,48],"
           "\"unmaskedVsOpacityZero\":%d,\"destinationChanged\":%d,\"outsideChanged\":%d,"
           "\"outsideMaxError\":%d,\"shiftedMaxError\":%d",
           heal ? "single-heal-dng" : "single-clone-dng",
           edge, dngWidth, dngHeight, (int)source.y, zeroChanged, inside, outside, outsideMax, fullMax);
    if (diagonal) printf(",\"shiftDistance\":%d,\"reversedYDistance\":%d", expectedDistance, wrongYDistance);
    if (heal) printf(",\"analysisChanged\":%d,\"analysisMaxError\":%d", analysisChanged, analysisMax);
    const char *fields[] = {"sourceARGB", "destination0ARGB", "destination50ARGB", "destination100ARGB", "noAnalysis100ARGB"};
    const unsigned char *patches[] = {zero, zero, half, full, uncorrected};
    for (size_t p = 0; p < sizeof(fields) / sizeof(fields[0]) && patches[p]; ++p) {
        printf(",\"%s\":\"", fields[p]);
        for (int y = 44; y < 52; ++y) for (int x = 92; x < 100; ++x) {
            const int column = p == 0 ? x - 64 : x;
            const int row = p == 0 ? y + dy : y;
            const unsigned char *pixel = patches[p] + (row * dngWidth + column) * 4;
            for (int c = 0; c < 4; ++c) printf("%02x", (unsigned)pixel[c]);
        }
        printf("\"");
    }
    printf("}\n");
    free(frames);
}

// Two active native repair layers in two public settings slots. The windows
// below are the destination-aligned 8x8 Gray8 coverage boxes (radius 4).
//   layer A: Clone  (32,24) -> (96,48),   window [92,44,8,8]
//   layer B: Clone  (96,48) -> (200,100), window [196,96,8,8]; B samples the
//            exact region A paints into a disjoint destination.
//   layer C: Clone  (40,60) -> (98,50),   window [94,46,8,8]; C's destination
//            partially overlaps A's (6x6 at [94,46]).
//   layer H: Heal   (24,32) -> (200,180), window [196,176,8,8], analysed.
static void printFrameWindow(const char *name, const unsigned char *frame, int x0, int y0, int w, int h) {
    printf(",\"%s\":\"", name);
    for (int y = y0; y < y0 + h; ++y) for (int x = x0; x < x0 + w; ++x) {
        const unsigned char *pixel = frame + (y * dngWidth + x) * 4;
        for (int c = 0; c < 4; ++c) printf("%02x", (unsigned)pixel[c]);
    }
    printf("\"");
}

static int frameWindowDistance(const unsigned char *a, const unsigned char *b,
                               int x0, int y0, int w, int h) {
    int total = 0;
    for (int y = y0; y < y0 + h; ++y) for (int x = x0; x < x0 + w; ++x) {
        const unsigned char *pa = a + (y * dngWidth + x) * 4, *pb = b + (y * dngWidth + x) * 4;
        for (int c = 1; c < 4; ++c) total += abs((int)pa[c] - (int)pb[c]);
    }
    return total;
}

static int crossFrameWindowDistance(const unsigned char *a, int x0, int y0,
                                    const unsigned char *b, int x1, int y1, int w, int h) {
    int total = 0;
    for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
        const unsigned char *pa = a + ((y0 + y) * dngWidth + x0 + x) * 4;
        const unsigned char *pb = b + ((y1 + y) * dngWidth + x1 + x) * 4;
        for (int c = 1; c < 4; ++c) total += abs((int)pa[c] - (int)pb[c]);
    }
    return total;
}

static int frameDifferenceCount(const unsigned char *a, const unsigned char *b) {
    int changed = 0;
    for (size_t i = 0; i < (size_t)dngWidth * dngHeight * 4; ++i) changed += a[i] != b[i];
    return changed;
}

static void runMultiLayerDNG(BitmapAPI api, const char *path, const unsigned char *seed, int edge) {
    const size_t frameBytes = dngWidth * dngHeight * 4;
    enum { frameCount = 11 };
    unsigned char *frames = malloc((size_t)frameCount * frameBytes);
    require(frames != NULL, "multi-layer DNG frames");
    unsigned char *control = frames;
    unsigned char *aAlone = control + frameBytes;
    unsigned char *bAlone = aAlone + frameBytes;
    unsigned char *caseA = bAlone + frameBytes;
    unsigned char *aHalf = caseA + frameBytes;
    unsigned char *cHalf = aHalf + frameBytes;
    unsigned char *orderedAC = cHalf + frameBytes;
    unsigned char *orderedCA = orderedAC + frameBytes;
    unsigned char *zeroC = orderedCA + frameBytes;
    unsigned char *healAlone = zeroC + frameBytes;
    unsigned char *cloneHeal = healAlone + frameBytes;
    const Point sourceA = {32, 24}, destinationA = {96, 48};
    const Point sourceB = {96, 48}, destinationB = {200, 100};
    const Point sourceC = {40, 60}, destinationC = {98, 50};
    const Point sourceH = {24, 32}, destinationH = {200, 180};
    const uint32_t handleA = createRepairMaskWithCoverage(api, NULL, sourceA, destinationA, 4, 1);
    const uint32_t handleB = createRepairMaskWithCoverage(api, NULL, sourceB, destinationB, 4, 1);
    const uint32_t handleC = createRepairMaskWithCoverage(api, NULL, sourceC, destinationC, 4, 1);
    const uint32_t handleH = createRepairMaskWithCoverage(api, NULL, sourceH, destinationH, 4, 2);
    ICImageFile *analysisSource = api.createSource(path, NULL);
    require(analysisSource != NULL && api.updateCover(handleH, analysisSource) == 0, "Heal analysis");
    api.releaseSource(analysisSource);
    const uint32_t ab[2] = {handleA, handleB}, a1[1] = {handleA}, b1[1] = {handleB};
    const uint32_t ac[2] = {handleA, handleC}, ca[2] = {handleC, handleA};
    const uint32_t c1[1] = {handleC}, az[2] = {handleA, handleC};
    const uint32_t h1[1] = {handleH}, ah[2] = {handleA, handleH};
    const float one[2] = {1, 1}, half[2] = {0.5f, 0.5f}, zeroSecond[2] = {1, 0};
    require(renderLayeredFixture(api, path, seed, edge, NULL, NULL, 0, control) == 0, "unmasked control");
    require(renderLayeredFixture(api, path, seed, edge, a1, one, 1, aAlone) == 0, "layer A alone");
    require(renderLayeredFixture(api, path, seed, edge, b1, one, 1, bAlone) == 0, "layer B alone");
    require(renderLayeredFixture(api, path, seed, edge, ab, one, 2, caseA) == 0, "immutable-source case");
    require(renderLayeredFixture(api, path, seed, edge, a1, half, 1, aHalf) == 0, "layer A half alone");
    require(renderLayeredFixture(api, path, seed, edge, c1, half, 1, cHalf) == 0, "layer C half alone");
    require(renderLayeredFixture(api, path, seed, edge, ac, half, 2, orderedAC) == 0, "ordered A,C");
    require(renderLayeredFixture(api, path, seed, edge, ca, half, 2, orderedCA) == 0, "ordered C,A");
    require(renderLayeredFixture(api, path, seed, edge, az, zeroSecond, 2, zeroC) == 0, "zero-opacity C");
    require(renderLayeredFixture(api, path, seed, edge, h1, one, 1, healAlone) == 0, "Heal alone");
    require(renderLayeredFixture(api, path, seed, edge, ah, one, 2, cloneHeal) == 0, "Clone then Heal");
    require(api.freeMask(handleA) == 0 && api.freeMask(handleB) == 0 &&
            api.freeMask(handleC) == 0 && api.freeMask(handleH) == 0, "multi-layer mask release");
    for (int i = 0; i < frameCount; ++i)
        for (size_t o = 0; o < frameBytes; o += 4)
            require(frames[i * frameBytes + o] == 255, "multi-layer DNG alpha");
    // Immutable-source discrimination: does B in slot 1 read the pre-repair
    // base at its source, or the pixels A painted in slot 0?
    const int bVsBase = frameWindowDistance(caseA, bAlone, 196, 96, 8, 8);
    const int bVsPainted = crossFrameWindowDistance(caseA, 196, 96, aAlone, 92, 44, 8, 8);
    printf("{\"case\":\"multi-layer-immutable-source\",\"edge\":%d,\"layerCount\":2,"
           "\"bDestinationVsBAlone\":%d,\"bDestinationVsAPainted\":%d,"
           "\"bAloneChangedVsControl\":%d",
           edge, bVsBase, bVsPainted,
           frameWindowDistance(bAlone, control, 196, 96, 8, 8));
    printFrameWindow("bAloneDestination", bAlone, 196, 96, 8, 8);
    printFrameWindow("caseADestination", caseA, 196, 96, 8, 8);
    printFrameWindow("aPaintedSource", aAlone, 92, 44, 8, 8);
    printFrameWindow("controlDestination", control, 196, 96, 8, 8);
    printf("}\n");
    // Overlapping destinations at nontrivial opacity, both slot orders.
    printf("{\"case\":\"multi-layer-overlap\",\"edge\":%d,\"overlap\":[94,46,6,6],"
           "\"orderedVsReversedOverlap\":%d,\"orderedACVsAHalf\":%d,\"orderedACVsCHalf\":%d",
           edge, frameWindowDistance(orderedAC, orderedCA, 94, 46, 6, 6),
           frameWindowDistance(orderedAC, aHalf, 94, 46, 6, 6),
           frameWindowDistance(orderedAC, cHalf, 94, 46, 6, 6));
    printFrameWindow("orderedACOverlap", orderedAC, 94, 46, 6, 6);
    printFrameWindow("orderedCAOverlap", orderedCA, 94, 46, 6, 6);
    printFrameWindow("aHalfOverlap", aHalf, 94, 46, 6, 6);
    printFrameWindow("cHalfOverlap", cHalf, 94, 46, 6, 6);
    printf("}\n");
    // Zero-opacity control: an enabled slot at opacity zero behind a full layer.
    printf("{\"case\":\"multi-layer-zero-opacity\",\"edge\":%d,"
           "\"fullFrameDiffVsAAlone\":%d,\"fullFrameDiffVsControl\":%d,"
           "\"cWindowDiffVsControl\":%d",
           edge, frameDifferenceCount(zeroC, aAlone), frameDifferenceCount(zeroC, control),
           frameWindowDistance(zeroC, control, 94, 46, 8, 8));
    printFrameWindow("zeroCWindow", zeroC, 94, 46, 8, 8);
    printFrameWindow("aAloneWindow", aAlone, 94, 46, 8, 8);
    printFrameWindow("controlWindow", control, 94, 46, 8, 8);
    printf("}\n");
    // Clone + analysed Heal in two slots.
    printf("{\"case\":\"multi-layer-clone-heal\",\"edge\":%d,"
           "\"healDestinationVsHealAlone\":%d,\"cloneWindowVsAAlone\":%d",
           edge, frameWindowDistance(cloneHeal, healAlone, 196, 176, 8, 8),
           frameWindowDistance(cloneHeal, aAlone, 92, 44, 8, 8));
    printFrameWindow("healAloneDestination", healAlone, 196, 176, 8, 8);
    printFrameWindow("cloneHealDestination", cloneHeal, 196, 176, 8, 8);
    printFrameWindow("cloneHealCloneWindow", cloneHeal, 92, 44, 8, 8);
    printf("}\n");
    free(frames);
}

// Mode 101: the default Heal brush mode when no source is picked
// (brushModeForCursorTool: 0x1012840cc..0x1012840f0 maps cursor 45 to 101 or
// 102 by an explicit-source flag). Probe what a deferred mode-101 stroke
// does through the public ABI: does EndPath create the Vec, and with which
// automatic source?
static void captureMask(BitmapAPI api, const char *kind, int edge, uint32_t handle);

// Sweep the brush size at one sample point and print each stroke's
// coverage count. The recorded SStroke bounding box is observed with LLDB
// at the SimpleSourceSearch entry (one hit per size); this freezes the
// golden's per-size coverage so the runs stay reproducible.
static void runHealAutoBoxSweep(BitmapAPI api, const char *path, int edge) {
    const Point placed = {32, 24};
    const Point destination = {200, 100};
    const float sizes[] = {3, 5, 7.5, 10, 14, 20, 26, 40, 52, 70};
    const Point places[] = {{10, 10}, {10, 10}, {300, 240}, {0, 0}, {5, 7}};
    const float cornerSizes[] = {26, 40, 7, 70, 26};
    ICImageFile *file = api.createSource(path, NULL);
    require(file != NULL, "box-sweep DNG file");
    for (size_t i = 0; i < sizeof(sizes) / sizeof(sizes[0]) + sizeof(cornerSizes) / sizeof(cornerSizes[0]); ++i) {
        const int corner = i >= sizeof(sizes) / sizeof(sizes[0]);
        const float brushSize = corner ? cornerSizes[i - sizeof(sizes) / sizeof(sizes[0])] : sizes[i];
        const float brush[4] = {brushSize, 50, 100, 100};
        const size_t cornerIndex = i - sizeof(sizes) / sizeof(sizes[0]);
        const int32_t x = corner ? places[cornerIndex].x : destination.x;
        const int32_t y = corner ? places[cornerIndex].y : destination.y;
        const int32_t time = 100;
        const uint32_t handle = createRepairMaskWithCoverage(api, NULL, placed, cloneDestination, 4, 2);
        Guard parameters = guarded(8, edge);
        integer(parameters.data, 0, 0);
        integer(parameters.data, 4, 0);
        protect(&parameters, 0);
        int32_t redraw = 0;
        const int32_t begin = api.beginPath(handle, 101, NULL, parameters.data, NULL, 0);
        int32_t draw = -1, end = -1;
        if (!begin) {
            draw = api.drawPath(handle, 3, 1, brush, &x, &y, &time, &redraw);
            if (!draw) end = api.endPath(handle);
        }
        release(&parameters);
        const int32_t refit = api.updateCover(handle, file);
        int changed = 0;
        for (int row = 0; row < dngHeight; ++row) for (int col = 0; col < dngWidth; ++col) {
            int32_t value = -1;
            if (api.sampleMask(handle, col, row, &value) == 0 &&
                value != initialCoverage(col, row, NULL, cloneDestination, 4)) ++changed;
        }
        printf("{\"case\":\"heal-auto-box-%g@%d,%d\",\"edge\":%d,\"begin\":%d,\"draw\":%d,\"end\":%d,"
               "\"refit\":%d,\"coverageChanged\":%d}\n",
               brushSize, x, y, edge, begin, draw, end, refit, changed);
        require(api.freeMask(handle) == 0, "box-sweep mask release");
    }
    api.releaseSource(file);
}


// Inpaint stage geometries: the wide drag (the un-exercised vertical
// sweep), the tall drag (the horizontal sweep over a tall group), the
// tiny brushes (the small-blob path and the region law at an odd size),
// and a stroke over the archived clone rect (the weightBase combine).
// Each shape gets a fresh Cover with the placed clone dab and one
// mode-101 stroke; updateCover runs the inpaint + search exactly as the
// auto-source probes, so the LLDB entry dumps capture the inpainted
// layer and the conf scratch per shape.
static void runHealInpaintShapes(BitmapAPI api, const char *path, int edge) {
    const Point placed = {32, 24};
    const int32_t wideX[9] = {160, 170, 180, 190, 200, 210, 220, 230, 240};
    const int32_t flatY[9] = {100, 100, 100, 100, 100, 100, 100, 100, 100};
    const int32_t spineX[9] = {200, 200, 200, 200, 200, 200, 200, 200, 200};
    const int32_t tallY[9] = {60, 70, 80, 90, 100, 110, 120, 130, 140};
    const int32_t times[9] = {100, 200, 300, 400, 500, 600, 700, 800, 900};
    const int32_t cloneX = 96, cloneY = 48;
    const struct {
        const char *name;
        float brush[4];
        const int32_t *xs, *ys;
        int32_t count;
    } shapes[] = {
        {"wide", {26, 50, 100, 100}, wideX, flatY, 9},
        {"tall", {26, 50, 100, 100}, spineX, tallY, 9},
        {"tiny2", {2, 50, 100, 100}, &spineX[4], &flatY[4], 1},
        {"tiny5", {5, 50, 100, 100}, &spineX[4], &flatY[4], 1},
        {"overlap", {26, 50, 100, 100}, &cloneX, &cloneY, 1},
    };
    ICImageFile *file = api.createSource(path, NULL);
    require(file != NULL, "inpaint-shapes DNG file");
    for (size_t i = 0; i < sizeof(shapes) / sizeof(shapes[0]); ++i) {
        const uint32_t handle = createRepairMaskWithCoverage(api, NULL, placed, cloneDestination, 4, 2);
        Guard parameters = guarded(8, edge);
        integer(parameters.data, 0, 0);
        integer(parameters.data, 4, 0);
        protect(&parameters, 0);
        int32_t redraw = 0;
        const int32_t begin = api.beginPath(handle, 101, NULL, parameters.data, NULL, 0);
        int32_t draw = -1, end = -1;
        if (!begin) {
            // The deferred repair stroke replays multi-sample paths only
            // through the segment flow: a type-3 head batch then type-2
            // continued batches (the cover-brush-path cases' split law).
            draw = api.drawPath(handle, 3, 1, shapes[i].brush,
                                shapes[i].xs, shapes[i].ys, times, &redraw);
            for (int32_t taken = 1; !draw && taken < shapes[i].count; ++taken) {
                int32_t continued = 0;
                draw = api.drawPath(handle, 2, 1, shapes[i].brush,
                                    shapes[i].xs + taken, shapes[i].ys + taken, times + taken,
                                    &continued);
                redraw |= continued;
            }
            if (!draw) end = api.endPath(handle);
        }
        release(&parameters);
        const int32_t refit = api.updateCover(handle, file);
        int changed = 0;
        for (int row = 0; row < dngHeight; ++row) for (int col = 0; col < dngWidth; ++col) {
            int32_t value = -1;
            if (api.sampleMask(handle, col, row, &value) == 0 &&
                value != initialCoverage(col, row, NULL, cloneDestination, 4)) ++changed;
        }
        printf("{\"case\":\"heal-inpaint-%s\",\"edge\":%d,\"begin\":%d,\"draw\":%d,\"end\":%d,"
               "\"refit\":%d,\"coverageChanged\":%d}\n",
               shapes[i].name, edge, begin, draw, end, refit, changed);
        require(api.freeMask(handle) == 0, "inpaint-shapes mask release");
    }
    api.releaseSource(file);
}

static void runHealAutoSourceDNG(BitmapAPI api, const char *path, int edge, float brushSize,
                                 const char *forcedKind) {
    const Point placed = {32, 24};
    const float brush[4] = {brushSize, 50, 100, 100};
    const int32_t strokes[5][2] = {{200, 100}, {100, 180}, {10, 10}, {300, 240}, {160, 128}};
    ICImageFile *file = api.createSource(path, NULL);
    require(file != NULL, "auto-source DNG file");
    for (int variant = 0; variant < 5; ++variant)
    for (int analysed = 0; analysed < 2; ++analysed) {
        const int32_t x = strokes[variant][0], y = strokes[variant][1];
        const int32_t time = 100;
        const uint32_t handle = createRepairMaskWithCoverage(api, NULL, placed, cloneDestination, 4, 2);
        char kind[40];
        const char *sizeKind = forcedKind ? forcedKind :
                                (brushSize >= 140 ? "giant-" :
                                 (brushSize >= 60 ? "huge-" : (brushSize > 10 ? "big-" : "")));
        snprintf(kind, sizeof(kind), "heal-auto-%s%s-%d,%d", sizeKind,
                 analysed ? "analysed" : "bare", (int)x, (int)y);
        if (analysed) require(api.updateCover(handle, file) == 0, "auto-source Heal analysis");
        Guard parameters = guarded(8, edge);
        integer(parameters.data, 0, 0);
        integer(parameters.data, 4, 0);
        protect(&parameters, 0);
        int32_t redraw = 0;
        const int32_t begin = api.beginPath(handle, 101, NULL, parameters.data, NULL, 0);
        int32_t draw = -1, end = -1;
        Arrow arrows[4] = {0};
        uint32_t count = 0;
        int32_t info = -1;
        if (!begin) {
            draw = api.drawPath(handle, 3, 1, brush, &x, &y, &time, &redraw);
            if (!draw) end = api.endPath(handle);
            info = api.getArrow(handle, 4, arrows, &count);
        }
        release(&parameters);
        printf("{\"case\":\"%s\",\"edge\":%d,\"begin\":%d,\"draw\":%d,\"end\":%d,"
               "\"redraw\":%d,\"getArrow\":%d,\"count\":%u",
               kind, edge, begin, draw, end, redraw, info, count);
        if (info == 0) {
            printf(",\"arrows\":[");
            for (uint32_t i = 0; i < count; ++i) {
                printf("%s{\"type\":%u,\"options\":%u,\"id\":%d,\"source\":[%g,%g],"
                       "\"destination\":[%g,%g]}",
                       i ? "," : "", arrows[i].type, arrows[i].options, arrows[i].id,
                       arrows[i].source.x, arrows[i].source.y,
                       arrows[i].destination.x, arrows[i].destination.y);
            }
            printf("]");
        }
        // Does resolving the Cover against the image afterwards create the
        // pending arrow, or is the automatic source an app-side decision?
        int32_t refit = -1;
        Arrow refitArrows[4] = {0};
        uint32_t refitCount = 0;
        if (!begin && !draw && !end) {
            refit = api.updateCover(handle, file);
            refitCount = (uint32_t)-1;
            if (refit == 0) api.getArrow(handle, 4, refitArrows, &refitCount);
        }
        printf(",\"refit\":%d,\"refitCount\":%u", refit, refitCount);
        if (refit == 0 && refitCount != (uint32_t)-1 && refitCount <= 4) {
            printf(",\"refitArrows\":[");
            for (uint32_t i = 0; i < refitCount; ++i) {
                printf("%s{\"type\":%u,\"options\":%u,\"id\":%d,\"source\":[%g,%g],"
                       "\"destination\":[%g,%g]}",
                       i ? "," : "", refitArrows[i].type, refitArrows[i].options, refitArrows[i].id,
                       refitArrows[i].source.x, refitArrows[i].source.y,
                       refitArrows[i].destination.x, refitArrows[i].destination.y);
            }
            printf("]");
        }
        // The deferred stroke's coverage, if any, plus the saved archive.
        int changed = 0;
        for (int row = 0; row < dngHeight; ++row) for (int col = 0; col < dngWidth; ++col) {
            int32_t value = -1;
            if (api.sampleMask(handle, col, row, &value) == 0 &&
                value != initialCoverage(col, row, NULL, cloneDestination, 4)) ++changed;
        }
        printf(",\"coverageChanged\":%d", changed);
        captureMask(api, kind, edge, handle);
        printf("}\n");
        require(api.freeMask(handle) == 0, "auto-source mask release");
    }
    api.releaseSource(file);
}

// A mode-101 stroke over an ERASED Heal cover: does the search's live cover
// keep the erased Vec's sealed rect (the vec-rect model, the hole refilled)
// or carry the actual erased drawing (the drawing model, the hole present)?
// The placed Heal is analysed, its coverage erased at the same spot, and the
// mode-101 stroke then drawn on the erased area; the LLDB cover dump at the
// search decides between the two models.
static void runHealAutoErasedDNG(BitmapAPI api, const char *path, int edge) {
    const Point placed = {32, 24};
    const float eraseBrush[4] = {12, 100, 100, 100};
    const float brush[4] = {16, 50, 100, 100};
    const int32_t at[2] = {96, 48};
    ICImageFile *file = api.createSource(path, NULL);
    require(file != NULL, "auto-erased DNG file");
    const uint32_t handle = createRepairMaskWithCoverage(api, NULL, placed, cloneDestination, 4, 2);
    require(api.updateCover(handle, file) == 0, "auto-erased cover analysis");
    Arrow records[4] = {0};
    uint32_t count = 0;
    require(api.getArrow(handle, 4, records, &count) == 0 && count == 1, "auto-erased placed arrow");
    const int32_t arrowID = records[0].id;
    int32_t grayPlaced = -1, grayErased = -1;
    require(api.sampleMask(handle, at[0], at[1], &grayPlaced) == 0, "auto-erased before sample");
    // The erase over the placed arrow's coverage (the odd blend, mode 3).
    Guard eraseParameters = guarded(8, edge);
    integer(eraseParameters.data, 0, 0);
    integer(eraseParameters.data, 4, arrowID);
    protect(&eraseParameters, 0);
    int32_t redraw = 0;
    int32_t ex = at[0], ey = at[1], time = 100;
    const int32_t eraseBegin = api.beginPath(handle, 3, NULL, eraseParameters.data, NULL, 0);
    int32_t eraseDraw = -1, eraseEnd = -1;
    if (!eraseBegin)
        eraseDraw = api.drawPath(handle, 3, 1, eraseBrush, &ex, &ey, &time, &redraw);
    if (!eraseDraw && !eraseBegin) eraseEnd = api.endPath(handle);
    release(&eraseParameters);
    require(api.sampleMask(handle, at[0], at[1], &grayErased) == 0, "auto-erased after sample");
    // The mode-101 stroke at the erased spot (deferred, arrow id 0).
    Guard parameters = guarded(8, edge);
    integer(parameters.data, 0, 0);
    integer(parameters.data, 4, 0);
    protect(&parameters, 0);
    int32_t sx = at[0], sy = at[1];
    const int32_t begin = api.beginPath(handle, 101, NULL, parameters.data, NULL, 0);
    int32_t draw = -1, end = -1;
    if (!begin) draw = api.drawPath(handle, 3, 1, brush, &sx, &sy, &time, &redraw);
    if (!draw && !begin) end = api.endPath(handle);
    release(&parameters);
    int32_t refit = -1;
    Arrow refitArrows[4] = {0};
    uint32_t refitCount = 0;
    if (!begin && !draw && !end) {
        refit = api.updateCover(handle, file);
        refitCount = (uint32_t)-1;
        if (refit == 0) api.getArrow(handle, 4, refitArrows, &refitCount);
    }
    printf("{\"case\":\"heal-auto-erased\",\"edge\":%d,\"erase\":{\"begin\":%d,\"draw\":%d,\"end\":%d},"
           "\"gray\":[%d,%d],\"stroke\":{\"begin\":%d,\"draw\":%d,\"end\":%d,\"redraw\":%d},"
           "\"refit\":%d,\"refitCount\":%u,\"refitArrows\":[",
           edge, eraseBegin, eraseDraw, eraseEnd, grayPlaced, grayErased,
           begin, draw, end, redraw, refit, refitCount);
    if (refit == 0 && refitCount != (uint32_t)-1 && refitCount <= 4) {
        for (uint32_t i = 0; i < refitCount; ++i)
            printf("%s{\"type\":%u,\"options\":%u,\"id\":%d,\"source\":[%g,%g],\"destination\":[%g,%g]}",
                   i ? "," : "", refitArrows[i].type, refitArrows[i].options, refitArrows[i].id,
                   refitArrows[i].source.x, refitArrows[i].source.y,
                   refitArrows[i].destination.x, refitArrows[i].destination.y);
    }
    printf("]}\n");
    require(api.freeMask(handle) == 0, "auto-erased mask release");
    api.releaseSource(file);
}

// The reload question: the erase vecs live only in the drawBuf and are not
// serialized in Cover, so a RELOADED document's vec list is rebuilt from the
// archived arrows alone. Does the search's live cover then show the REFILLED
// sealed rect (the erase subtraction lost with the vecs) or does the load
// rebuild the erase somehow? Same erased-Heal scenario as above, with a
// Save64/Load64 round-trip between the erase and the mode-101 stroke; the
// LLDB cover dump on the reopened handle decides.

// The component-editing question: a plain mode-0 brush stroke on a loaded
// COMPOUND mask (two 16x5 drawing primitives composed into a type-255 root,
// the same archive the composite interop suite authors). Does the original
// APPEND the stroke as a new component of the graph, overwrite a component,
// or refuse? The saved archive and a few coverage samples answer it.
static const unsigned char compound[] = {
    0x04, 0x58, 0x43, 0x6f, 0x6e, 0xc0, 0x42, 0x06, 0xbe, 0xba, 0xfe, 0xca, 0x00, 0x02, 0x04, 0x54,
    0x59, 0x50, 0x45, 0xc0, 0x00, 0x0f, 0x43, 0x61, 0x70, 0x74, 0x75, 0x72, 0x65, 0x4f, 0x6e, 0x65,
    0x20, 0x4d, 0x61, 0x73, 0x6b, 0xfe, 0x18, 0x03, 0x56, 0x45, 0x52, 0x00, 0x00, 0x02, 0x03, 0x00,
    0xfe, 0x0a, 0xff, 0xff, 0x08, 0x4d, 0x61, 0x73, 0x6b, 0x49, 0x6e, 0x66, 0x6f, 0x00, 0x22, 0x00,
    0x03, 0x48, 0x64, 0x72, 0x00, 0x22, 0xff, 0x18, 0x03, 0x00, 0x00, 0x00, 0x10, 0x00, 0x00, 0x00,
    0x05, 0x00, 0x00, 0x00, 0x0c, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0xfe, 0x21, 0xff, 0xff, 0x09, 0x4d, 0x61, 0x73, 0x6b, 0x49, 0x6e, 0x64, 0x65, 0x78, 0x00, 0x22,
    0xff, 0xff, 0xff, 0x04, 0x00, 0x00, 0x00, 0x00, 0x08, 0x55, 0x73, 0x65, 0x72, 0x49, 0x6e, 0x66,
    0x6f, 0x00, 0x22, 0x00, 0x04, 0x49, 0x6e, 0x66, 0x6f, 0x00, 0x22, 0x24, 0x31, 0x31, 0x31, 0x31,
    0x31, 0x31, 0x31, 0x31, 0x2d, 0x31, 0x31, 0x31, 0x31, 0x2d, 0x31, 0x31, 0x31, 0x31, 0x2d, 0x31,
    0x31, 0x31, 0x31, 0x2d, 0x31, 0x31, 0x31, 0x31, 0x31, 0x31, 0x31, 0x31, 0x31, 0x31, 0x31, 0x31,
    0xfe, 0x2d, 0xff, 0xff, 0x04, 0x4e, 0x61, 0x6d, 0x65, 0x00, 0x22, 0x03, 0x00, 0xff, 0x11, 0xfe,
    0x0c, 0xfe, 0x41, 0x4a, 0x08, 0x4d, 0x61, 0x73, 0x6b, 0x54, 0x79, 0x70, 0x65, 0x00, 0x22, 0x04,
    0x00, 0x00, 0x00, 0x00, 0xfe, 0x11, 0xff, 0xff, 0x09, 0x43, 0x6f, 0x6d, 0x70, 0x50, 0x61, 0x72,
    0x61, 0x6d, 0x00, 0x22, 0xff, 0xff, 0xff, 0x10, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x80, 0x3f,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xfe, 0x21, 0x03, 0x4d, 0x61, 0x70, 0x00, 0x00,
    0x03, 0x09, 0x00, 0x00, 0xfe, 0x0b, 0xfe, 0x42, 0x63, 0xff, 0xff, 0xff, 0x09, 0x4d, 0x61, 0x73,
    0x6b, 0x49, 0x6e, 0x64, 0x65, 0x78, 0x00, 0x22, 0xff, 0xff, 0xff, 0x04, 0x01, 0x00, 0x00, 0x00,
    0x08, 0x55, 0x73, 0x65, 0x72, 0x49, 0x6e, 0x66, 0x6f, 0x00, 0x22, 0x00, 0x04, 0x49, 0x6e, 0x66,
    0x6f, 0x00, 0x22, 0x24, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x2d, 0x32, 0x32, 0x32,
    0x32, 0x2d, 0x32, 0x32, 0x32, 0x32, 0x2d, 0x32, 0x32, 0x32, 0x32, 0x2d, 0x32, 0x32, 0x32, 0x32,
    0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0xfe, 0x2d, 0xff, 0xff, 0x04, 0x4e, 0x61, 0x6d,
    0x65, 0x00, 0x22, 0x0f, 0x6f, 0x70, 0x61, 0x71, 0x75, 0x65, 0x20, 0x6d, 0x65, 0x74, 0x61, 0x64,
    0x61, 0x74, 0x61, 0xfe, 0x18, 0xfe, 0x41, 0x56, 0x08, 0x4d, 0x61, 0x73, 0x6b, 0x54, 0x79, 0x70,
    0x65, 0x00, 0x22, 0x04, 0x00, 0x00, 0x00, 0x00, 0xfe, 0x11, 0xff, 0xff, 0x09, 0x43, 0x6f, 0x6d,
    0x70, 0x50, 0x61, 0x72, 0x61, 0x6d, 0x00, 0x22, 0xff, 0xff, 0xff, 0x10, 0x01, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x80, 0x3f, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xfe, 0x21, 0x03, 0x4d,
    0x61, 0x70, 0x00, 0x00, 0x01, 0x08, 0xfe, 0x09, 0xfe, 0x42, 0x6d, 0xff, 0x09, 0x4d, 0x61, 0x73,
    0x6b, 0x49, 0x6e, 0x64, 0x65, 0x78, 0x00, 0x22, 0xff, 0xff, 0xff, 0x04, 0x02, 0x00, 0x00, 0x00,
    0x08, 0x55, 0x73, 0x65, 0x72, 0x49, 0x6e, 0x66, 0x6f, 0x00, 0x22, 0x00, 0x04, 0x49, 0x6e, 0x66,
    0x6f, 0x00, 0x22, 0x24, 0x35, 0x35, 0x35, 0x35, 0x35, 0x35, 0x35, 0x35, 0x2d, 0x35, 0x35, 0x35,
    0x35, 0x2d, 0x35, 0x35, 0x35, 0x35, 0x2d, 0x35, 0x35, 0x35, 0x35, 0x2d, 0x35, 0x35, 0x35, 0x35,
    0x35, 0x35, 0x35, 0x35, 0x35, 0x35, 0x35, 0x35, 0xfe, 0x2d, 0xff, 0xff, 0x04, 0x4e, 0x61, 0x6d,
    0x65, 0x00, 0x22, 0x00, 0xfe, 0x09, 0xfe, 0x41, 0x47, 0xff, 0xff, 0xff, 0x08, 0x4d, 0x61, 0x73,
    0x6b, 0x54, 0x79, 0x70, 0x65, 0x00, 0x22, 0x04, 0xff, 0x00, 0x00, 0x00, 0xfe, 0x11, 0xff, 0xff,
    0x09, 0x43, 0x6f, 0x6d, 0x70, 0x50, 0x61, 0x72, 0x61, 0x6d, 0x00, 0x22, 0xff, 0xff, 0xff, 0x10,
    0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x80, 0x3f, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0xfe, 0x21, 0xff, 0xff, 0x0d, 0x43, 0x6f, 0x6d, 0x70, 0x6f, 0x73, 0x69, 0x74, 0x65, 0x4d, 0x61,
    0x73, 0x6b, 0x00, 0x22, 0xff, 0xff, 0xff, 0x04, 0x02, 0x00, 0x00, 0x00, 0x09, 0x4d, 0x61, 0x73,
    0x6b, 0x49, 0x6e, 0x64, 0x65, 0x78, 0x00, 0x22, 0xff, 0xff, 0xff, 0x04, 0x00, 0x00, 0x00, 0x00,
    0x08, 0x55, 0x73, 0x65, 0x72, 0x49, 0x6e, 0x66, 0x6f, 0x00, 0x22, 0x00, 0x04, 0x49, 0x6e, 0x66,
    0x6f, 0x00, 0x22, 0x24, 0x33, 0x33, 0x33, 0x33, 0x33, 0x33, 0x33, 0x33, 0x2d, 0x33, 0x33, 0x33,
    0x33, 0x2d, 0x33, 0x33, 0x33, 0x33, 0x2d, 0x33, 0x33, 0x33, 0x33, 0x2d, 0x33, 0x33, 0x33, 0x33,
    0x33, 0x33, 0x33, 0x33, 0x33, 0x33, 0x33, 0x33, 0xfe, 0x2d, 0xff, 0xff, 0x04, 0x4e, 0x61, 0x6d,
    0x65, 0x00, 0x22, 0x03, 0x00, 0xff, 0x11, 0xfe, 0x0c, 0xfe, 0x41, 0x4a, 0x08, 0x4d, 0x61, 0x73,
    0x6b, 0x54, 0x79, 0x70, 0x65, 0x00, 0x22, 0x04, 0x00, 0x00, 0x00, 0x00, 0xfe, 0x11, 0xff, 0xff,
    0x09, 0x43, 0x6f, 0x6d, 0x70, 0x50, 0x61, 0x72, 0x61, 0x6d, 0x00, 0x22, 0xff, 0xff, 0xff, 0x10,
    0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x80, 0x3f, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0xfe, 0x21, 0x03, 0x4d, 0x61, 0x70, 0x00, 0x00, 0x03, 0x09, 0x00, 0x00, 0xfe, 0x0b, 0xfe, 0x42,
    0x63, 0xff, 0xff, 0xff, 0x09, 0x4d, 0x61, 0x73, 0x6b, 0x49, 0x6e, 0x64, 0x65, 0x78, 0x00, 0x22,
    0xff, 0xff, 0xff, 0x04, 0x01, 0x00, 0x00, 0x00, 0x08, 0x55, 0x73, 0x65, 0x72, 0x49, 0x6e, 0x66,
    0x6f, 0x00, 0x22, 0x00, 0x04, 0x49, 0x6e, 0x66, 0x6f, 0x00, 0x22, 0x24, 0x34, 0x34, 0x34, 0x34,
    0x34, 0x34, 0x34, 0x34, 0x2d, 0x34, 0x34, 0x34, 0x34, 0x2d, 0x34, 0x34, 0x34, 0x34, 0x2d, 0x34,
    0x34, 0x34, 0x34, 0x2d, 0x34, 0x34, 0x34, 0x34, 0x34, 0x34, 0x34, 0x34, 0x34, 0x34, 0x34, 0x34,
    0xfe, 0x2d, 0xff, 0xff, 0x04, 0x4e, 0x61, 0x6d, 0x65, 0x00, 0x22, 0x0f, 0x6f, 0x70, 0x61, 0x71,
    0x75, 0x65, 0x20, 0x6d, 0x65, 0x74, 0x61, 0x64, 0x61, 0x74, 0x61, 0xfe, 0x18, 0xfe, 0x41, 0x56,
    0x08, 0x4d, 0x61, 0x73, 0x6b, 0x54, 0x79, 0x70, 0x65, 0x00, 0x22, 0x04, 0x00, 0x00, 0x00, 0x00,
    0xfe, 0x11, 0xff, 0xff, 0x09, 0x43, 0x6f, 0x6d, 0x70, 0x50, 0x61, 0x72, 0x61, 0x6d, 0x00, 0x22,
    0xff, 0xff, 0xff, 0x10, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x3f, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0xfe, 0x21, 0x03, 0x4d, 0x61, 0x70, 0x00, 0x00, 0x01, 0x08, 0xfe, 0x09,
    0xfe, 0x42, 0x6d, 0xfe, 0x45, 0x70, 0xfe, 0x48, 0x4b, 0xfe, 0x4e, 0x56, 0x03, 0x42, 0x6c, 0x6b,
    0x00, 0x22, 0x00, 0xff, 0x03, 0x48, 0x64, 0x72, 0x00, 0x22, 0xff, 0x10, 0x02, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xfe, 0x19, 0xff, 0xff,
    0x03, 0x49, 0x64, 0x78, 0x00, 0x22, 0xff, 0x04, 0x74, 0x00, 0x74, 0x00, 0xfe, 0x0d, 0x03, 0x64,
    0x61, 0x74, 0x00, 0x00, 0x43, 0x68, 0x02, 0x25, 0xff, 0x3f, 0xf0, 0x80, 0xbe, 0xeb, 0x07, 0xef,
    0x07, 0xef, 0x07, 0xef, 0x07, 0xeb, 0xf0, 0x8e, 0xbf, 0x02, 0x25, 0x63, 0x63, 0x63, 0x63, 0x63,
    0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x25, 0x25, 0x25, 0x25, 0x63, 0x63, 0x63, 0x63, 0x63,
    0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x25, 0x25, 0x25, 0x25, 0x63, 0x63, 0x63, 0x63, 0x63,
    0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x25, 0x25, 0x25, 0x25, 0x63, 0x63, 0x63, 0x63, 0x63,
    0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x25, 0x25, 0xb0, 0x63, 0x63, 0x2a, 0x4f, 0xe0, 0x05,
    0x63, 0x63, 0x63, 0x63, 0x96, 0xbb, 0x4c, 0x71, 0x63, 0x63, 0x63, 0x63, 0x02, 0x27, 0xb8, 0xdd,
    0x63, 0x63, 0x63, 0x63, 0x6e, 0x93, 0x24, 0x49, 0x63, 0x63, 0x02, 0xad, 0xff, 0x3f, 0xf0, 0x80,
    0xbe, 0xeb, 0x07, 0xef, 0x07, 0xef, 0x07, 0xef, 0x07, 0xeb, 0xf0, 0x8e, 0xbf, 0x02, 0x25, 0x63,
    0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x25, 0x25, 0x25, 0x25, 0x63,
    0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x25, 0x25, 0x25, 0x25, 0x63,
    0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x25, 0x25, 0x25, 0x25, 0x63,
    0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x25, 0x25, 0x28, 0x63, 0x63,
    0xa2, 0xc7, 0x58, 0x7d, 0x63, 0x63, 0x63, 0x63, 0x0e, 0x33, 0xc4, 0xe9, 0x63, 0x63, 0x63, 0x63,
    0x7a, 0x9f, 0x30, 0x55, 0x63, 0x63, 0x63, 0x63, 0xe6, 0x0b, 0x9c, 0xc1, 0x63, 0x63, 0xfe, 0x43,
    0x71, 0xfe, 0x44, 0x66, 0xfe, 0x53, 0x75,
};

static const unsigned char compoundReversed[] = {
    0x04, 0x58, 0x43, 0x6f, 0x6e, 0xc0, 0x42, 0x06, 0xbe, 0xba, 0xfe, 0xca, 0x00, 0x02, 0x04, 0x54,
    0x59, 0x50, 0x45, 0xc0, 0x00, 0x0f, 0x43, 0x61, 0x70, 0x74, 0x75, 0x72, 0x65, 0x4f, 0x6e, 0x65,
    0x20, 0x4d, 0x61, 0x73, 0x6b, 0xfe, 0x18, 0x03, 0x56, 0x45, 0x52, 0x00, 0x00, 0x02, 0x03, 0x00,
    0xfe, 0x0a, 0xff, 0xff, 0x08, 0x4d, 0x61, 0x73, 0x6b, 0x49, 0x6e, 0x66, 0x6f, 0x00, 0x22, 0x00,
    0x03, 0x48, 0x64, 0x72, 0x00, 0x22, 0xff, 0x18, 0x03, 0x00, 0x00, 0x00, 0x10, 0x00, 0x00, 0x00,
    0x05, 0x00, 0x00, 0x00, 0x0c, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0xfe, 0x21, 0xff, 0xff, 0x09, 0x4d, 0x61, 0x73, 0x6b, 0x49, 0x6e, 0x64, 0x65, 0x78, 0x00, 0x22,
    0xff, 0xff, 0xff, 0x04, 0x00, 0x00, 0x00, 0x00, 0x08, 0x55, 0x73, 0x65, 0x72, 0x49, 0x6e, 0x66,
    0x6f, 0x00, 0x22, 0x00, 0x04, 0x49, 0x6e, 0x66, 0x6f, 0x00, 0x22, 0x24, 0x31, 0x31, 0x31, 0x31,
    0x31, 0x31, 0x31, 0x31, 0x2d, 0x31, 0x31, 0x31, 0x31, 0x2d, 0x31, 0x31, 0x31, 0x31, 0x2d, 0x31,
    0x31, 0x31, 0x31, 0x2d, 0x31, 0x31, 0x31, 0x31, 0x31, 0x31, 0x31, 0x31, 0x31, 0x31, 0x31, 0x31,
    0xfe, 0x2d, 0xff, 0xff, 0x04, 0x4e, 0x61, 0x6d, 0x65, 0x00, 0x22, 0x03, 0x00, 0xff, 0x11, 0xfe,
    0x0c, 0xfe, 0x41, 0x4a, 0x08, 0x4d, 0x61, 0x73, 0x6b, 0x54, 0x79, 0x70, 0x65, 0x00, 0x22, 0x04,
    0x00, 0x00, 0x00, 0x00, 0xfe, 0x11, 0xff, 0xff, 0x09, 0x43, 0x6f, 0x6d, 0x70, 0x50, 0x61, 0x72,
    0x61, 0x6d, 0x00, 0x22, 0xff, 0xff, 0xff, 0x10, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x80, 0x3f,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xfe, 0x21, 0x03, 0x4d, 0x61, 0x70, 0x00, 0x00,
    0x03, 0x09, 0x00, 0x00, 0xfe, 0x0b, 0xfe, 0x42, 0x63, 0xff, 0xff, 0xff, 0x09, 0x4d, 0x61, 0x73,
    0x6b, 0x49, 0x6e, 0x64, 0x65, 0x78, 0x00, 0x22, 0xff, 0xff, 0xff, 0x04, 0x01, 0x00, 0x00, 0x00,
    0x08, 0x55, 0x73, 0x65, 0x72, 0x49, 0x6e, 0x66, 0x6f, 0x00, 0x22, 0x00, 0x04, 0x49, 0x6e, 0x66,
    0x6f, 0x00, 0x22, 0x24, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x2d, 0x32, 0x32, 0x32,
    0x32, 0x2d, 0x32, 0x32, 0x32, 0x32, 0x2d, 0x32, 0x32, 0x32, 0x32, 0x2d, 0x32, 0x32, 0x32, 0x32,
    0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0xfe, 0x2d, 0xff, 0xff, 0x04, 0x4e, 0x61, 0x6d,
    0x65, 0x00, 0x22, 0x0f, 0x6f, 0x70, 0x61, 0x71, 0x75, 0x65, 0x20, 0x6d, 0x65, 0x74, 0x61, 0x64,
    0x61, 0x74, 0x61, 0xfe, 0x18, 0xfe, 0x41, 0x56, 0x08, 0x4d, 0x61, 0x73, 0x6b, 0x54, 0x79, 0x70,
    0x65, 0x00, 0x22, 0x04, 0x00, 0x00, 0x00, 0x00, 0xfe, 0x11, 0xff, 0xff, 0x09, 0x43, 0x6f, 0x6d,
    0x70, 0x50, 0x61, 0x72, 0x61, 0x6d, 0x00, 0x22, 0xff, 0xff, 0xff, 0x10, 0x01, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x80, 0x3f, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xfe, 0x21, 0x03, 0x4d,
    0x61, 0x70, 0x00, 0x00, 0x01, 0x08, 0xfe, 0x09, 0xfe, 0x42, 0x6d, 0xff, 0x09, 0x4d, 0x61, 0x73,
    0x6b, 0x49, 0x6e, 0x64, 0x65, 0x78, 0x00, 0x22, 0xff, 0xff, 0xff, 0x04, 0x02, 0x00, 0x00, 0x00,
    0x08, 0x55, 0x73, 0x65, 0x72, 0x49, 0x6e, 0x66, 0x6f, 0x00, 0x22, 0x00, 0x04, 0x49, 0x6e, 0x66,
    0x6f, 0x00, 0x22, 0x24, 0x36, 0x36, 0x36, 0x36, 0x36, 0x36, 0x36, 0x36, 0x2d, 0x36, 0x36, 0x36,
    0x36, 0x2d, 0x36, 0x36, 0x36, 0x36, 0x2d, 0x36, 0x36, 0x36, 0x36, 0x2d, 0x36, 0x36, 0x36, 0x36,
    0x36, 0x36, 0x36, 0x36, 0x36, 0x36, 0x36, 0x36, 0xfe, 0x2d, 0xff, 0xff, 0x04, 0x4e, 0x61, 0x6d,
    0x65, 0x00, 0x22, 0x00, 0xfe, 0x09, 0xfe, 0x41, 0x47, 0xff, 0xff, 0xff, 0x08, 0x4d, 0x61, 0x73,
    0x6b, 0x54, 0x79, 0x70, 0x65, 0x00, 0x22, 0x04, 0xff, 0x00, 0x00, 0x00, 0xfe, 0x11, 0xff, 0xff,
    0x09, 0x43, 0x6f, 0x6d, 0x70, 0x50, 0x61, 0x72, 0x61, 0x6d, 0x00, 0x22, 0xff, 0xff, 0xff, 0x10,
    0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x80, 0x3f, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0xfe, 0x21, 0xff, 0xff, 0x0d, 0x43, 0x6f, 0x6d, 0x70, 0x6f, 0x73, 0x69, 0x74, 0x65, 0x4d, 0x61,
    0x73, 0x6b, 0x00, 0x22, 0xff, 0xff, 0xff, 0x04, 0x02, 0x00, 0x00, 0x00, 0x09, 0x4d, 0x61, 0x73,
    0x6b, 0x49, 0x6e, 0x64, 0x65, 0x78, 0x00, 0x22, 0xff, 0xff, 0xff, 0x04, 0x00, 0x00, 0x00, 0x00,
    0x08, 0x55, 0x73, 0x65, 0x72, 0x49, 0x6e, 0x66, 0x6f, 0x00, 0x22, 0x00, 0x04, 0x49, 0x6e, 0x66,
    0x6f, 0x00, 0x22, 0x24, 0x34, 0x34, 0x34, 0x34, 0x34, 0x34, 0x34, 0x34, 0x2d, 0x34, 0x34, 0x34,
    0x34, 0x2d, 0x34, 0x34, 0x34, 0x34, 0x2d, 0x34, 0x34, 0x34, 0x34, 0x2d, 0x34, 0x34, 0x34, 0x34,
    0x34, 0x34, 0x34, 0x34, 0x34, 0x34, 0x34, 0x34, 0xfe, 0x2d, 0xff, 0xff, 0x04, 0x4e, 0x61, 0x6d,
    0x65, 0x00, 0x22, 0x0f, 0x6f, 0x70, 0x61, 0x71, 0x75, 0x65, 0x20, 0x6d, 0x65, 0x74, 0x61, 0x64,
    0x61, 0x74, 0x61, 0xfe, 0x18, 0xfe, 0x41, 0x56, 0x08, 0x4d, 0x61, 0x73, 0x6b, 0x54, 0x79, 0x70,
    0x65, 0x00, 0x22, 0x04, 0x00, 0x00, 0x00, 0x00, 0xfe, 0x11, 0xff, 0xff, 0x09, 0x43, 0x6f, 0x6d,
    0x70, 0x50, 0x61, 0x72, 0x61, 0x6d, 0x00, 0x22, 0xff, 0xff, 0xff, 0x10, 0x01, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x3f, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xfe, 0x21, 0x03, 0x4d,
    0x61, 0x70, 0x00, 0x00, 0x01, 0x08, 0xfe, 0x09, 0xfe, 0x42, 0x6d, 0xff, 0x09, 0x4d, 0x61, 0x73,
    0x6b, 0x49, 0x6e, 0x64, 0x65, 0x78, 0x00, 0x22, 0xff, 0xff, 0xff, 0x04, 0x01, 0x00, 0x00, 0x00,
    0x08, 0x55, 0x73, 0x65, 0x72, 0x49, 0x6e, 0x66, 0x6f, 0x00, 0x22, 0x00, 0x04, 0x49, 0x6e, 0x66,
    0x6f, 0x00, 0x22, 0x24, 0x33, 0x33, 0x33, 0x33, 0x33, 0x33, 0x33, 0x33, 0x2d, 0x33, 0x33, 0x33,
    0x33, 0x2d, 0x33, 0x33, 0x33, 0x33, 0x2d, 0x33, 0x33, 0x33, 0x33, 0x2d, 0x33, 0x33, 0x33, 0x33,
    0x33, 0x33, 0x33, 0x33, 0x33, 0x33, 0x33, 0x33, 0xfe, 0x2d, 0xff, 0xff, 0x04, 0x4e, 0x61, 0x6d,
    0x65, 0x00, 0x22, 0x03, 0x00, 0xff, 0x11, 0xfe, 0x0c, 0xfe, 0x41, 0x4a, 0x08, 0x4d, 0x61, 0x73,
    0x6b, 0x54, 0x79, 0x70, 0x65, 0x00, 0x22, 0x04, 0x00, 0x00, 0x00, 0x00, 0xfe, 0x11, 0xff, 0xff,
    0x09, 0x43, 0x6f, 0x6d, 0x70, 0x50, 0x61, 0x72, 0x61, 0x6d, 0x00, 0x22, 0xff, 0xff, 0xff, 0x10,
    0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x80, 0x3f, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0xfe, 0x21, 0x03, 0x4d, 0x61, 0x70, 0x00, 0x00, 0x03, 0x09, 0x00, 0x00, 0xfe, 0x0b, 0xfe, 0x42,
    0x63, 0xfe, 0x45, 0x6e, 0xfe, 0x48, 0x49, 0xfe, 0x4e, 0x54, 0xff, 0xff, 0x03, 0x42, 0x6c, 0x6b,
    0x00, 0x22, 0x00, 0xff, 0x03, 0x48, 0x64, 0x72, 0x00, 0x22, 0xff, 0x10, 0x02, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xfe, 0x19, 0xff, 0xff,
    0x03, 0x49, 0x64, 0x78, 0x00, 0x22, 0xff, 0x04, 0x74, 0x00, 0x74, 0x00, 0xfe, 0x0d, 0x03, 0x64,
    0x61, 0x74, 0x00, 0x00, 0x43, 0x68, 0x02, 0x25, 0xff, 0x3f, 0xf0, 0x80, 0xbe, 0xeb, 0x07, 0xef,
    0x07, 0xef, 0x07, 0xef, 0x07, 0xeb, 0xf0, 0x8e, 0xbf, 0x02, 0x25, 0x63, 0x63, 0x63, 0x63, 0x63,
    0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x25, 0x25, 0x25, 0x25, 0x63, 0x63, 0x63, 0x63, 0x63,
    0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x25, 0x25, 0x25, 0x25, 0x63, 0x63, 0x63, 0x63, 0x63,
    0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x25, 0x25, 0x25, 0x25, 0x63, 0x63, 0x63, 0x63, 0x63,
    0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x25, 0x25, 0xb0, 0x63, 0x63, 0x2a, 0x4f, 0xe0, 0x05,
    0x63, 0x63, 0x63, 0x63, 0x96, 0xbb, 0x4c, 0x71, 0x63, 0x63, 0x63, 0x63, 0x02, 0x27, 0xb8, 0xdd,
    0x63, 0x63, 0x63, 0x63, 0x6e, 0x93, 0x24, 0x49, 0x63, 0x63, 0x02, 0xad, 0xff, 0x3f, 0xf0, 0x80,
    0xbe, 0xeb, 0x07, 0xef, 0x07, 0xef, 0x07, 0xef, 0x07, 0xeb, 0xf0, 0x8e, 0xbf, 0x02, 0x25, 0x63,
    0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x25, 0x25, 0x25, 0x25, 0x63,
    0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x25, 0x25, 0x25, 0x25, 0x63,
    0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x25, 0x25, 0x25, 0x25, 0x63,
    0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x63, 0x25, 0x25, 0x28, 0x63, 0x63,
    0xa2, 0xc7, 0x58, 0x7d, 0x63, 0x63, 0x63, 0x63, 0x0e, 0x33, 0xc4, 0xe9, 0x63, 0x63, 0x63, 0x63,
    0x7a, 0x9f, 0x30, 0x55, 0x63, 0x63, 0x63, 0x63, 0xe6, 0x0b, 0x9c, 0xc1, 0x63, 0x63, 0xfe, 0x43,
    0x71, 0xfe, 0x44, 0x66, 0xfe, 0x53, 0x75,
};

// Measured (see COMPOSITE_NOTES.md "Component editing"): IC_MaskBeginPath on
// a loaded compound ROOT succeeds (status 0, redraw 1) and the stroke paints
// the raw dab into the FIRST materialized drawing handle - the loader chain
// head - not into a graph-resolved component; the compound's frozen component
// copies and its render never see the stroke. The reversed-components mode
// (compound-brush-reversed-dng) pins that the component list order does not
// redirect the stroke. sampleMask on the type-255 root SEGFAULTS in the
// original (no Gray8 raster), so the saved archive is the observation.
static void runCompoundBrushDNG(BitmapAPI api, const unsigned char *compound,
                                size_t compoundSize, const unsigned char *seed,
                                int edge) {
    uint32_t handle = 0;
    require(api.loadMask(compoundSize, (void *)compound, &handle, 0) == 0 && handle,
            "compound load");
    Guard autoSettings = guarded(SETTINGS_SIZE, edge);
    memcpy(autoSettings.data, seed, SETTINGS_SIZE);
    integer(autoSettings.data, RAW_SIZE, 16);
    integer(autoSettings.data, RAW_SIZE + 4, 5);
    real(autoSettings.data, PIXEL_SIZE, 1);
    real(autoSettings.data, PIXEL_SIZE + 4, 1);
    protect(&autoSettings, 0);
    Guard parameters = guarded(8, edge);
    integer(parameters.data, 0, 0);
    integer(parameters.data, 4, 0);
    protect(&parameters, 0);
    const float brush[4] = {16, 50, 100, 100};
    const int32_t x = 8, y = 2, time = 100;
    int32_t redraw = 0;
    const int32_t begin = api.beginPath(handle, 0, NULL, parameters.data,
                                        (const ICSettings *)autoSettings.data, SETTINGS_SIZE);
    int32_t draw = -1, end = -1;
    if (!begin) {
        draw = api.drawPath(handle, 3, 1, brush, &x, &y, &time, &redraw);
        if (!draw) end = api.endPath(handle);
    }
    printf("{\"case\":\"compound-brush\",\"edge\":%d,\"begin\":%d,\"draw\":%d,\"end\":%d,"
           "\"redraw\":%d}\n",
           edge, begin, draw, end, redraw);
    if (!begin && !draw) captureMask(api, "compound-brushed", edge, handle);
    release(&parameters);
    release(&autoSettings);
    require(api.freeMask(handle) == 0, "compound release");
}

// The app-level component edit, measured: stroke the selected component's
// SOURCE mask, then re-compose the root from the updated sources. Only the
// re-composed root's component copies see the stroke; the previously saved
// root's frozen component rasters never change.
static void runCompoundBrushRecomposeDNG(BitmapAPI api, const unsigned char *compound,
                                         size_t compoundSize, const unsigned char *seed,
                                         int edge) {
    uint32_t first = 0;
    require(api.loadMask(compoundSize, (void *)compound, &first, 0) == 0 && first,
            "compound load");
    uint32_t second = 0, third = 0, fourth = 1;
    require(api.getNextMask(first, &second) == 0 && second, "second handle");
    require(api.getNextMask(second, &third) == 0 && third, "third handle");
    require(api.getNextMask(third, &fourth) == 0 && !fourth, "chain end");
    Guard autoSettings = guarded(SETTINGS_SIZE, edge);
    memcpy(autoSettings.data, seed, SETTINGS_SIZE);
    integer(autoSettings.data, RAW_SIZE, 16);
    integer(autoSettings.data, RAW_SIZE + 4, 5);
    real(autoSettings.data, PIXEL_SIZE, 1);
    real(autoSettings.data, PIXEL_SIZE + 4, 1);
    protect(&autoSettings, 0);
    Guard parameters = guarded(8, edge);
    integer(parameters.data, 0, 0);
    integer(parameters.data, 4, 0);
    protect(&parameters, 0);
    const float brush[4] = {16, 50, 100, 100};
    const int32_t x = 8, y = 2, time = 100;
    int32_t redraw = 0;
    // The stroke goes to the first component's SOURCE drawing mask, exactly
    // like an app that resolves the selected component to its source handle.
    const int32_t begin = api.beginPath(first, 0, NULL, parameters.data,
                                        (const ICSettings *)autoSettings.data, SETTINGS_SIZE);
    int32_t draw = -1, end = -1;
    if (!begin) {
        draw = api.drawPath(first, 3, 1, brush, &x, &y, &time, &redraw);
        if (!draw) end = api.endPath(first);
    }
    // Re-compose both components from the (now edited) sources.
    // CompParam: enabled byte +0, padding +1...3, Float32 opacity +4 (LE),
    // UInt32 mode +8, opaque +12. The native preserves all 16 bytes verbatim.
    static const unsigned char recordA[16] = {1, 0, 0, 0, 0x00, 0x00, 0x80, 0x3f,
                                              0, 0, 0, 0, 0, 0, 0, 0};
    static const unsigned char recordB[16] = {1, 0, 0, 0, 0x00, 0x00, 0x00, 0x3f,
                                              0, 0, 0, 0, 0, 0, 0, 0};
    uint32_t childA = 0, childB = 0, newRoot = 0;
    int32_t composeA = -1, composeB = -1, build = -1, named = -1;
    if (!begin && !draw) {
        composeA = api.composeMask(first, &childA, recordA);
        composeB = api.composeMask(second, &childB, recordB);
        const uint32_t children[2] = {childA, childB};
        if (!composeA && !composeB && childA && childB) {
            build = api.buildComposite(children, 2, &newRoot);
            if (!build && newRoot)
                named = api.setMaskData(newRoot, 0, 36,
                                        "77777777-7777-7777-7777-777777777777");
        }
    }
    printf("{\"case\":\"compound-recompose\",\"edge\":%d,\"begin\":%d,\"draw\":%d,\"end\":%d,"
           "\"composeA\":%d,\"composeB\":%d,\"build\":%d,\"named\":%d,\"redraw\":%d}\n",
           edge, begin, draw, end, composeA, composeB, build, named, redraw);
    if (!begin && !draw && !build && newRoot && !named) {
        captureMask(api, "compound-recomposed", edge, newRoot);
        captureMask(api, "compound-recompose-chain", edge, first);
    }
    release(&parameters);
    release(&autoSettings);
    if (newRoot) require(api.freeMask(newRoot) == 0, "recomposed release");
    if (childB) require(api.freeMask(childB) == 0, "child b release");
    if (childA) require(api.freeMask(childA) == 0, "child a release");
    require(api.freeMask(third) == 0 && api.freeMask(second) == 0 &&
            api.freeMask(first) == 0, "compound release");
}

// The Magic Brush (BeginPath mode 2, the auto-mask family) against a
// compound ROOT at the image's own decode grid. The compound is created
// through the same IC chain as a real document - blank Gray8 drawing
// sources at the DNG grid, composed with the native 16-byte records and
// built - so the mask grid matches the image exactly. One stroke crosses
// the fixture's x=64 color edge at the flat auto-mask law's row.
// Observation: the begin/draw/end statuses, the redraw flag, the default
// +0xec0c field, and the saved archives of the root (before/after the
// stroke) and both sources (after). A crash inside the stroke is itself
// the measurement; the before-archive is captured first.
static void runCompoundAutoMaskDNG(BitmapAPI api, const char *path,
                                   const unsigned char *seed, int edge) {
    ICImageFile *file = api.createSource(path, NULL);
    require(file != NULL, "compound auto-mask DNG source");
    uint32_t first = 0, second = 0;
    ICBitmap *blank = api.createBitmap(bitmapWidth, bitmapHeight, gray8);
    require(blank != NULL, "compound auto-mask Gray8 allocation");
    int32_t stride = 0;
    unsigned char *pixels = bitmapPixels(api, blank, gray8, 1, &stride);
    memset(pixels, 60, (size_t)stride * bitmapHeight);
    require(api.createMask(blank, &first) == 0 && first, "first drawing mask");
    require(api.setMaskData(first, 0, 36, "11111111-1111-1111-1111-111111111111") == 0,
            "name first source");
    api.releaseBitmap(blank);
    blank = api.createBitmap(bitmapWidth, bitmapHeight, gray8);
    require(blank != NULL, "compound auto-mask second Gray8 allocation");
    pixels = bitmapPixels(api, blank, gray8, 1, &stride);
    memset(pixels, 100, (size_t)stride * bitmapHeight);
    require(api.createMask(blank, &second) == 0 && second, "second drawing mask");
    require(api.setMaskData(second, 0, 36, "22222222-2222-2222-2222-222222222222") == 0,
            "name second source");
    api.releaseBitmap(blank);
    static const unsigned char recordA[16] = {1, 0, 0, 0, 0x00, 0x00, 0x80, 0x3f,
                                              0, 0, 0, 0, 0, 0, 0, 0};
    static const unsigned char recordB[16] = {1, 0, 0, 0, 0x00, 0x00, 0x00, 0x3f,
                                              0, 0, 0, 0, 0, 0, 0, 0};
    uint32_t childA = 0, childB = 0, root = 0;
    require(api.composeMask(first, &childA, recordA) == 0 && childA, "compose a");
    require(api.composeMask(second, &childB, recordB) == 0 && childB, "compose b");
    const uint32_t children[2] = {childA, childB};
    require(api.buildComposite(children, 2, &root) == 0 && root, "build compound");
    // Freshly created handles carry no UUID until named; Save64 needs one.
    require(api.setMaskData(root, 0, 36, "55555555-5555-5555-5555-555555555555") == 0,
            "name compound root");
    Guard autoSettings = guarded(SETTINGS_SIZE, edge);
    memcpy(autoSettings.data, seed, SETTINGS_SIZE);
    integer(autoSettings.data, RAW_SIZE, bitmapWidth);
    integer(autoSettings.data, RAW_SIZE + 4, bitmapHeight);
    real(autoSettings.data, PIXEL_SIZE, 1);
    real(autoSettings.data, PIXEL_SIZE + 4, 1);
    int32_t defaultField = 0;
    memcpy(&defaultField, autoSettings.data + 0xec0c, 4);
    protect(&autoSettings, 0);
    Guard parameters = guarded(8, edge);
    integer(parameters.data, 0, 0);
    integer(parameters.data, 4, 0);
    protect(&parameters, 0);
    captureMask(api, "compound-automask-before", edge, root);
    const float brush[4] = {16, 50, 100, 100};
    const int32_t x = 64, y = 128, time = 100;
    int32_t redraw = 0;
    const int32_t begin = api.beginPath(root, 2, file, parameters.data,
                                        (const ICSettings *)autoSettings.data, SETTINGS_SIZE);
    int32_t draw = -1, end = -1;
    if (!begin) {
        draw = api.drawPath(root, 3, 1, brush, &x, &y, &time, &redraw);
        if (!draw) end = api.endPath(root);
    }
    printf("{\"case\":\"compound-automask\",\"edge\":%d,\"defaultField\":%d,"
           "\"begin\":%d,\"draw\":%d,\"end\":%d,\"redraw\":%d}\n",
           edge, defaultField, begin, draw, end, redraw);
    if (!begin && !draw) {
        captureMask(api, "compound-automask-root", edge, root);
        captureMask(api, "compound-automask-first", edge, first);
        captureMask(api, "compound-automask-second", edge, second);
    }
    release(&parameters);
    release(&autoSettings);
    require(api.freeMask(root) == 0, "compound root release");
    require(api.freeMask(childB) == 0 && api.freeMask(childA) == 0, "children release");
    require(api.freeMask(second) == 0 && api.freeMask(first) == 0, "drawing release");
    api.releaseSource(file);
}

// The Magic Brush's app-level component loop: the mode-2 auto-mask stroke
// goes to the component's SOURCE drawing handle (the plain flat law), then
// the root is re-composed from the updated sources exactly like the
// measured mode-0 loop. If the recomposed root's frozen copies include the
// image-gated dab, the magic brush carries over to compound components.
static void runCompoundAutoMaskSourceDNG(BitmapAPI api, const char *path,
                                         const unsigned char *seed, int edge) {
    ICImageFile *file = api.createSource(path, NULL);
    require(file != NULL, "compound auto-mask source DNG source");
    uint32_t first = 0, second = 0;
    ICBitmap *blank = api.createBitmap(bitmapWidth, bitmapHeight, gray8);
    require(blank != NULL, "compound auto-mask source Gray8 allocation");
    int32_t stride = 0;
    unsigned char *pixels = bitmapPixels(api, blank, gray8, 1, &stride);
    memset(pixels, 60, (size_t)stride * bitmapHeight);
    require(api.createMask(blank, &first) == 0 && first, "first source mask");
    require(api.setMaskData(first, 0, 36, "11111111-1111-1111-1111-111111111111") == 0,
            "name first source");
    api.releaseBitmap(blank);
    blank = api.createBitmap(bitmapWidth, bitmapHeight, gray8);
    require(blank != NULL, "compound auto-mask source second Gray8 allocation");
    pixels = bitmapPixels(api, blank, gray8, 1, &stride);
    memset(pixels, 100, (size_t)stride * bitmapHeight);
    require(api.createMask(blank, &second) == 0 && second, "second source mask");
    require(api.setMaskData(second, 0, 36, "22222222-2222-2222-2222-222222222222") == 0,
            "name second source");
    api.releaseBitmap(blank);
    static const unsigned char recordA[16] = {1, 0, 0, 0, 0x00, 0x00, 0x80, 0x3f,
                                              0, 0, 0, 0, 0, 0, 0, 0};
    static const unsigned char recordB[16] = {1, 0, 0, 0, 0x00, 0x00, 0x00, 0x3f,
                                              0, 0, 0, 0, 0, 0, 0, 0};
    uint32_t childA = 0, childB = 0, root = 0;
    require(api.composeMask(first, &childA, recordA) == 0 && childA, "compose a");
    require(api.composeMask(second, &childB, recordB) == 0 && childB, "compose b");
    const uint32_t children[2] = {childA, childB};
    require(api.buildComposite(children, 2, &root) == 0 && root, "build compound");
    // Freshly created handles carry no UUID until named; Save64 needs one.
    require(api.setMaskData(root, 0, 36, "55555555-5555-5555-5555-555555555555") == 0,
            "name compound root");
    Guard autoSettings = guarded(SETTINGS_SIZE, edge);
    memcpy(autoSettings.data, seed, SETTINGS_SIZE);
    integer(autoSettings.data, RAW_SIZE, bitmapWidth);
    integer(autoSettings.data, RAW_SIZE + 4, bitmapHeight);
    real(autoSettings.data, PIXEL_SIZE, 1);
    real(autoSettings.data, PIXEL_SIZE + 4, 1);
    protect(&autoSettings, 0);
    Guard parameters = guarded(8, edge);
    integer(parameters.data, 0, 0);
    integer(parameters.data, 4, 0);
    protect(&parameters, 0);
    captureMask(api, "compound-automask-source-before", edge, root);
    const float brush[4] = {16, 50, 100, 100};
    const int32_t x = 64, y = 128, time = 100;
    int32_t redraw = 0;
    const int32_t begin = api.beginPath(first, 2, file, parameters.data,
                                        (const ICSettings *)autoSettings.data, SETTINGS_SIZE);
    int32_t draw = -1, end = -1;
    if (!begin) {
        draw = api.drawPath(first, 3, 1, brush, &x, &y, &time, &redraw);
        if (!draw) end = api.endPath(first);
    }
    uint32_t childA2 = 0, childB2 = 0, newRoot = 0;
    int32_t composeA = -1, composeB = -1, build = -1, named = -1;
    if (!begin && !draw) {
        composeA = api.composeMask(first, &childA2, recordA);
        composeB = api.composeMask(second, &childB2, recordB);
        const uint32_t updated[2] = {childA2, childB2};
        if (!composeA && !composeB && childA2 && childB2) {
            build = api.buildComposite(updated, 2, &newRoot);
            if (!build && newRoot)
                named = api.setMaskData(newRoot, 0, 36,
                                        "77777777-7777-7777-7777-777777777777");
        }
    }
    printf("{\"case\":\"compound-automask-source\",\"edge\":%d,"
           "\"begin\":%d,\"draw\":%d,\"end\":%d,\"composeA\":%d,\"composeB\":%d,"
           "\"build\":%d,\"named\":%d,\"redraw\":%d}\n",
           edge, begin, draw, end, composeA, composeB, build, named, redraw);
    if (!begin && !draw && !build && newRoot) {
        captureMask(api, "compound-automask-source-root", edge, newRoot);
        captureMask(api, "compound-automask-source-first", edge, first);
    }
    release(&parameters);
    release(&autoSettings);
    if (newRoot) require(api.freeMask(newRoot) == 0, "recomposed release");
    if (childB2) require(api.freeMask(childB2) == 0, "child b2 release");
    if (childA2) require(api.freeMask(childA2) == 0, "child a2 release");
    require(api.freeMask(root) == 0, "compound release");
    require(api.freeMask(childB) == 0 && api.freeMask(childA) == 0, "children release");
    require(api.freeMask(second) == 0 && api.freeMask(first) == 0, "source release");
    api.releaseSource(file);
}

// The Combine Masks back-end (the ImageProcessing dump: the menu action
// routes maskByComposingMasks:uuid:error: -> buildCompositeMask ->
// [helper compileCompositeMask:error:], and compileCompositeMask passes
// each operand LocalAdjustmentMask's RAW handle straight to
// IC_MaskCompositeBuild - never a composed child). The measurements: what
// a raw-handle combine produces (the composition records the build
// assigns by default), and whether a type-255 compound root is an
// acceptable operand at all - alone, first, or second in the list.
static void runCompoundCombineDNG(BitmapAPI api, int edge) {
    uint32_t masks[4] = {0, 0, 0, 0};
    const unsigned char levels[4] = {60, 100, 20, 180};
    const char *const names[4] = {"11111111-1111-1111-1111-111111111111",
                                  "22222222-2222-2222-2222-222222222222",
                                  "33333333-3333-3333-3333-333333333333",
                                  "44444444-4444-4444-4444-444444444444"};
    for (int i = 0; i < 4; ++i) {
        ICBitmap *blank = api.createBitmap(bitmapWidth, bitmapHeight, gray8);
        require(blank != NULL, "compound combine Gray8 allocation");
        int32_t stride = 0;
        unsigned char *pixels = bitmapPixels(api, blank, gray8, 1, &stride);
        memset(pixels, levels[i], (size_t)stride * bitmapHeight);
        require(api.createMask(blank, &masks[i]) == 0 && masks[i], "compound combine drawing mask");
        require(api.setMaskData(masks[i], 0, 36, names[i]) == 0, "name compound combine source");
        api.releaseBitmap(blank);
    }
    // The existing compound, exactly like the automask fixture: two drawing
    // sources composed with the native 16-byte records (1.0/add, 0.5/add).
    static const unsigned char recordA[16] = {1, 0, 0, 0, 0x00, 0x00, 0x80, 0x3f,
                                              0, 0, 0, 0, 0, 0, 0, 0};
    static const unsigned char recordB[16] = {1, 0, 0, 0, 0x00, 0x00, 0x00, 0x3f,
                                              0, 0, 0, 0, 0, 0, 0, 0};
    uint32_t childA = 0, childB = 0, root = 0;
    require(api.composeMask(masks[0], &childA, recordA) == 0 && childA, "compose a");
    require(api.composeMask(masks[1], &childB, recordB) == 0 && childB, "compose b");
    const uint32_t children[2] = {childA, childB};
    require(api.buildComposite(children, 2, &root) == 0 && root, "build compound");
    require(api.setMaskData(root, 0, 36, "55555555-5555-5555-5555-555555555555") == 0,
            "name compound root");
    // The probes: the app's compileCompositeMask shape over raw handles,
    // and the compound root as an operand in every position.
    const uint32_t plains[2] = {masks[2], masks[3]};
    const uint32_t only[1] = {root};
    const uint32_t rootFirst[2] = {root, masks[2]};
    const uint32_t rootSecond[2] = {masks[2], root};
    uint32_t plainsOut = 0, onlyOut = 0, rootFirstOut = 0, rootSecondOut = 0;
    const int32_t plainsStatus = api.buildComposite(plains, 2, &plainsOut);
    const int32_t onlyStatus = api.buildComposite(only, 1, &onlyOut);
    const int32_t rootFirstStatus = api.buildComposite(rootFirst, 2, &rootFirstOut);
    const int32_t rootSecondStatus = api.buildComposite(rootSecond, 2, &rootSecondOut);
    printf("{\"case\":\"compound-combine\",\"edge\":%d,"
           "\"plainsStatus\":%d,\"plainsHandle\":%u,"
           "\"onlyStatus\":%d,\"onlyHandle\":%u,"
           "\"rootFirstStatus\":%d,\"rootFirstHandle\":%u,"
           "\"rootSecondStatus\":%d,\"rootSecondHandle\":%u}\n",
           edge, plainsStatus, plainsOut, onlyStatus, onlyOut,
           rootFirstStatus, rootFirstOut, rootSecondStatus, rootSecondOut);
    // The accepted outputs get named then saved; the archives answer the
    // default composition records and whether a compound operand nests or
    // flattens. A refused probe has no handle to release.
    struct { uint32_t handle; int32_t status; const char *label; const char *uuid; } outputs[] = {
        {plainsOut, plainsStatus, "compound-combine-plains",
         "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"},
        {onlyOut, onlyStatus, "compound-combine-only",
         "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"},
        {rootFirstOut, rootFirstStatus, "compound-combine-root-first",
         "cccccccc-cccc-4ccc-8ccc-cccccccccccc"},
        {rootSecondOut, rootSecondStatus, "compound-combine-root-second",
         "dddddddd-dddd-4ddd-8ddd-dddddddddddd"},
    };
    for (size_t i = 0; i < sizeof(outputs) / sizeof(outputs[0]); ++i) {
        if (outputs[i].status == 0 && outputs[i].handle) {
            require(api.setMaskData(outputs[i].handle, 0, 36, outputs[i].uuid) == 0,
                    "name combine output");
            captureMask(api, outputs[i].label, edge, outputs[i].handle);
        }
    }
    for (size_t i = 0; i < sizeof(outputs) / sizeof(outputs[0]); ++i)
        if (outputs[i].handle) require(api.freeMask(outputs[i].handle) == 0, "combine output release");
    require(api.freeMask(root) == 0, "combine compound release");
    require(api.freeMask(childB) == 0 && api.freeMask(childA) == 0, "combine children release");
    for (int i = 3; i >= 0; --i)
        require(api.freeMask(masks[i]) == 0, "combine source release");
}

// The auto-mask deposit onto a repair COVER (the measured addMask chain,
// AppCoreShared 0x1cbb6c: selectedMaskForOperationClass:10 ACCEPTS a
// cover-carrying drawing - the class-10 test block is just "MaskType <
// 255", ImageProcessing 0x5bd8 - then the deposit compiles
// [target, incoming-with-record] via IC_MaskCompositeBuild and flattens
// it with IC_MaskRasterize, ImageCoreHelper rasterizeMask: 0xb4f4). The
// measurements: whether the cover operand survives the compile and the
// rasterize at all, and whether the flat result keeps the Cover (the
// arrow records) - which decides whether the original's deposit
// preserves or destroys a repair layer's cover.
static void runCoverDeposit(BitmapAPI api, int edge) {
    // Both cover kinds (1 = Clone, 2 = Heal) and both operand orders: the
    // engine's refusal is positional ("inside of a composite mask"), and the
    // breadth is part of the law.
    for (int variant = 0; variant < 4; ++variant) {
    const uint32_t repairType = (variant & 1) ? 1u : 2u;
    const int coverFirst = (variant & 2) == 0;
    const Point source = {32, 112}, destination = {160, 144};
    uint32_t target = createRepairMaskWithCoverage(api, NULL, source, destination, 32, repairType);
    require(api.setMaskData(target, 0, 36, "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee") == 0,
            "name cover deposit target");
    ICBitmap *blank = api.createBitmap(bitmapWidth, bitmapHeight, gray8);
    require(blank != NULL, "cover deposit incoming Gray8 allocation");
    int32_t stride = 0;
    unsigned char *pixels = bitmapPixels(api, blank, gray8, 1, &stride);
    memset(pixels, 100, (size_t)stride * bitmapHeight);
    uint32_t incoming = 0;
    require(api.createMask(blank, &incoming) == 0 && incoming, "cover deposit incoming mask");
    require(api.setMaskData(incoming, 0, 36, "ffffffff-ffff-4fff-8fff-ffffffffffff") == 0,
            "name cover deposit incoming");
    api.releaseBitmap(blank);
    // The measured deposit record: enabled 1, opacity 1.0, mode 3.
    static const unsigned char record[16] = {1, 0, 0, 0, 0x00, 0x00, 0x80, 0x3f,
                                             3, 0, 0, 0, 0, 0, 0, 0};
    uint32_t recorded = 0;
    require(api.composeMask(incoming, &recorded, record) == 0 && recorded && recorded != incoming,
            "composition record on the cover deposit incoming");
    const uint32_t operands[2] = {coverFirst ? target : recorded,
                                   coverFirst ? recorded : target};
    uint32_t composite = 0;
    const int32_t buildStatus = api.buildComposite(operands, 2, &composite);
    uint32_t flat = 0;
    int32_t rasterizeStatus = -1;
    if (buildStatus == 0 && composite) rasterizeStatus = api.rasterizeMask(composite, &flat);
    uint32_t flatType = 0, targetType = 0;
    const int32_t flatTypeStatus = flat ? api.coverType(flat, &flatType) : -1;
    require(api.coverType(target, &targetType) == 0 && targetType == repairType,
            "the cover deposit target keeps its cover type");
    printf("{\"case\":\"cover-deposit\",\"edge\":%d,\"variant\":%d,"
           "\"coverType\":%u,\"coverFirst\":%d,"
           "\"buildStatus\":%d,\"compositeHandle\":%u,"
           "\"rasterizeStatus\":%d,\"flatHandle\":%u,"
           "\"flatCoverTypeStatus\":%d,\"flatCoverType\":%u}\n",
           edge, variant, repairType, coverFirst,
           buildStatus, composite, rasterizeStatus, flat, flatTypeStatus, flatType);
    char flatLabel[40], targetLabel[40];
    require(snprintf(flatLabel, sizeof(flatLabel), "cover-deposit-flat-v%d", variant) > 0,
            "bounded flat label");
    require(snprintf(targetLabel, sizeof(targetLabel), "cover-deposit-target-v%d", variant) > 0,
            "bounded target label");
    if (!rasterizeStatus && flat) {
        require(api.setMaskData(flat, 0, 36, "77777777-7777-4777-8777-777777777777") == 0,
                "name cover deposit flat");
        captureMask(api, flatLabel, edge, flat);
    }
    captureMask(api, targetLabel, edge, target);
    if (flat) require(api.freeMask(flat) == 0, "cover deposit flat release");
    if (composite) require(api.freeMask(composite) == 0, "cover deposit composite release");
    require(api.freeMask(recorded) == 0, "cover deposit recorded release");
    require(api.freeMask(incoming) == 0, "cover deposit incoming release");
    require(api.freeMask(target) == 0, "cover deposit target release");
    }
}

// The Magic Brush deposit onto a cached-LUMA (type-257) target - the last
// unmeasured corner of the flat-deposit target matrix. The original's
// selectedMaskForOperationClass:10 FAILS the class-10 test for 257
// ("MaskType < 255", ImageProcessing 0x5bd8), so topmostMaskPassingTest
// returns nil and the resolution returns SELF - the luma mask itself -
// and the deposit compiles [target, incoming-with-record] via
// IC_MaskCompositeBuild exactly like the cover deposit. The
// measurements: whether the engine's build accepts a type-257 operand
// at all (the covers are refused with status 4), whether the rasterize
// then runs, and what the flat result's type reads. The operand is a
// REAL archived cached luma authored by the luma oracle's compute mode
// (a LumaRange record with a real coverage band), reloaded fresh for
// each variant so an attaching composition cannot pollute the second
// operand order.
static void runLumaDeposit(BitmapAPI api, int edge, const char *archivePath) {
    FILE *file = fopen(archivePath, "rb");
    require(file != NULL, "luma deposit archive open");
    require(fseek(file, 0, SEEK_END) == 0, "luma deposit archive seek");
    const long size = ftell(file);
    require(size > 0 && size < 64 * 1024 * 1024 && fseek(file, 0, SEEK_SET) == 0,
            "luma deposit archive size");
    unsigned char *bytes = malloc((size_t)size);
    require(bytes != NULL, "luma deposit archive allocation");
    require(fread(bytes, 1, (size_t)size, file) == (size_t)size && fclose(file) == 0,
            "luma deposit archive read");
    // The measured deposit record: enabled 1, opacity 1.0, mode 3.
    static const unsigned char record[16] = {1, 0, 0, 0, 0x00, 0x00, 0x80, 0x3f,
                                             3, 0, 0, 0, 0, 0, 0, 0};
    int32_t band = -1, offBand = -1;
    uint32_t lumaType = 0;
    int32_t lumaTypeStatus = -1;
    uint32_t probed = 0;
    // Both operand orders, like the cover deposit breadth.
    for (int variant = 0; variant < 2; ++variant) {
        const int lumaFirst = (variant & 1) == 0;
        uint32_t luma = 0;
        require(api.loadMask((uint64_t)size, bytes, &luma, 0) == 0 && luma,
                "luma deposit archive load");
        uint32_t next = 0;
        require(api.getNextMask(luma, &next) == 0 && next == 0, "luma deposit single root");
        if (!probed) {
            probed = 1;
            require(api.sampleMask(luma, 64, 48, &band) == 0, "luma deposit band sample");
            require(api.sampleMask(luma, 4, 4, &offBand) == 0, "luma deposit off-band sample");
            lumaTypeStatus = api.coverType(luma, &lumaType);
            captureMask(api, "luma-deposit-target", edge, luma);
        }
        ICBitmap *blank = api.createBitmap(bitmapWidth, bitmapHeight, gray8);
        require(blank != NULL, "luma deposit incoming Gray8 allocation");
        int32_t stride = 0;
        unsigned char *pixels = bitmapPixels(api, blank, gray8, 1, &stride);
        memset(pixels, 100, (size_t)stride * bitmapHeight);
        uint32_t incoming = 0;
        require(api.createMask(blank, &incoming) == 0 && incoming, "luma deposit incoming mask");
        api.releaseBitmap(blank);
        uint32_t recorded = 0;
        require(api.composeMask(incoming, &recorded, record) == 0 && recorded && recorded != incoming,
                "composition record on the luma deposit incoming");
        const uint32_t operands[2] = {lumaFirst ? luma : recorded,
                                       lumaFirst ? recorded : luma};
        uint32_t composite = 0;
        const int32_t buildStatus = api.buildComposite(operands, 2, &composite);
        uint32_t flat = 0;
        int32_t rasterizeStatus = -1;
        if (buildStatus == 0 && composite) rasterizeStatus = api.rasterizeMask(composite, &flat);
        uint32_t flatType = 0;
        const int32_t flatTypeStatus = flat ? api.coverType(flat, &flatType) : -1;
        int32_t flatBand = -1;
        const int32_t flatBandStatus = flat ? api.sampleMask(flat, 64, 48, &flatBand) : -1;
        printf("{\"case\":\"luma-deposit\",\"edge\":%d,\"variant\":%d,"
               "\"lumaFirst\":%d,\"lumaTypeStatus\":%d,\"lumaType\":%u,"
               "\"band\":%d,\"offBand\":%d,"
               "\"buildStatus\":%d,\"compositeHandle\":%u,"
               "\"rasterizeStatus\":%d,\"flatHandle\":%u,"
               "\"flatTypeStatus\":%d,\"flatType\":%u,"
               "\"flatBandStatus\":%d,\"flatBand\":%d}\n",
               edge, variant, lumaFirst, lumaTypeStatus, lumaType,
               band, offBand, buildStatus, composite, rasterizeStatus, flat,
               flatTypeStatus, flatType, flatBandStatus, flatBand);
        char flatLabel[40];
        require(snprintf(flatLabel, sizeof(flatLabel), "luma-deposit-flat-v%d", variant) > 0,
                "bounded flat label");
        if (flat) {
            captureMask(api, flatLabel, edge, flat);
            require(api.freeMask(flat) == 0, "luma deposit flat release");
        }
        if (composite) require(api.freeMask(composite) == 0, "luma deposit composite release");
        require(api.freeMask(recorded) == 0, "luma deposit recorded release");
        require(api.freeMask(incoming) == 0, "luma deposit incoming release");
        require(api.freeMask(luma) == 0, "luma deposit target release");
    }
    free(bytes);
}

// The standard brush's stroke on a compound whose first component is a
// cached-LUMA (257) child - the last unmeasured corner of the compound
// brush loop (the mode-0 BeginPath + mode-3 DrawPath pattern the
// compound-brush mode measured on drawing children). The compound is
// built by the engine's own combine (IC_MaskCompositeBuild over the
// luma root and a plain drawing, the measured operands-verbatim law),
// so the first child IS the 257 luma and no selection metadata exists
// (the engine's default target). The measurements: whether the path
// is accepted on such a compound, and where the stroke lands (the luma
// child's cached coverage, the sibling drawing, or nothing at all).
// The flat control strokes the plain 257 root the same way.
static void runCompoundBrushLuma(BitmapAPI api, int edge, const unsigned char *seed,
                                 const char *archivePath) {
    FILE *file = fopen(archivePath, "rb");
    require(file != NULL, "compound brush luma archive open");
    require(fseek(file, 0, SEEK_END) == 0, "compound brush luma seek");
    const long size = ftell(file);
    require(size > 0 && size < 64 * 1024 * 1024 && fseek(file, 0, SEEK_SET) == 0,
            "compound brush luma size");
    unsigned char *bytes = malloc((size_t)size);
    require(bytes != NULL, "compound brush luma allocation");
    require(fread(bytes, 1, (size_t)size, file) == (size_t)size && fclose(file) == 0,
            "compound brush luma read");
    uint32_t luma = 0;
    require(api.loadMask((uint64_t)size, bytes, &luma, 0) == 0 && luma,
            "compound brush luma load");
    uint32_t next = 0;
    require(api.getNextMask(luma, &next) == 0 && next == 0, "compound brush luma single root");
    free(bytes);
    ICBitmap *blank = api.createBitmap(bitmapWidth, bitmapHeight, gray8);
    require(blank != NULL, "compound brush luma drawing allocation");
    int32_t stride = 0;
    unsigned char *pixels = bitmapPixels(api, blank, gray8, 1, &stride);
    memset(pixels, 40, (size_t)stride * bitmapHeight);
    uint32_t drawing = 0;
    require(api.createMask(blank, &drawing) == 0 && drawing, "compound brush luma drawing mask");
    api.releaseBitmap(blank);
    Guard autoSettings = guarded(SETTINGS_SIZE, edge);
    memcpy(autoSettings.data, seed, SETTINGS_SIZE);
    integer(autoSettings.data, RAW_SIZE, 16);
    integer(autoSettings.data, RAW_SIZE + 4, 5);
    real(autoSettings.data, PIXEL_SIZE, 1);
    real(autoSettings.data, PIXEL_SIZE + 4, 1);
    protect(&autoSettings, 0);
    Guard parameters = guarded(8, edge);
    integer(parameters.data, 0, 0);
    integer(parameters.data, 4, 0);
    protect(&parameters, 0);
    const float brush[4] = {16, 50, 100, 100};
    const int32_t x = 8, y = 2, time = 100;
    for (int variant = 0; variant < 3; ++variant) {
        // Variant 2 isolates the refusal: a compound whose SECOND child is
        // the luma - the first materialized drawing handle (the engine's
        // default stroke target) is then the plain drawing, so an accepted
        // path means the target's own type decides, and a refusal means ANY
        // 257 child poisons the compound's path.
        const int compoundStroke = variant < 2;
        uint32_t target = 0;
        if (compoundStroke) {
            const uint32_t operands[2] = {variant == 0 ? luma : drawing,
                                           variant == 0 ? drawing : luma};
            const int32_t buildStatus = api.buildComposite(operands, 2, &target);
            printf("{\"case\":\"compound-brush-luma\",\"edge\":%d,\"variant\":%d,"
                   "\"buildStatus\":%d,\"compoundHandle\":%u",
                   edge, variant, buildStatus, target);
            if (buildStatus != 0 || !target) {
                printf("}\n");
                break;
            }
        } else {
            target = luma;
            printf("{\"case\":\"compound-brush-luma\",\"edge\":%d,\"variant\":%d,"
                   "\"buildStatus\":0,\"compoundHandle\":%u",
                   edge, variant, target);
        }
        int32_t before = -1;
        require(api.sampleMask(target, x, y, &before) == 0, "compound brush luma before sample");
        int32_t redraw = 0;
        const int32_t begin = api.beginPath(target, 0, NULL, parameters.data,
                                            (const ICSettings *)autoSettings.data, SETTINGS_SIZE);
        int32_t draw = -1, end = -1;
        if (!begin) {
            draw = api.drawPath(target, 3, 1, brush, &x, &y, &time, &redraw);
            if (!draw) end = api.endPath(target);
        }
        int32_t after = -1;
        const int32_t afterStatus = api.sampleMask(target, x, y, &after);
        printf(",\"begin\":%d,\"draw\":%d,\"end\":%d,\"redraw\":%d,"
               "\"before\":%d,\"afterStatus\":%d,\"after\":%d}\n",
               begin, draw, end, redraw, before, afterStatus, after);
        if (!begin && !draw) {
            const char *label = !compoundStroke ? "compound-brush-luma-flat"
                : (variant == 0 ? "compound-brush-luma-compound" : "compound-brush-luma-reversed");
            captureMask(api, label, edge, target);
        }
        if (compoundStroke) require(api.freeMask(target) == 0, "compound brush luma compound release");
    }
    release(&parameters);
    release(&autoSettings);
    require(api.freeMask(drawing) == 0, "compound brush luma drawing release");
    require(api.freeMask(luma) == 0, "compound brush luma root release");
}

static void runHealAutoErasedReloadDNG(BitmapAPI api, const char *path, int edge) {
    const Point placed = {32, 24};
    const float eraseBrush[4] = {12, 100, 100, 100};
    const float brush[4] = {16, 50, 100, 100};
    const int32_t at[2] = {96, 48};
    ICImageFile *file = api.createSource(path, NULL);
    require(file != NULL, "auto-erased-reload DNG file");
    const uint32_t handle = createRepairMaskWithCoverage(api, NULL, placed, cloneDestination, 4, 2);
    require(api.updateCover(handle, file) == 0, "auto-erased-reload cover analysis");
    Arrow records[4] = {0};
    uint32_t count = 0;
    require(api.getArrow(handle, 4, records, &count) == 0 && count == 1, "auto-erased-reload placed arrow");
    const int32_t arrowID = records[0].id;
    int32_t grayPlaced = -1, grayErased = -1, grayReloaded = -1;
    require(api.sampleMask(handle, at[0], at[1], &grayPlaced) == 0, "auto-erased-reload before sample");
    // The erase over the placed arrow's coverage (the odd blend, mode 3).
    Guard eraseParameters = guarded(8, edge);
    integer(eraseParameters.data, 0, 0);
    integer(eraseParameters.data, 4, arrowID);
    protect(&eraseParameters, 0);
    int32_t redraw = 0;
    int32_t ex = at[0], ey = at[1], time = 100;
    const int32_t eraseBegin = api.beginPath(handle, 3, NULL, eraseParameters.data, NULL, 0);
    int32_t eraseDraw = -1, eraseEnd = -1;
    if (!eraseBegin)
        eraseDraw = api.drawPath(handle, 3, 1, eraseBrush, &ex, &ey, &time, &redraw);
    if (!eraseDraw && !eraseBegin) eraseEnd = api.endPath(handle);
    release(&eraseParameters);
    require(api.sampleMask(handle, at[0], at[1], &grayErased) == 0, "auto-erased-reload after sample");
    // The Save64/Load64 round-trip: the reopened handle carries the archived
    // drawing, Vecs and zone map - whatever Cover serializes, nothing more.
    uint64_t length = 0;
    void *bytes = NULL;
    require(api.saveMask(&length, &bytes, handle, 0) == 0 && bytes && length > 0 && length < 131072,
            "auto-erased-reload save");
    uint32_t reopened = 0;
    require(api.loadMask(length, bytes, &reopened, 0) == 0 && reopened && reopened != handle,
            "auto-erased-reload load");
    require(api.sampleMask(reopened, at[0], at[1], &grayReloaded) == 0, "auto-erased-reload reopened sample");
    // The mode-101 stroke at the erased spot on the REOPENED handle.
    Guard parameters = guarded(8, edge);
    integer(parameters.data, 0, 0);
    integer(parameters.data, 4, 0);
    protect(&parameters, 0);
    int32_t sx = at[0], sy = at[1];
    const int32_t begin = api.beginPath(reopened, 101, NULL, parameters.data, NULL, 0);
    int32_t draw = -1, end = -1;
    if (!begin) draw = api.drawPath(reopened, 3, 1, brush, &sx, &sy, &time, &redraw);
    if (!draw && !begin) end = api.endPath(reopened);
    release(&parameters);
    int32_t refit = -1;
    Arrow refitArrows[4] = {0};
    uint32_t refitCount = 0;
    if (!begin && !draw && !end) {
        refit = api.updateCover(reopened, file);
        refitCount = (uint32_t)-1;
        if (refit == 0) api.getArrow(reopened, 4, refitArrows, &refitCount);
    }
    printf("{\"case\":\"heal-auto-erased-reload\",\"edge\":%d,\"erase\":{\"begin\":%d,\"draw\":%d,\"end\":%d},"
           "\"gray\":[%d,%d,%d],\"saved\":%llu,\"stroke\":{\"begin\":%d,\"draw\":%d,\"end\":%d,\"redraw\":%d},"
           "\"refit\":%d,\"refitCount\":%u,\"refitArrows\":[",
           edge, eraseBegin, eraseDraw, eraseEnd, grayPlaced, grayErased, grayReloaded,
           (unsigned long long)length, begin, draw, end, redraw, refit, refitCount);
    if (refit == 0 && refitCount != (uint32_t)-1 && refitCount <= 4) {
        for (uint32_t i = 0; i < refitCount; ++i)
            printf("%s{\"type\":%u,\"options\":%u,\"id\":%d,\"source\":[%g,%g],\"destination\":[%g,%g]}",
                   i ? "," : "", refitArrows[i].type, refitArrows[i].options, refitArrows[i].id,
                   refitArrows[i].source.x, refitArrows[i].source.y,
                   refitArrows[i].destination.x, refitArrows[i].destination.y);
    }
    printf("]}\n");
    require(api.freeMask(reopened) == 0, "auto-erased-reload reopened release");
    require(api.freeMask(handle) == 0, "auto-erased-reload mask release");
    api.releaseSource(file);
}

// The multi-dab stroke footprint: the native resolves the deferred mode-101
// stroke at EndPath/IC_MaskCoverUpdate, AFTER the whole path was drawn, so
// its search sees the FULL stroke's zone replay - not just the press dab
// the engine models. Two paths: a symmetric diagonal (four even samples)
// and an asymmetric one (a short segment then a long one) - on the
// symmetric path the auto Vec's destination [108,54] coincides with the
// samples' mean, the dabs' centroid AND the union box's center, so the
// offset variant separates the three candidate destination laws.
static void runHealAutoMultiDabDNG(BitmapAPI api, const char *path, int edge) {
    const Point placed = {32, 24};
    const float brushes[4][4] = {{16, 50, 100, 100}, {16, 50, 100, 100},
                                 {16, 50, 100, 100}, {16, 50, 100, 100}};
    const int32_t xs[4] = {96, 104, 112, 120};
    const int32_t ys[4] = {48, 52, 56, 60};
    const int32_t times[4] = {100, 130, 160, 190};
    // The offset variant: a short segment then a long one. The samples'
    // mean is (222/3, 160/3) = (74, 53.33); the union box (over the
    // per-dab stroke boxes of (96,48), (100,50) and (126,62)) is
    // [80,144) x [32,80), centered (112,56); the dabs' centroid (the
    // spacing law spreads them by length) sits near the long segment's
    // middle. The refit's destination decides between them.
    const int32_t offsetXs[3] = {96, 100, 126};
    const int32_t offsetYs[3] = {48, 50, 62};
    const int32_t offsetTimes[3] = {100, 130, 160};
    ICImageFile *file = api.createSource(path, NULL);
    require(file != NULL, "auto-multi-dab DNG file");
    for (int variant = 0; variant < 2; ++variant) {
        const int32_t count = variant ? 3 : 4;
        const int32_t *px = variant ? offsetXs : xs;
        const int32_t *py = variant ? offsetYs : ys;
        const int32_t *pt = variant ? offsetTimes : times;
        const uint32_t handle = createRepairMaskWithCoverage(api, NULL, placed, cloneDestination, 4, 2);
        require(api.updateCover(handle, file) == 0, "auto-multi-dab cover analysis");
        Guard parameters = guarded(8, edge);
        integer(parameters.data, 0, 0);
        integer(parameters.data, 4, 0);
        protect(&parameters, 0);
        int32_t redraw = 0;
        const int32_t begin = api.beginPath(handle, 101, NULL, parameters.data, NULL, 0);
        int32_t draw = -1, end = -1;
        if (!begin) draw = api.drawPath(handle, 3, count, brushes[0], px, py, pt, &redraw);
        if (!draw && !begin) end = api.endPath(handle);
        release(&parameters);
        int32_t refit = -1;
        Arrow refitArrows[4] = {0};
        uint32_t refitCount = 0;
        if (!begin && !draw && !end) {
            refit = api.updateCover(handle, file);
            refitCount = (uint32_t)-1;
            if (refit == 0) api.getArrow(handle, 4, refitArrows, &refitCount);
        }
        printf("{\"case\":\"heal-auto-multi-dab%s\",\"edge\":%d,"
               "\"stroke\":{\"begin\":%d,\"draw\":%d,\"end\":%d,\"redraw\":%d},"
               "\"refit\":%d,\"refitCount\":%u,\"refitArrows\":[",
               variant ? "-offset" : "", edge, begin, draw, end, redraw, refit, refitCount);
        if (refit == 0 && refitCount != (uint32_t)-1 && refitCount <= 4) {
            for (uint32_t i = 0; i < refitCount; ++i)
                printf("%s{\"type\":%u,\"options\":%u,\"id\":%d,\"source\":[%g,%g],\"destination\":[%g,%g]}",
                       i ? "," : "", refitArrows[i].type, refitArrows[i].options, refitArrows[i].id,
                       refitArrows[i].source.x, refitArrows[i].source.y,
                       refitArrows[i].destination.x, refitArrows[i].destination.y);
        }
        printf("]}\n");
        require(api.freeMask(handle) == 0, "auto-multi-dab mask release");
    }
    api.releaseSource(file);
}

// The auto-mask brush modes (2 = the edge-detecting draw, 3 = the
// edge-detecting erase; brushModeForCursorTool: tool 29 -> (autoMask?2:0),
// tool 31 -> (autoMask?3:1), 0x101284038). The modes 2..7 are the "full
// resolution mask" family: BeginPath requires the image AND the settings
// (0x11357d0..0x1135870), rejects a settings field outside [0..9] and
// [0x320..] at +0xec0c, and keeps a COPY of the settings on the drawBuf
// (0x11359f8..0x1135a18). EndPathLocked then runs the analysis inlined
// (0x1251020..0x1251170): AutoStroke(path, 1) and AutoStroke(path, 0)
// subsample the committed path, AutoMaskBuildHist histograms each
// subsampling's RGB16 into SIX opponent-channel projections (Blue-Yellow,
// Green-Magenta, Red-Cyan, Red-Green, Blue-Green, Red-Blue), and
// AutoMaskSegmentMap segments each pair's joint 2D map; the result gates
// the dab coverage in the stored Gray8. The settings copy needs the
// render's RAW/pixel size fields: with RAW size 0 the RGB16 fetch fails
// ("CDrawBuf::AutoMaskGetRGB16: Unexpected input format") and the stored
// coverage stays the plain stamp - with them set, the mode-2 coverage at
// the fixture's hard color edge is zeroed on the far side and kept
// byte-exact on the reference side. The probe renders each stroked mask
// over the fixture (renderLayeredFixture) and diffs against the unmasked
// control: the per-pixel render deltas confirm the stored-coverage law.
static void runAutoMaskDNG(BitmapAPI api, const char *path, const unsigned char *settings, int edge) {
    const float brush[4] = {16, 50, 100, 100};
    unsigned char *control = malloc(bitmapWidth * bitmapHeight * 4),
        *masked = malloc(bitmapWidth * bitmapHeight * 4);
    require(control && masked, "auto-mask render buffers");
    require(renderLayeredFixture(api, path, settings, edge, NULL, NULL, 0, control) == 0,
            "auto-mask control render");
    // The auto-mask's EndPath renders the image from the settings copy the
    // BeginPath keeps, so the settings need the render's RAW/pixel size
    // fields (the bare defaults leave RAW size 0 and the RGB16 fetch fails
    // with "CDrawBuf::AutoMaskGetRGB16: Unexpected input format").
    Guard autoSettings = guarded(SETTINGS_SIZE, edge);
    memcpy(autoSettings.data, settings, SETTINGS_SIZE);
    integer(autoSettings.data, RAW_SIZE, bitmapWidth);
    integer(autoSettings.data, RAW_SIZE + 4, bitmapHeight);
    real(autoSettings.data, PIXEL_SIZE, 1);
    real(autoSettings.data, PIXEL_SIZE + 4, 1);
    protect(&autoSettings, 0);
    ICImageFile *file = api.createSource(path, NULL);
    require(file != NULL, "auto-mask image source");
    Guard parameters = guarded(8, edge);
    integer(parameters.data, 0, 0);
    integer(parameters.data, 4, 0);
    protect(&parameters, 0);
    const int32_t spots[3][2] = {{64, 128}, {64, 128}, {160, 128}};
    const int32_t modes[3] = {0, 2, 2};
    const char *names[3] = {"baseline0", "edge2", "flat2"};
    for (int variant = 0; variant < 3; ++variant) {
        ICBitmap *blank = api.createBitmap(bitmapWidth, bitmapHeight, gray8);
        require(blank != NULL, "auto-mask Gray8 allocation");
        int32_t stride;
        unsigned char *pixels = bitmapPixels(api, blank, gray8, 1, &stride);
        memset(pixels, 0, (size_t)stride * bitmapHeight);
        uint32_t handle = 0;
        require(api.createMask(blank, &handle) == 0 && handle, "auto-mask mask creation");
        api.releaseBitmap(blank);
        int32_t redraw = 0, x = spots[variant][0], y = spots[variant][1], time = 100;
        const int32_t begin = api.beginPath(handle, (uint32_t)modes[variant], file,
                                            parameters.data, (const ICSettings *)autoSettings.data,
                                            SETTINGS_SIZE);
        int32_t draw = -1, end = -1;
        if (!begin) draw = api.drawPath(handle, 3, 1, brush, &x, &y, &time, &redraw);
        if (!draw && !begin) end = api.endPath(handle);
        const float opacity = 1;
        const int32_t rendered = renderLayeredFixture(api, path, settings, edge,
                                                      &handle, &opacity, 1, masked);
        printf("{\"case\":\"auto-mask\",\"variant\":\"%s\",\"edge\":%d,\"mode\":%d,"
               "\"spot\":[%d,%d],\"begin\":%d,\"draw\":%d,\"end\":%d,\"render\":%d,"
               "\"coverage\":[",
               names[variant], edge, modes[variant], spots[variant][0], spots[variant][1],
               begin, draw, end, rendered);
        for (int wx = -12; wx <= 12; ++wx) {
            int32_t value = -1;
            if (wx > -12) printf(",");
            api.sampleMask(handle, spots[variant][0] + wx, spots[variant][1], &value);
            printf("%d", value < 0 ? -1 : value);
        }
        printf("],\"renderRow\":[");
        for (int wx = -40; wx <= 40; wx += 2) {
            if (wx > -40) printf(",");
            int delta = 0;
            for (int ch = 0; ch < 3; ++ch) {
                const int cIndex = (spots[variant][1] * bitmapWidth + spots[variant][0] + wx) * 4 + ch;
                const int d = (int)masked[cIndex] - (int)control[cIndex];
                if (d < 0) delta = 1; else if (d > 0 && delta == 0) delta = 2;
            }
            printf("%d", delta);
        }
        printf("],\"renderDeltas\":[");
        for (int wy = -28; wy <= 28; wy += 4) {
            if (wy > -28) printf(",");
            printf("[");
            for (int wx = -28; wx <= 28; wx += 4) {
                int sum = 0;
                if (wx > -28) printf(",");
                for (int ch = 0; ch < 3; ++ch) {
                    const int index = ((spots[variant][1] + wy) * bitmapWidth
                                       + spots[variant][0] + wx) * 4 + ch;
                    sum += (int)masked[index] - (int)control[index];
                }
                printf("%d", sum);
            }
            printf("]");
        }
        printf("]}\n");
        require(api.freeMask(handle) == 0, "auto-mask mask release");
    }
    release(&parameters);
    release(&autoSettings);
    api.releaseSource(file);
    free(control);
    free(masked);
}

// The AI segmentation arc, measured from the C engine exports. The menu in the
// app (SegmentationMaskingJobManager) is Swift and ends in the ML models, but
// its entire surface is this contract: a session from the settings, a
// preflight(processor, type) that loads the model, and finders that return
// ICSegmentationMask objects whose Gray8 bitmap feeds the mask authoring
// (COMask with AISubject/AIBackground/AISkin generators).
static void dumpSegmentationMask(SegmentationAPI seg, BitmapAPI api, const char *variant,
                                 ICSegmentationMask *mask, int edge) {
    if (!mask) {
        printf("{\"case\":\"segmentation\",\"variant\":\"%s\",\"edge\":%d,\"mask\":null}\n",
               variant, edge);
        return;
    }
    const ICRect bounds = seg.maskBounds(mask);
    const int32_t touching = seg.maskTouching(mask);
    ICBitmap *bitmap = seg.maskBitmap(mask);
    printf("{\"case\":\"segmentation\",\"variant\":\"%s\",\"edge\":%d,"
           "\"bounds\":{\"x\":%d,\"y\":%d,\"w\":%d,\"h\":%d},\"touchingEdge\":%d",
           variant, edge, bounds.x, bounds.y, bounds.w, bounds.h, touching);
    if (bitmap) {
        const int32_t width = api.width(bitmap), height = api.height(bitmap);
        const int32_t stride = api.stride(bitmap), format = api.format(bitmap);
        const unsigned char *pixels = api.data(bitmap);
        printf(",\"bitmap\":{\"width\":%d,\"height\":%d,\"stride\":%d,\"format\":%d,"
               "\"coverage\":", width, height, stride, format);
        if (format == gray8 && pixels && width > 0 && height > 0 && stride >= width) {
            long long covered = 0, sum = 0;
            for (int y = 0; y < height; ++y)
                for (int x = 0; x < width; ++x) {
                    const int value = pixels[y * stride + x];
                    if (value) ++covered;
                    sum += value;
                }
            printf("%lld,\"sum\":%lld", covered, sum);
        } else printf("null");
        printf("}");
        api.releaseBitmap(bitmap);
    }
    printf("}\n");
}

static void runSegmentationDNG(BitmapAPI api, SegmentationAPI seg, const char *path,
                               const unsigned char *seed, int edge) {
    setvbuf(stdout, NULL, _IONBF, 0);
    // Same settings prep as the auto-mask: the RAW/pixel size fields must
    // carry the fixture's dimensions or the RGB16 pipeline rejects the fetch.
    Guard settings = guarded(SETTINGS_SIZE, edge);
    memcpy(settings.data, seed, SETTINGS_SIZE);
    integer(settings.data, RAW_SIZE, bitmapWidth);
    integer(settings.data, RAW_SIZE + 4, bitmapHeight);
    real(settings.data, PIXEL_SIZE, 1);
    real(settings.data, PIXEL_SIZE + 4, 1);
    protect(&settings, 0);
    ICImageFile *file = api.createSource(path, NULL);
    require(file != NULL, "segmentation image source");
    const int32_t processor = api.createProcessor("synthetic segmentation oracle");
    require(processor >= 0, "ICP_Create failed");
    require(api.setSource(processor, file, "", 0) == 0, "ICP_SetSource failed");
    ICSegmentationSession *session = seg.sessionCreate((const ICSettings *)settings.data);
    printf("{\"case\":\"segmentation\",\"variant\":\"session\",\"edge\":%d,\"session\":%s}\n",
           edge, session ? "created" : "null");
    if (!session) { release(&settings); api.releaseProcessor(processor); api.releaseSource(file); return; }
    // type 1 = SUBJECT (validateStateForSegmentationType: POINT=0/SUBJECT=1/SKIN=2).
    const int32_t readyBefore = seg.sessionIsReady(session, 1);
    const int32_t preflight = seg.sessionPreflight(session, processor, 1);
    const int32_t readyAfter = seg.sessionIsReady(session, 1);
    printf("{\"case\":\"segmentation\",\"variant\":\"preflight\",\"edge\":%d,"
           "\"readyBefore\":%d,\"preflight\":%d,\"readyAfter\":%d}\n",
           edge, readyBefore, preflight, readyAfter);
    ICSegmentationMask *subject = NULL;
    const int32_t subjectStatus = seg.findSubject(session, 0, processor, &subject);
    printf("{\"case\":\"segmentation\",\"variant\":\"subject-status\",\"edge\":%d,"
           "\"status\":%d}\n", edge, subjectStatus);
    dumpSegmentationMask(seg, api, "subject", subject, edge);
    ICSegmentationMask *background = NULL;
    const int32_t backgroundStatus = seg.findSubject(session, 1, processor, &background);
    printf("{\"case\":\"segmentation\",\"variant\":\"background-status\",\"edge\":%d,"
           "\"status\":%d}\n", edge, backgroundStatus);
    dumpSegmentationMask(seg, api, "background", background, edge);
    ICSegmentationMask *point = NULL;
    const int32_t pointStatus = seg.findAtPoint(session, &point, 640, 480);
    printf("{\"case\":\"segmentation\",\"variant\":\"point-status\",\"edge\":%d,"
           "\"status\":%d}\n", edge, pointStatus);
    dumpSegmentationMask(seg, api, "point", point, edge);
    ICSegmentationMask *rectangle = NULL;
    const int32_t rectangleStatus = seg.findFromRectangle(session, &rectangle, 256, 240, 1000, 720);
    printf("{\"case\":\"segmentation\",\"variant\":\"rectangle-status\",\"edge\":%d,"
           "\"status\":%d}\n", edge, rectangleStatus);
    dumpSegmentationMask(seg, api, "rectangle", rectangle, edge);
    ICSegmentationMask *skin = NULL;
    unsigned char skinOptions[32] = {0};
    const int32_t skinStatus = seg.findSkin(session, processor, skinOptions, &skin);
    printf("{\"case\":\"segmentation\",\"variant\":\"skin-status\",\"edge\":%d,"
           "\"status\":%d}\n", edge, skinStatus);
    dumpSegmentationMask(seg, api, "skin", skin, edge);
    if (subject) {
        // Refine takes the raw x0/x1 pair GetBounds returned.
        const ICRect bounds = seg.maskBounds(subject);
        uint64_t lo = 0, hi = 0;
        memcpy(&lo, &bounds, 8);
        memcpy(&hi, (const char *)&bounds + 8, 8);
        ICBitmap *refined = NULL;
        const int32_t refineStatus = seg.maskRefine(subject, &refined, file,
                                                    (const ICSettings *)settings.data, lo, hi);
        printf("{\"case\":\"segmentation\",\"variant\":\"refine-status\",\"edge\":%d,"
               "\"status\":%d}\n", edge, refineStatus);
        if (refined) {
            const int32_t width = api.width(refined), height = api.height(refined);
            const int32_t stride = api.stride(refined), format = api.format(refined);
            printf("{\"case\":\"segmentation\",\"variant\":\"refine\",\"edge\":%d,"
                   "\"bitmap\":{\"width\":%d,\"height\":%d,\"stride\":%d,\"format\":%d}}\n",
                   edge, width, height, stride, format);
            api.releaseBitmap(refined);
        }
        ICBitmap *full = seg.maskFullBitmap(subject);
        if (full) {
            const int32_t width = api.width(full), height = api.height(full);
            const int32_t stride = api.stride(full), format = api.format(full);
            printf("{\"case\":\"segmentation\",\"variant\":\"full\",\"edge\":%d,"
                   "\"bitmap\":{\"width\":%d,\"height\":%d,\"stride\":%d,\"format\":%d}}\n",
                   edge, width, height, stride, format);
            api.releaseBitmap(full);
        }
    }
    if (skin) seg.maskFree(skin);
    if (rectangle) seg.maskFree(rectangle);
    if (point) seg.maskFree(point);
    if (background) seg.maskFree(background);
    if (subject) seg.maskFree(subject);
    const int32_t terminate = seg.sessionTerminate(session);
    printf("{\"case\":\"segmentation\",\"variant\":\"terminate\",\"edge\":%d,"
           "\"status\":%d}\n", edge, terminate);
    seg.sessionFree(session);
    require(api.releaseProcessor(processor) == 0, "ICP_Release failed");
    api.releaseSource(file);
    release(&settings);
}

// The auto-mask law probes. The engaged baseline (auto-mask-dng) shows the
// mode-2 stored coverage zeroed on the far side of the fixture's hard color
// edge (RAW x=64: pigments {13000,23000,10000} vs {27000,16000,21000}) and
// kept byte-exact on the reference side. These variants isolate the law's
// parameters on the same fixture:
//   timing    - the coverage between DrawPath and EndPath decides whether
//               the suppression runs at the release (the EndPath analysis)
//               or per dab.
//   cross     - a 3-point stroke from x=48 to x=80 crossing the edge: a
//               per-dab reference keeps both sides, a whole-stroke
//               reference keeps one.
//   step8500/step5000/step100 - the fixture's vertical RAW offsets (y<40
//               +8500, y>=64 +5000, and the (y/16)*100 band ramp) give
//               three graded luminance steps; the suppression boundary's
//               presence or absence at each step bounds the similarity
//               threshold.
//   erase3    - mode 3 (the auto-mask erase) on a mask prefilled with 128:
//               the erase should subtract only on the reference side.
//   offset    - the dab centered 8 RAW pixels past the edge: the suppression
//               boundary must stay at the edge, not the dab center.
//   field0..10 - the settings field at +0xec0c swept over the accepted
//               range's boundary: MaskBeginPath rejects [10, 799] and the
//               field's value may select the segmentation parameters.
static void runAutoMaskLawDNG(BitmapAPI api, const char *path, const unsigned char *settings, int edge) {
    const float brush[4] = {16, 50, 100, 100};
    enum { maskField = 0xec0c };
    Guard autoSettings = guarded(SETTINGS_SIZE, edge);
    memcpy(autoSettings.data, settings, SETTINGS_SIZE);
    integer(autoSettings.data, RAW_SIZE, bitmapWidth);
    integer(autoSettings.data, RAW_SIZE + 4, bitmapHeight);
    real(autoSettings.data, PIXEL_SIZE, 1);
    real(autoSettings.data, PIXEL_SIZE + 4, 1);
    int32_t defaultField = 0;
    memcpy(&defaultField, autoSettings.data + maskField, 4);
    protect(&autoSettings, 0);
    ICImageFile *file = api.createSource(path, NULL);
    require(file != NULL, "auto-mask image source");
    Guard parameters = guarded(8, edge);
    integer(parameters.data, 0, 0);
    integer(parameters.data, 4, 0);
    protect(&parameters, 0);
    printf("{\"case\":\"auto-mask-law\",\"defaultField\":%d}\n", defaultField);
    struct {
        const char *name;
        int32_t mode, xs[3], ys[3], times[3];
        int points, prefill, field, column, half, timing;
    } const variants[] = {
        {"timing", 2, {64, 0, 0}, {128, 0, 0}, {100, 0, 0}, 1, -1, -1, 0, 12, 1},
        {"cross", 2, {48, 64, 80}, {128, 128, 128}, {100, 110, 120}, 3, -1, -1, 0, 28, 0},
        {"crossflat", 2, {160, 180, 200}, {128, 128, 128}, {100, 110, 120}, 3, -1, -1, 0, 28, 0},
        {"mixedstart", 2, {50, 80, 100}, {128, 128, 128}, {100, 110, 120}, 3, -1, -1, 0, 28, 0},
        {"latecross", 2, {80, 64, 48}, {128, 128, 128}, {100, 110, 120}, 3, -1, -1, 0, 28, 0},
        {"cross5000", 2, {100, 100, 100}, {56, 64, 72}, {100, 110, 120}, 3, -1, -1, 1, 12, 0},
        {"cross8500", 2, {100, 100, 100}, {36, 44, 52}, {100, 110, 120}, 3, -1, -1, 1, 12, 0},
        {"step8500", 2, {100, 0, 0}, {44, 0, 0}, {100, 0, 0}, 1, -1, -1, 1, 12, 0},
        {"step5000", 2, {100, 0, 0}, {64, 0, 0}, {100, 0, 0}, 1, -1, -1, 1, 12, 0},
        {"step100", 2, {100, 0, 0}, {84, 0, 0}, {100, 0, 0}, 1, -1, -1, 1, 12, 0},
        {"erase3", 3, {64, 0, 0}, {128, 0, 0}, {100, 0, 0}, 1, 128, -1, 0, 12, 0},
        // The PLAIN Draw Mask (mode 0) and its erase (mode 1) - no
        // auto-mask at all. The row, the column and the erase over a
        // 128 prefill settle whether the plain stamp equals the
        // auto-mask family's stamp (the +0xec0c=7 rows) or the +-1
        // variant the edge cases hinted at.
        {"plain0", 0, {64, 0, 0}, {128, 0, 0}, {100, 0, 0}, 1, -1, -1, 0, 12, 0},
        {"plain0c", 0, {64, 0, 0}, {128, 0, 0}, {100, 0, 0}, 1, -1, -1, 1, 12, 0},
        {"plain1", 1, {64, 0, 0}, {128, 0, 0}, {100, 0, 0}, 1, 128, -1, 0, 12, 0},
        {"offset", 2, {72, 0, 0}, {128, 0, 0}, {100, 0, 0}, 1, -1, -1, 0, 12, 0},
        {"field0", 2, {64, 0, 0}, {128, 0, 0}, {100, 0, 0}, 1, -1, 0, 0, 12, 0},
        {"field1", 2, {64, 0, 0}, {128, 0, 0}, {100, 0, 0}, 1, -1, 1, 0, 12, 0},
        {"field2", 2, {64, 0, 0}, {128, 0, 0}, {100, 0, 0}, 1, -1, 2, 0, 12, 0},
        {"field3", 2, {64, 0, 0}, {128, 0, 0}, {100, 0, 0}, 1, -1, 3, 0, 12, 0},
        {"field4", 2, {64, 0, 0}, {128, 0, 0}, {100, 0, 0}, 1, -1, 4, 0, 12, 0},
        {"field5", 2, {64, 0, 0}, {128, 0, 0}, {100, 0, 0}, 1, -1, 5, 0, 12, 0},
        {"field6", 2, {64, 0, 0}, {128, 0, 0}, {100, 0, 0}, 1, -1, 6, 0, 12, 0},
        {"field7", 2, {64, 0, 0}, {128, 0, 0}, {100, 0, 0}, 1, -1, 7, 0, 12, 0},
        {"field8", 2, {64, 0, 0}, {128, 0, 0}, {100, 0, 0}, 1, -1, 8, 0, 12, 0},
        {"field9", 2, {64, 0, 0}, {128, 0, 0}, {100, 0, 0}, 1, -1, 9, 0, 12, 0},
        {"field10", 2, {64, 0, 0}, {128, 0, 0}, {100, 0, 0}, 1, -1, 10, 0, 12, 0},
    };
    for (size_t variant = 0; variant < sizeof(variants) / sizeof(variants[0]); ++variant) {
        const int points = variants[variant].points;
        if (variants[variant].field >= 0) {
            protect(&autoSettings, 1);
            integer(autoSettings.data, maskField, variants[variant].field);
            protect(&autoSettings, 0);
        }
        ICBitmap *blank = api.createBitmap(bitmapWidth, bitmapHeight, gray8);
        require(blank != NULL, "auto-mask law Gray8 allocation");
        int32_t stride;
        unsigned char *pixels = bitmapPixels(api, blank, gray8, 1, &stride);
        memset(pixels, variants[variant].prefill > 0 ? variants[variant].prefill : 0,
               (size_t)stride * bitmapHeight);
        uint32_t handle = 0;
        require(api.createMask(blank, &handle) == 0 && handle, "auto-mask law mask creation");
        api.releaseBitmap(blank);
        int32_t redraw = 0;
        float pointBrushes[3][4];
        for (int point = 0; point < 3; ++point) memcpy(pointBrushes[point], brush, sizeof(brush));
        const int32_t begin = api.beginPath(handle, (uint32_t)variants[variant].mode, file,
                                            parameters.data, (const ICSettings *)autoSettings.data,
                                            SETTINGS_SIZE);
        int32_t draw = -1, end = -1;
        if (!begin)
            draw = api.drawPath(handle, 3, points, pointBrushes[0],
                                variants[variant].xs, variants[variant].ys,
                                variants[variant].times, &redraw);
        if (variants[variant].timing && !draw && !begin) {
            printf("{\"case\":\"auto-mask-law\",\"variant\":\"%s\",\"mode\":%d,"
                   "\"spot\":[%d,%d],\"points\":%d,\"field\":%d,\"begin\":%d,\"draw\":%d,"
                   "\"afterDraw\":[",
                   variants[variant].name, variants[variant].mode, variants[variant].xs[0],
                   variants[variant].ys[0], points, variants[variant].field, begin, draw);
            for (int w = -variants[variant].half; w <= variants[variant].half; ++w) {
                int32_t value = -1;
                if (w > -variants[variant].half) printf(",");
                if (variants[variant].column)
                    api.sampleMask(handle, variants[variant].xs[0],
                                   variants[variant].ys[0] + w, &value);
                else
                    api.sampleMask(handle, variants[variant].xs[0] + w,
                                   variants[variant].ys[0], &value);
                printf("%d", value < 0 ? -1 : value);
            }
            printf("],");
        } else {
            printf("{\"case\":\"auto-mask-law\",\"variant\":\"%s\",\"mode\":%d,"
                   "\"spot\":[%d,%d],\"points\":%d,\"field\":%d,\"begin\":%d,\"draw\":%d,",
                   variants[variant].name, variants[variant].mode, variants[variant].xs[0],
                   variants[variant].ys[0], points, variants[variant].field, begin, draw);
        }
        if (!draw && !begin) end = api.endPath(handle);
        printf("\"end\":%d,\"coverage\":[", end);
        for (int w = -variants[variant].half; w <= variants[variant].half; ++w) {
            int32_t value = -1;
            if (w > -variants[variant].half) printf(",");
            if (variants[variant].column)
                api.sampleMask(handle, variants[variant].xs[0],
                               variants[variant].ys[0] + w, &value);
            else
                api.sampleMask(handle, variants[variant].xs[0] + w,
                               variants[variant].ys[0], &value);
            printf("%d", value < 0 ? -1 : value);
        }
        printf("]}\n");
        require(api.freeMask(handle) == 0, "auto-mask law mask release");
    }
    release(&parameters);
    release(&autoSettings);
    api.releaseSource(file);
}


// This is a marker in this specific native Save64 fixture, not a general
// XCon parser. Match both the chunk prefix and the inspected 3x3 grid header.
enum { healGainBytes = 40 + 3 * 3 * 12 };
static const unsigned char *fixtureGainData(const unsigned char *pack, size_t count) {
    const unsigned char key[] = {4, 'D', 'a', 't', 'a', 0, 0x22, 0xff, 0xff, 0xff, 0x42, 0x54};
    const uint32_t header[] = {1, 40, 2, 32, 32, 128, 112, 3, 3, 40};
    const unsigned char *answer = NULL;
    for (size_t i = 0; i + sizeof(key) + healGainBytes < count; ++i) {
        const unsigned char *data = pack + i + sizeof(key);
        if (!memcmp(pack + i, key, sizeof(key)) && !memcmp(data, header, sizeof(header)) &&
            data[healGainBytes] == 0xfe) {
            require(!answer, "duplicate synthetic gain payload");
            answer = data;
        }
    }
    return answer;
}

#ifdef CAPTURE_COVER_RGB16
extern int captureCoverRGB16(void *, const void *, int, int, int);
#endif

static void captureArchive(const char *kind, int edge, const void *bytes, size_t count) {
    char name[48];
    const int length = snprintf(name, sizeof(name), "%s-%d.comask", kind, edge);
    require(length > 0 && (size_t)length < sizeof(name), "bounded archive name");
    FILE *file = fopen(name, "wbx");
    require(file && fwrite(bytes, count, 1, file) == 1 && fclose(file) == 0, "write synthetic native archive");
}

static void captureMask(BitmapAPI api, const char *kind, int edge, uint32_t handle) {
    uint64_t length = 0;
    void *bytes = NULL;
    require(api.saveMask(&length, &bytes, handle, 0) == 0 && bytes && length > 0 && length < 131072,
            "bounded synthetic archive");
    captureArchive(kind, edge, bytes, (size_t)length);
    require(api.freeSavedMask(bytes) == 0, "release synthetic archive");
}

static void depositExplicitDab(BitmapAPI api, uint32_t handle, int32_t arrow, int edge,
                               uint32_t mode, Point destination, const float brush[4]) {
    Guard parameters = guarded(8, edge);
    integer(parameters.data, 0, 0);
    integer(parameters.data, 4, arrow);
    protect(&parameters, 0);
    const int32_t x = (int32_t)destination.x, y = (int32_t)destination.y, time = 100;
    int32_t redraw = 0;
    require(api.beginPath(handle, mode, NULL, parameters.data, NULL, 0) == 0 &&
            api.drawPath(handle, 3, 1, brush, &x, &y, &time, &redraw) == 0 &&
            api.endPath(handle) == 0 && redraw, "deposit native weighted stroke");
    release(&parameters);
}

static void depositZoneDab(BitmapAPI api, uint32_t handle, int32_t arrow, int edge,
                           Point destination, const float brush[4]) {
    depositExplicitDab(api, handle, arrow, edge, 102, destination, brush);
}

static void recordIntermediateStroke(BitmapAPI api, uint32_t handle, const char *label, int edge) {
    uint64_t length = 0;
    void *bytes = NULL;
    const int32_t status = api.saveMask(&length, &bytes, handle, 0);
    printf("{\"case\":\"%s\",\"edge\":%d,\"saveStatus\":%d}\n", label, edge, status);
    if (!status) {
        require(bytes && length > 0 && length < 131072, "bounded intermediate stroke");
        captureArchive(label, edge, bytes, (size_t)length);
    }
    if (bytes) require(api.freeSavedMask(bytes) == 0, "release intermediate stroke bytes");
}

// Repair erasing: odd low brush modes map to CDrawBuf blend 1
// (BlendModeFromBrushMode, NATIVE_REPAIR_ERASE_NOTES.md). Each stroke
// starts from a freshly built analysed two-arrow Heal (zones + gains),
// reports the accepted status trio, the surviving arrow records, the
// Gray8 coverage at the two dab centers, the saved archive before and
// after the stroke plus after re-analysis, and rendered pixels.
static uint32_t buildAnalysedHealCover(BitmapAPI api, ICImageFile *file, int edge, int32_t *arrowIDOut) {
    const Point source = {32, 112}, destination = {160, 144};
    const Point secondSource = {250, 46}, secondDestination = {184, 156};
    uint32_t handles[3] = {createRepairMaskWithCoverage(api, NULL, source, destination, 32, 2), 0, 0};
    require(api.updateCover(handles[0], file) == 0, "erase fixture first analysis");
    int32_t arrowID = 0;
    require(api.insertArrow(handles[0], &handles[1], 2, secondSource, secondDestination, &arrowID) == 0 &&
            handles[1] && arrowID > 0, "erase fixture second arrow");
    require(api.placeArrow(handles[1], &handles[2], arrowID, secondSource, secondDestination, 0) == 0 &&
            handles[2] && handles[2] != handles[1] && handles[2] != handles[0], "erase fixture placement");
    require(api.setMaskData(handles[2], 0, 36, "55555555-5555-4555-8555-555555555555") == 0, "erase fixture UUID");
    const float brush[4] = {22, 25, 100, 100};
    depositZoneDab(api, handles[2], arrowID, edge, secondDestination, brush);
    require(api.updateCover(handles[2], file) == 0, "erase fixture second analysis");
    releaseHandles(api, handles, 2);
    *arrowIDOut = arrowID;
    return handles[2];
}

static void runRepairEraseDNG(BitmapAPI api, const char *path, const unsigned char *seed, int edge) {
    struct { const char *name; int mode; Point at; float brush[4]; } strokes[] = {
        {"partial", 3, {160, 144}, {8, 50, 100, 100}},
        {"full-second", 3, {184, 156}, {26, 100, 100, 100}},
        {"empty", 3, {40, 40}, {8, 50, 100, 100}},
        {"partial-mode1", 1, {160, 144}, {8, 50, 100, 100}},
        {"partial-mode5", 5, {160, 144}, {8, 50, 100, 100}},
        {"partial-mode7", 7, {160, 144}, {8, 50, 100, 100}},
    };
    const Point samples[] = {{152, 140}, {160, 144}, {168, 148}, {184, 156}, {40, 40}};
    const size_t frameBytes = dngWidth * dngHeight * 4;
    unsigned char *frames = malloc(2 * frameBytes);
    ICImageFile *file = api.createSource(path, NULL);
    require(frames && file && renderFixture(api, path, seed, edge, 0, 0, frames) == 0, "erase baseline");
    for (size_t i = 0; i < sizeof(strokes) / sizeof(strokes[0]); ++i) {
        int32_t arrowID = 0;
        uint32_t handle = buildAnalysedHealCover(api, file, edge, &arrowID);
        int32_t before1 = -1, before2 = -1;
        require(api.sampleMask(handle, 160, 144, &before1) == 0 &&
                api.sampleMask(handle, 184, 156, &before2) == 0, "erase before samples");
        char label[44];
        snprintf(label, sizeof(label), "erase-%s-base", strokes[i].name);
        captureMask(api, label, edge, handle);
        Guard parameters = guarded(8, edge);
        integer(parameters.data, 0, 0);
        integer(parameters.data, 4, arrowID);
        protect(&parameters, 0);
        const int32_t x = (int32_t)strokes[i].at.x, y = (int32_t)strokes[i].at.y, time = 100;
        int32_t redraw = 0;
        const int32_t begin = api.beginPath(handle, (uint32_t)strokes[i].mode, NULL, parameters.data, NULL, 0);
        int32_t draw = -1, end = -1;
        if (!begin) draw = api.drawPath(handle, 3, 1, strokes[i].brush, &x, &y, &time, &redraw);
        if (!draw && !begin) end = api.endPath(handle);
        release(&parameters);
        Arrow records[2] = {0};
        uint32_t count = 0;
        const int32_t arrowsStatus = api.getArrow(handle, 2, records, &count);
        int32_t after1 = -1, after2 = -1;
        const int32_t s1 = api.sampleMask(handle, 160, 144, &after1);
        const int32_t s2 = api.sampleMask(handle, 184, 156, &after2);
        snprintf(label, sizeof(label), "erase-%s-after", strokes[i].name);
        captureMask(api, label, edge, handle);
        // Evidence dump on stderr (not part of the golden): the erase
        // footprint window for the partial strokes.
        if (strokes[i].mode == 3 && !strcmp(strokes[i].name, "partial")) {
            fprintf(stderr, "erase window edge=%d base/after at (160,144):\n", edge);
            for (int row = -10; row <= 10; ++row) {
                for (int col = -10; col <= 10; ++col) {
                    int32_t before = -1, afterGray = -1;
                    if (api.sampleMask(handle, 160 + col, 144 + row, &before) ||
                        api.sampleMask(handle, 160 + col, 144 + row, &afterGray)) { fprintf(stderr, "?,?"); continue; }
                    fprintf(stderr, "%3d/%-3d", before, afterGray);
                }
                fprintf(stderr, "\n");
            }
        }
        const int32_t updateStatus = api.updateCover(handle, file);
        const int32_t renderStatus = renderFixture(api, path, seed, edge, handle, 1, frames + frameBytes);
        snprintf(label, sizeof(label), "erase-%s-updated", strokes[i].name);
        captureMask(api, label, edge, handle);
        printf("{\"case\":\"repair-erase\",\"edge\":%d,\"stroke\":\"%s\",\"mode\":%d,\"at\":[%g,%g],"
               "\"begin\":%d,\"draw\":%d,\"end\":%d,\"redraw\":%d,\"arrowsStatus\":%d,\"count\":%u,\"arrows\":[",
               edge, strokes[i].name, strokes[i].mode, strokes[i].at.x, strokes[i].at.y,
               begin, draw, end, redraw, arrowsStatus, count);
        for (uint32_t a = 0; a < count && a < 2; ++a)
            printf("%s{\"id\":%d,\"options\":%u,\"source\":[%g,%g],\"destination\":[%g,%g]}",
                   a ? "," : "", records[a].id, records[a].options,
                   records[a].source.x, records[a].source.y, records[a].destination.x, records[a].destination.y);
        printf("],\"gray\":{\"first\":[%d,%d,%d],\"second\":[%d,%d,%d]},\"update\":%d,\"render\":%d,\"samples\":[",
               before1, s1, after1, before2, s2, after2, updateStatus, renderStatus);
        for (size_t j = 0; j < sizeof(samples) / sizeof(samples[0]); ++j) {
            const int px = (int)samples[j].x, py = (int)samples[j].y;
            const unsigned char *base = frames + (py * dngWidth + px) * 4;
            const unsigned char *after = frames + frameBytes + (py * dngWidth + px) * 4;
            if (renderStatus != 0) memset((void *)(frames + frameBytes + (py * dngWidth + px) * 4), 0, 4);
            printf("%s[%d,%d,\"%02x%02x%02x%02x\",\"%02x%02x%02x%02x\"]",
                   j ? "," : "", px, py, base[0], base[1], base[2], base[3],
                   after[0], after[1], after[2], after[3]);
        }
        puts("]}");
        require(api.freeMask(handle) == 0, "release erase stroke cover");
    }
    free(frames);
    api.releaseSource(file);
}

// Mixed Vec roles: a Clone arrow inserted into a Heal cover and the
// mirror. Every fixture carries one numeric arrow type throughout, so
// the original's acceptance, the arrow records, the zone composition
// of a weighted stroke against a mixed cover and the fit are untested;
// this probe reports each status without aborting - a rejection is
// itself the decode.
static void runMixedVecDNG(BitmapAPI api, const char *path, const unsigned char *seed, int edge) {
    (void)seed;
    const Point healSource = {32, 112}, healDestination = {160, 144};
    const Point cloneSource = {250, 46}, cloneDestination = {184, 156};
    const float appendBrush[4] = {22, 25, 100, 100};
    ICImageFile *file = api.createSource(path, NULL);
    require(file != NULL, "mixed cover analysis source");
    for (int mirror = 0; mirror < 2; ++mirror) {
        const uint32_t coverType = mirror ? 1u : 2u;
        const uint32_t arrowType = mirror ? 2u : 1u;
        const char *label = mirror ? "mixed-clone" : "mixed-heal";
        char kind[40];
        uint32_t base = createRepairMaskWithCoverage(api, NULL, healSource, healDestination, 32, coverType);
        require(api.setMaskData(base, 0, 36, mirror
                                ? "99999999-9999-4999-8999-999999999999"
                                : "88888888-8888-4888-8888-888888888888") == 0, "mixed mask id");
        require(api.updateCover(base, file) == 0, "analysed mixed base");
        snprintf(kind, sizeof(kind), "%s-base", label);
        captureMask(api, kind, edge, base);
        uint32_t mixed = 0;
        int32_t insertedID = 0;
        const int32_t insertStatus = api.insertArrow(base, &mixed, (int32_t)arrowType,
                                                      cloneSource, cloneDestination, &insertedID);
        printf("{\"case\":\"%s-insert\",\"edge\":%d,\"status\":%d,\"handle\":%u,\"id\":%d}\n",
               label, edge, insertStatus, mixed, insertedID);
        if (insertStatus || !mixed) continue;
        uint32_t type = 0;
        const int32_t typeStatus = api.coverType(mixed, &type);
        printf("{\"case\":\"%s-cover-type\",\"edge\":%d,\"status\":%d,\"type\":%u}\n",
               label, edge, typeStatus, type);
        Arrow arrows[4] = {0};
        uint32_t count = 0;
        const int32_t getStatus = api.getArrow(mixed, 4, arrows, &count);
        printf("{\"case\":\"%s-arrows\",\"edge\":%d,\"status\":%d,\"count\":%u}\n",
               label, edge, getStatus, count);
        for (uint32_t i = 0; !getStatus && i < count && i < 4; ++i)
            printf("{\"case\":\"%s-arrow\",\"edge\":%d,\"index\":%u,\"id\":%d,\"type\":%u,"
                   "\"options\":%u,\"sx\":%d,\"sy\":%d,\"dx\":%d,\"dy\":%d}\n",
                   label, edge, i, arrows[i].id, arrows[i].type, arrows[i].options,
                   (int)arrows[i].source.x, (int)arrows[i].source.y,
                   (int)arrows[i].destination.x, (int)arrows[i].destination.y);
        snprintf(kind, sizeof(kind), "%s-insert", label);
        recordIntermediateStroke(api, mixed, kind, edge);
        // The weighted stroke targets the FOREIGN arrow: mode 102 with
        // its ID. Each status reports; a rejection is data.
        Guard parameters = guarded(8, edge);
        integer(parameters.data, 0, 0);
        integer(parameters.data, 4, insertedID);
        protect(&parameters, 0);
        const int32_t x = (int32_t)cloneDestination.x, y = (int32_t)cloneDestination.y, time = 100;
        int32_t redraw = 0;
        const int32_t beginStatus = api.beginPath(mixed, 102, NULL, parameters.data, NULL, 0);
        int32_t drawStatus = -1, endStatus = -1;
        if (!beginStatus) {
            drawStatus = api.drawPath(mixed, 3, 1, appendBrush, &x, &y, &time, &redraw);
            if (!drawStatus) endStatus = api.endPath(mixed);
        }
        printf("{\"case\":\"%s-dab\",\"edge\":%d,\"begin\":%d,\"draw\":%d,\"end\":%d,\"redraw\":%d}\n",
               label, edge, beginStatus, drawStatus, endStatus, redraw);
        release(&parameters);
        if (!beginStatus && !drawStatus && !endStatus) {
            snprintf(kind, sizeof(kind), "%s-dab", label);
            recordIntermediateStroke(api, mixed, kind, edge);
            const int32_t fitStatus = api.updateCover(mixed, file);
            printf("{\"case\":\"%s-fit\",\"edge\":%d,\"status\":%d}\n", label, edge, fitStatus);
            if (!fitStatus) {
                snprintf(kind, sizeof(kind), "%s-fitted", label);
                captureMask(api, kind, edge, mixed);
            }
        }
        require(api.freeMask(mixed) == 0, "release mixed cover");
        require(api.freeMask(base) == 0, "release mixed base");
    }
    api.releaseSource(file);
}

static void runHealStrokeZonesDNG(BitmapAPI api, const char *path, const unsigned char *seed, int edge) {
    const Point origin = {32, 112}, destination = {160, 144};
    const Point source = {250, 46}, overlap = {184, 156};
    const float appendBrush[4] = {22, 25, 100, 100}, extendBrush[4] = {9, 50, 67, 100};
    const uint32_t base = createRepairMaskWithCoverage(api, NULL, origin, destination, 32, 2);
    unsigned char *frame = malloc(dngWidth * dngHeight * 4);
    require(frame && renderFixture(api, path, seed, edge, base, 1, frame) == 0, "stroke control");
    free(frame);
    ICImageFile *file = api.createSource(path, NULL);
    require(file && api.updateCover(base, file) == 0 &&
            api.setMaskData(base, 0, 36, "66666666-6666-4666-8666-666666666666") == 0, "analysed stroke base");
    captureMask(api, "stroke-heal-base", edge, base);

    uint32_t appended = 0;
    int32_t newID = 0;
    require(api.insertArrow(base, &appended, 2, source, overlap, &newID) == 0 &&
            appended && appended != base && newID > 0, "insert arrow before native overlap stroke");
    recordIntermediateStroke(api, appended, "stroke-heal-insert", edge);
    depositZoneDab(api, appended, newID, edge, overlap, appendBrush);
    recordIntermediateStroke(api, appended, "stroke-heal-append", edge);
    require(api.updateCover(appended, file) == 0, "regenerate gains after append");
    captureMask(api, "stroke-heal-append-fitted", edge, appended);
    Arrow arrows[2] = {0};
    uint32_t count = 0;
    require(api.getArrow(appended, 2, arrows, &count) == 0 && count == 2 && arrows[0].id > 0,
            "existing first arrow ID");
    depositZoneDab(api, appended, arrows[0].id, edge, (Point){178, 149}, extendBrush);
    recordIntermediateStroke(api, appended, "stroke-heal-extend", edge);
    require(api.updateCover(appended, file) == 0, "regenerate gains after extension");
    captureMask(api, "stroke-heal-extend-fitted", edge, appended);
    require(api.freeMask(appended) == 0 && api.freeMask(base) == 0, "release weighted stroke controls");

    ICBitmap *empty = api.createBitmap(bitmapWidth, bitmapHeight, gray8);
    require(empty != NULL, "empty drawing bitmap");
    int32_t stride = 0;
    unsigned char *pixels = bitmapPixels(api, empty, gray8, 1, &stride);
    for (int y = 0; y < bitmapHeight; ++y) memset(pixels + y * stride, 0, bitmapWidth);
    uint32_t fresh[4] = {0};
    require(api.createMask(empty, &fresh[0]) == 0 && fresh[0], "empty drawing handle");
    api.releaseBitmap(empty);
    require(api.setCover(fresh[0], &fresh[1], 2) == 0 && fresh[1] && fresh[1] != fresh[0] &&
            api.setMaskData(fresh[1], 0, 36, "77777777-7777-4777-8777-777777777777") == 0, "fresh Heal layer");
    captureMask(api, "stroke-heal-fresh", edge, fresh[1]);
    int32_t firstID = 0;
    require(api.insertArrow(fresh[1], &fresh[2], 2, origin, destination, &firstID) == 0 &&
            fresh[2] && fresh[2] != fresh[1] && firstID > 0, "first brush arrow");
    depositZoneDab(api, fresh[2], firstID, edge, destination, appendBrush);
    recordIntermediateStroke(api, fresh[2], "stroke-heal-first", edge);
    require(api.insertArrow(fresh[2], &fresh[3], 2, source, overlap, &newID) == 0 &&
            fresh[3] && fresh[3] != fresh[2] && newID > 0, "second brush arrow without analysis");
    depositZoneDab(api, fresh[3], newID, edge, overlap, appendBrush);
    recordIntermediateStroke(api, fresh[3], "stroke-heal-second", edge);
    require(api.updateCover(fresh[3], file) == 0, "regenerate gains after fresh pair");
    captureMask(api, "stroke-heal-second-fitted", edge, fresh[3]);
    uint32_t overwritten = 0;
    int32_t replacementID = 0;
    const Point center = {172, 150};
    const float replaceBrush[4] = {100, 100, 100, 100};
    require(api.insertArrow(fresh[3], &overwritten, 2, (Point){50, 56}, center, &replacementID) == 0 &&
            overwritten && overwritten != fresh[3] && replacementID > 0, "insert covering arrow");
    depositZoneDab(api, overwritten, replacementID, edge, center, replaceBrush);
    require(api.updateCover(overwritten, file) == 0, "fit after fully overwriting earlier arrows");
    captureMask(api, "stroke-heal-overwritten", edge, overwritten);
    Arrow covered[3] = {0};
    uint32_t coveredCount = 0;
    require(api.getArrow(overwritten, 3, covered, &coveredCount) == 0 && coveredCount == 3,
            "two empty boxes and one active arrow");
    for (int i = 0; i <= 2; i += 2) {
        uint32_t removed = 0;
        require(api.deleteArrow(overwritten, &removed, covered[i].id) == 0 && removed && removed != overwritten,
                "delete from a map with retained empty boxes");
        captureMask(api, i == 0 ? "delete-heal-empty-box" : "delete-heal-all-boxes-empty", edge, removed);
        require(api.freeMask(removed) == 0, "release edit of map with empty boxes");
    }
    require(api.freeMask(overwritten) == 0, "release overwritten stroke");
    api.releaseSource(file);
    releaseHandles(api, fresh, 4);
}

static void runHealPreviewDNG(BitmapAPI api, const char *path, const unsigned char *seed, int edge,
                              ICImageFile *file, uint32_t mask, int32_t arrowID, Point destination) {
    const Point sources[] = {{238, 46}, {202, 144}, {160, 144}};
    const Point samples[] = {{145, 140}, {160, 130}, {177, 145}, {184, 156}, {199, 155}};
    const size_t frameBytes = dngWidth * dngHeight * 4;
    unsigned char *frames = malloc(5 * frameBytes);
    require(frames && renderFixture(api, path, seed, edge, 0, 0, frames) == 0, "preview baseline");
    captureMask(api, "heal-preview-base", edge, mask);
    for (size_t i = 0; i < sizeof(sources) / sizeof(sources[0]); ++i) {
        uint32_t preview = 0, committed = 0;
        require(api.placeArrow(mask, &preview, arrowID, sources[i], destination, 1) == 0 &&
                preview && preview != mask &&
                api.placeArrow(mask, &committed, arrowID, sources[i], destination, 0) == 0 &&
                committed && committed != mask && committed != preview, "mode-1 vs mode-0 placement");
        require(renderFixture(api, path, seed, edge, preview, 1, frames + frameBytes) == 0 &&
                renderFixture(api, path, seed, edge, committed, 1, frames + 2 * frameBytes) == 0,
                "mode-1 and mode-0 without CoverUpdate");
        require(api.updateCover(preview, file) == 0 &&
                renderFixture(api, path, seed, edge, preview, 1, frames + 3 * frameBytes) == 0 &&
                api.updateCover(committed, file) == 0 &&
                renderFixture(api, path, seed, edge, committed, 1, frames + 4 * frameBytes) == 0,
                "preview and release with CoverUpdate");
        Arrow records[2] = {0};
        uint32_t count = 0;
        require(api.getArrow(preview, 2, records, &count) == 0 && count == 2, "read refreshed preview options");
        printf("{\"edge\":%d,\"source\":[%g,%g],\"updatedOptions\":[%u,%u],\"samples\":[", edge,
               sources[i].x, sources[i].y, records[0].options, records[1].options);
        for (size_t j = 0; j < sizeof(samples) / sizeof(samples[0]); ++j) {
            const int x = (int)samples[j].x, y = (int)samples[j].y;
            printf("%s[%d,%d", j ? "," : "", x, y);
            for (int k = 0; k < 5; ++k) {
                const unsigned char *p = frames + k * frameBytes + (y * dngWidth + x) * 4;
                printf(",\"%02x%02x%02x%02x\"", p[0], p[1], p[2], p[3]);
            }
            putchar(']');
        }
        printf("]}\n");
        require(api.freeMask(preview) == 0 && api.freeMask(committed) == 0, "release preview and final masks");
    }
    free(frames);
}

// Destination motion: move the analysed Heal arrow's destination while the
// source stays (three spots, one re-analysis each), plus a whole-arrow
// translation control. Every placement reports the surviving arrow records
// (does the source follow?), the Gray8 coverage at the old and new
// destination centers (does the drawn dab move?), the saved archive, and
// rendered pixels before and after the move's re-analysis.
static void runHealDestinationMoveDNG(BitmapAPI api, const char *path, const unsigned char *seed, int edge,
                                      const char *kind, ICImageFile *file, uint32_t mask, int32_t arrowID,
                                      Point source, Point destination) {
    const Point moves[] = {
        {168, 148},  // near, inside the first arrow's 32 px dab
        {255, 144},  // far, outside every dab
        {160, 144},  // exactly onto the first arrow's destination
    };
    const Point samples[] = {{160, 144}, {168, 148}, {184, 156}, {200, 168}, {255, 144}, {32, 112}};
    const size_t moveCount = sizeof(moves) / sizeof(moves[0]);
    const size_t frameBytes = dngWidth * dngHeight * 4;
    unsigned char *frames = malloc(3 * frameBytes);
    require(frames && renderFixture(api, path, seed, edge, 0, 0, frames) == 0, "destination-move baseline");
    require(renderFixture(api, path, seed, edge, mask, 1, frames + frameBytes) == 0,
            "destination-move analysed render");
    char baseLabel[40];
    snprintf(baseLabel, sizeof(baseLabel), "%s-destination-base", kind);
    captureMask(api, baseLabel, edge, mask);
    for (size_t i = 0; i < moveCount + 2; ++i) {
        const int translated = i == moveCount;
        const int outside = i == moveCount + 1;
        const Point placedSource = translated ? (Point){source.x + 16, source.y + 12} : source;
        const Point placedDestination = translated ? (Point){destination.x + 16, destination.y + 12}
                                   : outside ? (Point){350, 300} : moves[i];
        uint32_t preview = 0, committed = 0;
        const int32_t previewStatus = api.placeArrow(mask, &preview, arrowID, placedSource, placedDestination, 1);
        const int32_t commitStatus = api.placeArrow(mask, &committed, arrowID, placedSource, placedDestination, 0);
        printf("{\"case\":\"%s-destination-move\",\"edge\":%d,\"move\":%zu,\"translated\":%d,\"outside\":%d,"
               "\"from\":[%g,%g],\"to\":[%g,%g],\"sourceKept\":[%g,%g],"
               "\"previewStatus\":%d,\"commitStatus\":%d",
               kind, edge, i, translated ? 1 : 0, outside ? 1 : 0, destination.x, destination.y,
               placedDestination.x, placedDestination.y, placedSource.x, placedSource.y,
               previewStatus, commitStatus);
        if (previewStatus == 0 && commitStatus == 0 && preview && committed && preview != committed) {
            Arrow records[2] = {0};
            uint32_t count = 0;
            const int32_t arrowsStatus = api.getArrow(committed, 2, records, &count);
            int32_t oldGray = -1, newGray = -1;
            const int32_t oldSample = api.sampleMask(committed, (int)destination.x, (int)destination.y, &oldGray);
            const int32_t newSample = api.sampleMask(committed, (int)placedDestination.x, (int)placedDestination.y, &newGray);
            char label[52];
            // The mode-0 placement BEFORE re-analysis: the byte-parity state
            // (Vec bits moved, zone map unchanged, gain grids cleared).
            snprintf(label, sizeof(label), "%s-destination-move-%zu-commit-raw", kind, i);
            captureMask(api, label, edge, committed);
            const int32_t updateStatus = api.updateCover(committed, file);
            const int32_t renderStatus = renderFixture(api, path, seed, edge, committed, 1, frames + 2 * frameBytes);
            snprintf(label, sizeof(label), "%s-destination-move-%zu-preview", kind, i);
            captureMask(api, label, edge, preview);
            snprintf(label, sizeof(label), "%s-destination-move-%zu-commit", kind, i);
            captureMask(api, label, edge, committed);
            printf(",\"accepted\":true,\"arrowsStatus\":%d,\"count\":%u,\"arrows\":[", arrowsStatus, count);
            for (uint32_t a = 0; a < count && a < 2; ++a)
                printf("%s{\"id\":%d,\"options\":%u,\"source\":[%g,%g],\"destination\":[%g,%g]}",
                       a ? "," : "", records[a].id, records[a].options,
                       records[a].source.x, records[a].source.y,
                       records[a].destination.x, records[a].destination.y);
            printf("],\"gray\":{\"oldDestination\":[%d,%d],\"newDestination\":[%d,%d]},"
                   "\"updateStatus\":%d,\"renderStatus\":%d,\"samples\":[",
                   oldSample, oldGray, newSample, newGray, updateStatus, renderStatus);
            for (size_t j = 0; j < sizeof(samples) / sizeof(samples[0]); ++j) {
                const int x = (int)samples[j].x, y = (int)samples[j].y;
                const unsigned char *base = frames + (y * dngWidth + x) * 4;
                const unsigned char *before = frames + frameBytes + (y * dngWidth + x) * 4;
                unsigned char *after = frames + 2 * frameBytes + (y * dngWidth + x) * 4;
                if (renderStatus != 0) memset(after, 0, 4);
                printf("%s[%d,%d,\"%02x%02x%02x%02x\",\"%02x%02x%02x%02x\",\"%02x%02x%02x%02x\"]",
                       j ? "," : "", x, y, base[0], base[1], base[2], base[3],
                       before[0], before[1], before[2], before[3],
                       after[0], after[1], after[2], after[3]);
            }
            putchar(']');
            require(api.freeMask(preview) == 0 && api.freeMask(committed) == 0, "release destination moves");
        } else {
            printf(",\"accepted\":false");
            if (preview) require(api.freeMask(preview) == 0, "release rejected destination preview");
            if (committed) require(api.freeMask(committed) == 0, "release rejected destination commit");
        }
        puts("}");
    }
    free(frames);
}

static void captureHealDeletes(BitmapAPI api, ICImageFile *file, uint32_t handle, const Arrow records[2],
                               int edge, int overlaps) {
    const char *kind = overlaps ? "overlap" : "disjoint";
    char label[45];
    for (int i = 0; i < 2; ++i) {
        uint32_t edited = 0, last = 0, count = 0;
        Arrow survivor = {0};
        require(api.deleteArrow(handle, &edited, records[i].id) == 0 && edited && edited != handle &&
                api.getArrow(edited, 1, &survivor, &count) == 0 && count == 1 && survivor.id > 0,
                "copy-delete analysed Heal arrow");
        snprintf(label, sizeof(label), "delete-heal-%s-%d", kind, i);
        captureMask(api, label, edge, edited);
        if (overlaps && i == 0) {
            require(api.deleteArrow(edited, &last, survivor.id) == 0 && last && last != edited && last != handle,
                    "copy-delete last analysed Heal arrow");
            captureMask(api, "delete-heal-last", edge, last);
            require(api.freeMask(last) == 0, "release last-arrow edit");
        }
        require(api.updateCover(edited, file) == 0, "update one-arrow Heal after deletion");
        snprintf(label, sizeof(label), "delete-heal-%s-%d-fitted", kind, i);
        captureMask(api, label, edge, edited);
        require(api.freeMask(edited) == 0, "release arrow deletion");
    }
}

static void captureTripleHealDeletes(BitmapAPI api, ICImageFile *file, uint32_t base, int edge) {
    const Point center = {168, 148};
    const float brush[4] = {21, 44, 82, 73};
    uint32_t handle = 0, count = 0;
    int32_t id = 0;
    Arrow records[3] = {0};
    require(api.insertArrow(base, &handle, 2, (Point){65, 56}, center, &id) == 0 &&
            handle && handle != base && id > 0, "insert third overlapping Heal");
    depositZoneDab(api, handle, id, edge, center, brush);
    require(api.updateCover(handle, file) == 0 && api.getArrow(handle, 3, records, &count) == 0 &&
            count == 3 && records[2].id == id, "analyse three overlapping Heal arrows");
    captureMask(api, "delete-heal-triple-base", edge, handle);
    for (int i = 0; i < 3; ++i) {
        uint32_t edited = 0;
        char label[40];
        require(api.deleteArrow(handle, &edited, records[i].id) == 0 && edited && edited != handle,
                "delete one of three overlapping Heal arrows");
        snprintf(label, sizeof(label), "delete-heal-triple-%d", i);
        captureMask(api, label, edge, edited);
        require(api.freeMask(edited) == 0, "release three-arrow edit");
    }
    require(api.freeMask(handle) == 0, "release three-arrow control");
}

static void captureCloneEdits(BitmapAPI api, const char *path, const unsigned char *seed, ICImageFile *file,
                              uint32_t handle, int edge, unsigned char *frames, size_t frameBytes) {
    Arrow records[2] = {0};
    uint32_t count = 0;
    require(api.getArrow(handle, 2, records, &count) == 0 && count == 2, "two Clone arrows before edits");
    uint32_t moved[2] = {0};
    const Point movedSource = {202, 144};
    for (uint32_t mode = 0; mode < 2; ++mode) {
        require(api.placeArrow(handle, &moved[mode], records[1].id, movedSource, records[1].destination, mode) == 0 &&
                moved[mode] && moved[mode] != handle, "move weighted Clone source only");
        require(renderFixture(api, path, seed, edge, moved[mode], 1, frames + mode * frameBytes) == 0,
                "render moved Clone source");
    }
    require(moved[0] != moved[1], "independent release and preview clones");
    captureMask(api, "clone-source-commit", edge, moved[0]);
    captureMask(api, "clone-source-preview", edge, moved[1]);
    const Point points[] = {{145, 140}, {168, 145}, {177, 145}, {180, 145}, {183, 145}, {184, 156}, {192, 151}};
    printf("{\"case\":\"clone-source-move\",\"edge\":%d,\"samples\":[", edge);
    for (size_t i = 0; i < sizeof(points) / sizeof(points[0]); ++i) {
        const int x = (int)points[i].x, y = (int)points[i].y;
        const size_t offset = (y * dngWidth + x) * 4;
        const unsigned char *base = frames + 3 * frameBytes + offset;
        const unsigned char *release = frames + offset, *preview = frames + frameBytes + offset;
        printf("%s[%d,%d,\"%02x%02x%02x%02x\",\"%02x%02x%02x%02x\",\"%02x%02x%02x%02x\"]",
               i ? "," : "", x, y, base[0], base[1], base[2], base[3],
               release[0], release[1], release[2], release[3], preview[0], preview[1], preview[2], preview[3]);
    }
    puts("]}");
    releaseHandles(api, moved, 2);
    for (int i = 0; i < 2; ++i) {
        uint32_t edited = 0;
        require(api.deleteArrow(handle, &edited, records[i].id) == 0 && edited && edited != handle,
                "delete weighted Clone arrow");
        captureMask(api, i == 0 ? "clone-delete-first" : "clone-delete-second", edge, edited);
        require(api.updateCover(edited, file) == 0, "update remaining Clone after deletion");
        captureMask(api, i == 0 ? "clone-delete-first-updated" : "clone-delete-second-updated", edge, edited);
        require(api.freeMask(edited) == 0, "release Clone deletion");
    }
    const float extendBrush[4] = {9, 50, 67, 100};
    depositExplicitDab(api, handle, records[0].id, edge, 103, (Point){178, 149}, extendBrush);
    require(api.updateCover(handle, file) == 0, "update Clone weights after extending first arrow");
    captureMask(api, "clone-extended", edge, handle);

    ICBitmap *empty = api.createBitmap(bitmapWidth, bitmapHeight, gray8);
    require(empty != NULL, "fresh Clone bitmap");
    int32_t stride = 0;
    unsigned char *pixels = bitmapPixels(api, empty, gray8, 1, &stride);
    for (int y = 0; y < bitmapHeight; ++y) memset(pixels + y * stride, 0, bitmapWidth);
    uint32_t fresh[3] = {0};
    int32_t id = 0;
    require(api.createMask(empty, &fresh[0]) == 0 && fresh[0], "fresh Clone drawing");
    api.releaseBitmap(empty);
    require(api.setCover(fresh[0], &fresh[1], 1) == 0 && fresh[1] && fresh[1] != fresh[0] &&
            api.setMaskData(fresh[1], 0, 36, "99999999-9999-4999-8999-999999999999") == 0, "typed Clone layer");
    captureMask(api, "clone-fresh", edge, fresh[1]);
    const Point firstDestination = {160, 144};
    require(api.insertArrow(fresh[1], &fresh[2], 1, (Point){32, 112}, firstDestination, &id) == 0 &&
            fresh[2] && fresh[2] != fresh[1] && id > 0, "create first Clone Vec");
    const float firstBrush[4] = {22, 25, 100, 100};
    depositExplicitDab(api, fresh[2], id, edge, 103, firstDestination, firstBrush);
    require(api.updateCover(fresh[2], file) == 0, "update first painted Clone");
    captureMask(api, "clone-first-painted", edge, fresh[2]);
    releaseHandles(api, fresh, 3);
}

static void runZonedCloneDNG(BitmapAPI api, const char *path, const unsigned char *seed, int edge,
                             int overlaps, int edits, int destinationMoves) {
    const Point source = {32, 112}, destination = {160, 144};
    const Point secondSource = {250, 46};
    const Point secondDestination = overlaps ? (Point){184, 156} : (Point){276, 144};
    const char *stem = overlaps ? "overlapping-clone" : "disjoint-clone";
    const size_t frameBytes = dngWidth * dngHeight * 4;
    uint32_t handles[2] = {createRepairMaskWithCoverage(api, NULL, source, destination, 32, 1), 0};
    unsigned char *frames = malloc(frameBytes * 4);
    require(frames && renderFixture(api, path, seed, edge, 0, 0, frames) == 0 &&
            renderFixture(api, path, seed, edge, handles[0], 1, frames + frameBytes) == 0,
            "unmasked and single unzoned Clone");
    ICImageFile *file = api.createSource(path, NULL);
    require(file && api.setMaskData(handles[0], 0, 36, "88888888-8888-4888-8888-888888888888") == 0 &&
            api.updateCover(handles[0], file) == 0, "update single Clone");
    if (!overlaps) captureMask(api, "single-clone-updated", edge, handles[0]);
    require(renderFixture(api, path, seed, edge, handles[0], 1, frames + frameBytes * 2) == 0,
            "single Clone after CoverUpdate");
    require(memcmp(frames + frameBytes, frames + frameBytes * 2, frameBytes) == 0,
            "CoverUpdate left the single Clone output identical");
    int32_t id = 0;
    require(api.insertArrow(handles[0], &handles[1], 1, secondSource, secondDestination, &id) == 0 &&
            handles[1] && handles[1] != handles[0] && id > 0, "insert second Clone");
    const float brush[4] = {22, 25, 100, 100};
    depositExplicitDab(api, handles[1], id, edge, 103, secondDestination, brush);
    int32_t center = 0;
    require(api.sampleMask(handles[1], (int32_t)secondDestination.x, (int32_t)secondDestination.y, &center) == 0 &&
            center == 255 &&
            api.updateCover(handles[1], file) == 0, "paint dedicated Clone mode 103");
    captureMask(api, stem, edge, handles[1]);
    if (destinationMoves) {
        runHealDestinationMoveDNG(api, path, seed, edge, "clone", file, handles[1], id,
                                  secondSource, secondDestination);
        free(frames);
        api.releaseSource(file);
        releaseHandles(api, handles, 2);
        return;
    }
    require(renderFixture(api, path, seed, edge, handles[1], 1, frames + frameBytes * 3) == 0,
            "render weighted Clone");
    const Point samples[] = {{15, 15}, {128, 112}, {128, 144}, {145, 140}, {177, 145},
                             {180, 145}, {183, 145}, {192, 151}, secondDestination, {255, 144}, {256, 144}};
    printf("{\"case\":\"%s\",\"edge\":%d,\"samples\":[", stem, edge);
    for (size_t i = 0; i < sizeof(samples) / sizeof(samples[0]); ++i) {
        const int px = (int)samples[i].x, py = (int)samples[i].y;
        int32_t gray = -1;
        require(api.sampleMask(handles[1], px, py, &gray) == 0 && gray >= 0 && gray <= 255, "Clone sample");
        printf("%s[%d,%d,%d", i ? "," : "", px, py, gray);
        for (int j = 0; j < 4; ++j) {
            const unsigned char *p = frames + j * frameBytes + (py * dngWidth + px) * 4;
            printf(",\"%02x%02x%02x%02x\"", p[0], p[1], p[2], p[3]);
        }
        putchar(']');
    }
    puts("]}");
    if (edits && overlaps) captureCloneEdits(api, path, seed, file, handles[1], edge, frames, frameBytes);
    api.releaseSource(file);
    releaseHandles(api, handles, 2);
}

static void runMultiHealDNG(BitmapAPI api, const char *path, const unsigned char *seed, int edge,
                           int overlaps, int previewOnly, int deletionOnly, int destinationMoveOnly) {
    const Point source = {32, 112}, destination = {160, 144};
    const Point secondSource = {250, 46};
    const Point secondDestination = overlaps ? (Point){184, 156} : (Point){276, 144};
    const char *stem = overlaps ? "overlapping-heal" : "disjoint-heal";
    uint32_t handles[3] = {createRepairMaskWithCoverage(api, NULL, source, destination, 32, 2), 0, 0};
    unsigned char *frame = malloc(dngWidth * dngHeight * 4);
    require(frame && renderFixture(api, path, seed, edge, handles[0], 1, frame) == 0, "first native render");
    ICImageFile *file = api.createSource(path, NULL);
    require(file && api.updateCover(handles[0], file) == 0, "first zone analysis");
    int32_t arrowID = 0;
    require(api.insertArrow(handles[0], &handles[1], 2, secondSource, secondDestination, &arrowID) == 0 &&
            handles[1] && handles[1] != handles[0] && arrowID > 0, "insert second Heal arrow");
    require(api.placeArrow(handles[1], &handles[2], arrowID, secondSource, secondDestination, 0) == 0 &&
            handles[2] && handles[2] != handles[1] && handles[2] != handles[0], "place second Heal arrow");
    const uint32_t handle = handles[2];
    require(api.setMaskData(handle, 0, 36, "55555555-5555-4555-8555-555555555555") == 0, "multi-Heal UUID");
    Guard parameters = guarded(8, edge);
    integer(parameters.data, 0, 0);
    integer(parameters.data, 4, arrowID);
    protect(&parameters, 0);
    const int32_t x = (int32_t)secondDestination.x, y = (int32_t)secondDestination.y, time = 100;
    const float brush[4] = {22, 25, 100, 100};
    int32_t redraw = 0, center = 0;
    require(api.beginPath(handle, 102, NULL, parameters.data, NULL, 0) == 0, "begin second Heal stroke");
    require(api.drawPath(handle, 3, 1, brush, &x, &y, &time, &redraw) == 0, "deposit second Heal stroke");
    require(api.endPath(handle) == 0 && redraw, "end second Heal stroke");
    release(&parameters);
    require(api.sampleMask(handle, x, y, &center) == 0 && center == 255, "multi-Heal drawing center");
    uint32_t count = 0;
    Arrow records[2] = {0};
    require(api.getArrow(handle, 2, records, &count) == 0 && count == 2 && records[1].id == arrowID,
            "both Heal vectors after the stroke");
    require(api.updateCover(handle, file) == 0, "analyse both Heal vectors");
    if (previewOnly || deletionOnly || destinationMoveOnly) {
        if (deletionOnly) {
            captureMask(api, stem, edge, handle);
            captureHealDeletes(api, file, handle, records, edge, overlaps);
            if (overlaps) captureTripleHealDeletes(api, file, handle, edge);
        } else if (destinationMoveOnly) {
            runHealDestinationMoveDNG(api, path, seed, edge, "heal", file, handle, arrowID,
                                      secondSource, secondDestination);
        } else runHealPreviewDNG(api, path, seed, edge, file, handle, arrowID, secondDestination);
        free(frame);
        api.releaseSource(file);
        releaseHandles(api, handles, 3);
        return;
    }
    captureMask(api, stem, edge, handle);
    require(renderFixture(api, path, seed, edge, handle, 1, frame) == 0, "two-arrow native render");
    unsigned char *control = malloc(dngWidth * dngHeight * 4);
    require(control && renderFixture(api, path, seed, edge, 0, 0, control) == 0, "unmasked native control");
    const Point samples[] = {{145, 140}, {177, 145}, {192, 151}, secondDestination, {255, 144}, {256, 144}};
    printf("{\"case\":\"%s\",\"edge\":%d,\"firstOptions\":%u,\"secondOptions\":%u,\"samples\":[",
           stem, edge, records[0].options, records[1].options);
    for (size_t i = 0; i < sizeof(samples) / sizeof(samples[0]); ++i) {
        const int px = (int)samples[i].x, py = (int)samples[i].y;
        const unsigned char *argb = frame + (py * dngWidth + px) * 4;
        const unsigned char *before = control + (py * dngWidth + px) * 4;
        int32_t gray = -1;
        require(api.sampleMask(handle, px, py, &gray) == 0 && gray >= 0 && gray <= 255, "multi-Heal sample");
        printf("%s[%d,%d,\"%02x%02x%02x%02x\",\"%02x%02x%02x%02x\",%d]", i ? "," : "", px, py,
               before[0], before[1], before[2], before[3], argb[0], argb[1], argb[2], argb[3], gray);
    }
    printf("]}\n");
    if (overlaps) {
        uint64_t length = 0;
        void *bytes = NULL;
        uint32_t reopened = 0;
        require(api.saveMask(&length, &bytes, handle, 0) == 0 && bytes && length && length < 131072 &&
                api.loadMask(length, bytes, &reopened, 0) == 0 && reopened && reopened != handle &&
                api.freeSavedMask(bytes) == 0, "bare multi-Heal reload");
        captureMask(api, "reopened-overlapping-heal", edge, reopened);
        require(api.freeMask(reopened) == 0, "release reloaded multi-Heal mask");
        const Point movedSource = {238, 46};
        for (uint32_t mode = 0; mode <= 1; ++mode) {
            uint32_t moved = 0;
            require(api.placeArrow(handle, &moved, arrowID, movedSource, secondDestination, mode) == 0 &&
                    moved && moved != handle, "move second source with saved zones");
            captureMask(api, mode == 0 ? "moved-overlapping-heal" : "preview-overlapping-heal", edge, moved);
            require(api.freeMask(moved) == 0, "release moved multi-Heal mask");
        }
    }
    free(control);
    free(frame);
    api.releaseSource(file);
    releaseHandles(api, handles, 3);
}

static void runHealGainDNG(BitmapAPI api, const char *path, const unsigned char *seed, int edge, int archives) {
    const Point source = {32, 112}, destination = {160, 144};
    const uint32_t handle = createRepairMaskWithCoverage(api, NULL, source, destination, 32, 2);
    if (archives) require(api.setMaskData(handle, 0, 36, "33333333-3333-4333-8333-333333333333") == 0,
                          "bind gain fixture UUID");
    const size_t frameBytes = dngWidth * dngHeight * 4;
    unsigned char *before = malloc(frameBytes), *after = malloc(frameBytes), *reopenedPixels = malloc(frameBytes);
    require(before && after && reopenedPixels, "Heal gain frame allocations");
    require(renderFixture(api, path, seed, edge, handle, 1, before) == 0, "unanalysed Heal render");
    ICImageFile *file = api.createSource(path, NULL);
#ifdef CAPTURE_COVER_RGB16
    require(file && !captureCoverRGB16((void *)api.updateCover, file, dngWidth, dngHeight, edge),
            "native highres cover RGB16");
#endif
    require(file && api.updateCover(handle, file) == 0, "textured Heal analysis");
    require(renderFixture(api, path, seed, edge, handle, 1, after) == 0, "analysed Heal render");

    void *saved = NULL, *resaved = NULL;
    uint64_t bytes = 0, resavedBytes = 0;
    uint32_t reopened = 0;
    require(api.saveMask(&bytes, &saved, handle, 0) == 0 && saved && bytes && bytes < 65536, "bounded gain save");
    const unsigned char *gain = fixtureGainData(saved, (size_t)bytes);
    require(gain != NULL, "textured Heal did not save a gain grid");
    require(api.loadMask(bytes, saved, &reopened, 0) == 0 && reopened && reopened != handle, "gain reload");
    require(renderFixture(api, path, seed, edge, reopened, 1, reopenedPixels) == 0, "reopened Heal render");
    require(api.saveMask(&resavedBytes, &resaved, reopened, 0) == 0 && resaved && resavedBytes &&
            resavedBytes < 65536 && !fixtureGainData(resaved, (size_t)resavedBytes),
            "bare reload unexpectedly republished the gain grid");
    int changed = 0, reopenedChanged = 0;
    for (int y = 112; y < 176; ++y) for (int x = 128; x < 192; ++x) {
        const int o = (y * dngWidth + x) * 4;
        changed += memcmp(before + o, after + o, 4) != 0;
        reopenedChanged += memcmp(after + o, reopenedPixels + o, 4) != 0;
    }
    require(changed == 4096 && reopenedChanged == 4096, "textured Heal was not corrected before reload");
    const int pixel = (140 * dngWidth + 156) * 4;
    const unsigned char *samples[] = {before + pixel, after + pixel, reopenedPixels + pixel};
    printf("{\"case\":\"heal-gain-dng\",\"edge\":%d,\"analysisChanged\":%d,\"reopenedChanged\":%d,"
           "\"saveBytes\":%llu,\"resaveBytes\":%llu,\"samplePoint\":[156,140],\"sampleARGB\":[",
           edge, changed, reopenedChanged, (unsigned long long)bytes, (unsigned long long)resavedBytes);
    for (size_t i = 0; i < sizeof(samples) / sizeof(samples[0]); ++i)
        printf("%s\"%02x%02x%02x%02x\"", i ? "," : "", (unsigned)samples[i][0],
               (unsigned)samples[i][1], (unsigned)samples[i][2], (unsigned)samples[i][3]);
    printf("],\"gainData\":\"");
    for (size_t i = 0; i < healGainBytes; ++i) printf("%02x", (unsigned)gain[i]);
    printf("\"}\n");
    if (archives) {
        captureArchive("analysed-heal", edge, saved, (size_t)bytes);
        captureArchive("reopened-heal", edge, resaved, (size_t)resavedBytes);
        uint32_t count = 0, moved = 0;
        Arrow arrow = {0};
        require(api.getArrow(handle, 1, &arrow, &count) == 0 && count == 1 && arrow.id > 0, "fixture arrow ID");
        const Point newSource = {37, 112};
        require(api.placeArrow(handle, &moved, arrow.id, newSource, destination, 0) == 0 && moved && moved != handle,
                "move analysed arrow");
        captureMask(api, "moved-heal", edge, moved);
        require(api.freeMask(moved) == 0, "release moved repair");
        uint32_t preview = 0;
        require(api.placeArrow(handle, &preview, arrow.id, newSource, destination, 1) == 0 && preview && preview != handle,
                "preview analysed arrow source");
        captureMask(api, "preview-heal", edge, preview);
        require(api.freeMask(preview) == 0, "release preview repair");

        const Point source2 = {56, 70}, destination2 = {211, 92};
        const uint32_t second = createRepairMaskWithCoverage(api, NULL, source2, destination2, 7, 2);
        require(api.setMaskData(second, 0, 36, "44444444-4444-4444-8444-444444444444") == 0 &&
                api.updateCover(second, file) == 0, "second bound Cover");
        require(api.setNextMask(handle, second) == 0, "link distinct zone roots");
        captureMask(api, "paired-heal", edge, handle);
        require(api.setNextMask(handle, 0) == 0 && api.freeMask(second) == 0, "release linked repair");
    }
    require(api.freeSavedMask(resaved) == 0 && api.freeSavedMask(saved) == 0, "gain save release");
    require(api.freeMask(reopened) == 0 && api.freeMask(handle) == 0, "gain handles release");
    api.releaseSource(file);
    free(reopenedPixels);
    free(after);
    free(before);
}

static void loadBitmapConfig(BitmapAPI api, const char *imagecore) {
    const char coreSuffix[] = "/ImageCore.framework/Versions/A/ImageCore";
    const char resources[] = "/ImageProcessing.framework/Versions/A/Resources/";
    size_t length = strlen(imagecore);
    require(length > sizeof(coreSuffix) - 1, "expected bundled ImageCore path");
    size_t prefix = length - (sizeof(coreSuffix) - 1);
    require(!strcmp(imagecore + prefix, coreSuffix), "expected bundled ImageCore path");
    char directory[4096];
    require(prefix + sizeof(resources) <= sizeof(directory), "resource directory too long");
    memcpy(directory, imagecore, prefix);
    memcpy(directory + prefix, resources, sizeof(resources));
    int32_t status = api.loadConfig(directory);
    fprintf(stderr, "bitmap-control: LoadConfigFile status=%d\n", status);
    require(status == 0, "IC_LoadConfigFile failed");
}

static void isolate(int watchdogSeconds) {
    struct rlimit core = {0, 0}, cpu = {30, 30};
    require(!setrlimit(RLIMIT_CORE, &core) && !setrlimit(RLIMIT_CPU, &cpu), "resource limits");
    alarm(watchdogSeconds);
    char dir[] = "/private/tmp/capture-geometry-run.XXXXXX";
    require(mkdtemp(dir) && !chdir(dir), "synthetic working directory");
    require(!setenv("HOME", dir, 1) && !setenv("CFFIXED_USER_HOME", dir, 1) &&
            !setenv("TMPDIR", dir, 1) && !setenv("XDG_CACHE_HOME", dir, 1), "isolated home");
    fprintf(stderr, "Synthetic runtime directory: %s\n", dir);
}

int main(int argc, char **argv) {
    const int limitCrop = argc == 3 && !strcmp(argv[2], "crop-limit");
    const int withClone = argc == 3 && !strcmp(argv[2], "clone-bitmap");
    const int healDNG = argc == 3 && !strcmp(argv[2], "heal-bitmap-dng");
    const int healAutoBigDNG = argc == 3 && !strcmp(argv[2], "heal-auto-source-big-dng");
    const int healAutoErasedDNG = argc == 3 && !strcmp(argv[2], "heal-auto-erased-dng");
    const int healAutoErasedReloadDNG = argc == 3 && !strcmp(argv[2], "heal-auto-erased-reload-dng");
    const int healAutoMultiDabDNG = argc == 3 && !strcmp(argv[2], "heal-auto-multi-dab-dng");
    const int autoMaskDNG = argc == 3 && !strcmp(argv[2], "auto-mask-dng");
    const int autoMaskLawDNG = argc == 3 && !strcmp(argv[2], "auto-mask-law-dng");
    const int healAutoHugeDNG = argc == 3 && !strcmp(argv[2], "heal-auto-source-huge-dng");
    const int healAutoGiantDNG = argc == 3 && !strcmp(argv[2], "heal-auto-source-giant-dng");
    const int healAutoOddDNG = argc == 3 && !strcmp(argv[2], "heal-auto-source-odd-dng");
    const int healAutoCropDNG = argc == 3 && !strcmp(argv[2], "heal-auto-source-crop-dng");
    const int compoundBrushDNG = argc == 3 && !strcmp(argv[2], "compound-brush-dng");
    const int compoundBrushReversedDNG =
        argc == 3 && !strcmp(argv[2], "compound-brush-reversed-dng");
    const int compoundBrushRecomposeDNG =
        argc == 3 && !strcmp(argv[2], "compound-brush-recompose-dng");
    const int compoundAutoMaskDNG =
        argc == 3 && !strcmp(argv[2], "compound-automask-dng");
    const int compoundAutoMaskSourceDNG =
        argc == 3 && !strcmp(argv[2], "compound-automask-source-dng");
    const int compoundCombineDNG =
        argc == 3 && !strcmp(argv[2], "compound-combine-dng");
    const int coverDeposit = argc == 3 && !strcmp(argv[2], "cover-deposit");
    const int lumaDeposit = argc == 4 && !strcmp(argv[2], "luma-deposit");
    const int compoundBrushLuma = argc == 4 && !strcmp(argv[2], "compound-brush-luma");
    const int healAutoBoxSweep = argc == 3 && !strcmp(argv[2], "heal-auto-source-box-sweep");
    const int healInpaintShapes = argc == 3 && !strcmp(argv[2], "heal-inpaint-shapes");
    const int healAutoDNG = healInpaintShapes ||
                           (argc == 3 && (!strcmp(argv[2], "heal-auto-source-dng") ||
                                          !strcmp(argv[2], "heal-auto-source-textured-dng"))) ||
                           healAutoBigDNG || healAutoHugeDNG || healAutoGiantDNG ||
                           healAutoOddDNG || healAutoCropDNG ||
                           healAutoBoxSweep || healAutoErasedDNG || healAutoErasedReloadDNG ||
                           healAutoMultiDabDNG || autoMaskDNG || autoMaskLawDNG || compoundAutoMaskDNG ||
                           compoundAutoMaskSourceDNG || compoundCombineDNG;
    const int healAutoTextured = healAutoDNG && !strcmp(argv[2], "heal-auto-source-textured-dng");
    const int multiLayerDNG = argc == 3 && !strcmp(argv[2], "multi-layer-dng");
    const int repairDiagonal = (healDNG || (healAutoDNG && !healAutoTextured) || multiLayerDNG) ||
                               (argc == 3 && !strcmp(argv[2], "clone-bitmap-dng-diagonal"));
    const int healProfileDNG = argc == 3 && !strcmp(argv[2], "heal-gain-profile-dng");
    const int healArchivesDNG = argc == 3 && !strcmp(argv[2], "heal-cover-archive-dng");
    const int healPreviewDNG = argc == 3 && !strcmp(argv[2], "heal-preview-dng");
    const int healDestinationMoveDNG = argc == 3 && !strcmp(argv[2], "heal-destination-move-dng");
    const int cloneEditsDNG = argc == 3 && !strcmp(argv[2], "zoned-clone-edits-dng");
    const int cloneDestinationMoveDNG = argc == 3 && !strcmp(argv[2], "clone-destination-move-dng");
    const int zonedCloneDNG = cloneEditsDNG || cloneDestinationMoveDNG
                             || (argc == 3 && !strcmp(argv[2], "zoned-clone-dng"));
    const int healDeleteDNG = argc == 3 && !strcmp(argv[2], "heal-delete-dng");
    const int repairEraseDNG = argc == 3 && !strcmp(argv[2], "repair-erase-dng");
    const int healStrokeZonesDNG = argc == 3 && !strcmp(argv[2], "heal-stroke-zones-dng");
    const int mixedVecDNG = argc == 3 && !strcmp(argv[2], "mixed-vec-dng");
    const int multiHealDNG = mixedVecDNG || healPreviewDNG || healDeleteDNG || healStrokeZonesDNG || zonedCloneDNG ||
                             healDestinationMoveDNG || repairEraseDNG ||
                             (argc == 3 && !strcmp(argv[2], "multi-heal-dng"));
    const int healGainDNG = healProfileDNG || healArchivesDNG || multiHealDNG ||
                            healAutoTextured || (argc == 3 && !strcmp(argv[2], "heal-gain-dng"));
    const int segmentationDNG = argc == 3 && !strcmp(argv[2], "segmentation-subject-dng");
    const int withRepairDNG = healGainDNG || multiLayerDNG || repairDiagonal || segmentationDNG ||
                              (argc == 3 && !strcmp(argv[2], "clone-bitmap-dng"));
    const int brushSweep = argc == 3 && !strcmp(argv[2], "cover-brush-sweep");
    const int brushBlend = argc == 3 && !strcmp(argv[2], "cover-brush-blend");
    const int cloneBrushPath = argc == 3 && !strcmp(argv[2], "cover-brush-path-clone");
    const int brushPath = cloneBrushPath || (argc == 3 && !strcmp(argv[2], "cover-brush-path"));
    const int brushAirbrush = argc == 3 && !strcmp(argv[2], "cover-brush-airbrush");
    const int brushControl = brushSweep || brushBlend || brushPath || brushAirbrush ||
                              (argc == 3 && !strcmp(argv[2], "cover-brush"));
    const int pixelAxes = argc == 3 && !strcmp(argv[2], "pixel-axes");
    const int cameraAxesDNG = argc == 3 && !strcmp(argv[2], "camera-axes-dng");
    const int bitmapControl = withClone || withRepairDNG || cameraAxesDNG || segmentationDNG ||
                              coverDeposit || lumaDeposit || compoundBrushLuma ||
                              (argc == 3 && !strcmp(argv[2], "bitmap-control"));
    if ((argc != 2 && !limitCrop && !bitmapControl && !brushControl && !pixelAxes && !segmentationDNG &&
         !compoundBrushDNG && !compoundBrushReversedDNG && !compoundBrushRecomposeDNG
         && !compoundAutoMaskDNG && !compoundAutoMaskSourceDNG && !compoundCombineDNG
         && !coverDeposit) ||
         argv[1][0] != '/') {
        fprintf(stderr, "Usage: geometry /absolute/path/to/original/ImageCore "
                        "[crop-limit|pixel-axes|camera-axes-dng|bitmap-control|clone-bitmap|clone-bitmap-dng|clone-bitmap-dng-diagonal|heal-bitmap-dng|"
                        "heal-gain-dng|heal-gain-profile-dng|heal-cover-archive-dng|multi-heal-dng|heal-preview-dng|"
                        "heal-destination-move-dng|clone-destination-move-dng|repair-erase-dng|"
                        "heal-stroke-zones-dng|heal-delete-dng|zoned-clone-dng|zoned-clone-edits-dng|multi-layer-dng|mixed-vec-dng|"
                        "heal-auto-source-dng|heal-auto-source-big-dng|heal-auto-source-huge-dng|heal-auto-source-giant-dng|heal-auto-source-box-sweep|heal-auto-erased-dng|heal-auto-erased-reload-dng|heal-auto-multi-dab-dng|auto-mask-dng|auto-mask-law-dng|heal-inpaint-shapes|compound-brush-dng|compound-brush-reversed-dng|"
                        "compound-brush-recompose-dng|compound-automask-dng|compound-automask-source-dng|"
                        "compound-combine-dng|cover-deposit|luma-deposit|compound-brush-luma|cover-brush|cover-brush-sweep|"
                        "cover-brush-blend|cover-brush-path|cover-brush-path-clone|cover-brush-airbrush|"
                        "segmentation-subject-dng]\n");
        return 2;
    }
    // The box sweep and the giant brush are observed under LLDB, whose
    // search-entry dumps of the full RGB16/Gray8 buffers slow the cases well
    // past the plain budget.
    isolate((healAutoBoxSweep || healAutoGiantDNG || healAutoOddDNG || healAutoCropDNG ||
             healInpaintShapes || segmentationDNG) ? 900 : 60);
    API api = load(argv[1], limitCrop, bitmapControl,
                   brushControl || multiHealDNG || healAutoDNG || compoundBrushDNG ||
                   compoundBrushReversedDNG || compoundBrushRecomposeDNG || compoundAutoMaskDNG ||
                   compoundAutoMaskSourceDNG || compoundBrushLuma, segmentationDNG);
    require(!api.init(), "IC_StaticInit failed; do not bypass or fabricate state");
    char fixture[4096] = {0};
    if (bitmapControl) {
        loadBitmapConfig(api.bitmap, argv[1]);
        if (cameraAxesDNG) {
            // runCameraAxesDNG writes and removes its own fixtures.
        } else {
            int length = snprintf(fixture, sizeof(fixture), "%s/clone-fixture.%s", getenv("HOME"),
                                  withRepairDNG ? "dng" : "tif");
            require(length > 0 && (size_t)length < sizeof(fixture), "synthetic bitmap path");
            if (withRepairDNG) {
                bitmapWidth = dngWidth; bitmapHeight = dngHeight;
                if (segmentationDNG) {
                    // The segmentation engine refuses images under the
                    // 1000-pixel proxy on both axes, so its fixture is the
                    // 1280x960 variant.
                    static const CameraAxes segAxes = {0, 0, segHeight, segWidth, 0, 0,
                                                       segWidth, segHeight};
                    writeFixtureDNGEx(fixture, 0, 0, 0, &segAxes, segWidth, segHeight);
                    bitmapWidth = segWidth; bitmapHeight = segHeight;
                } else
                if (healAutoOddDNG || healAutoCropDNG) {
                    // A DefaultCropSize crop (the decode grid, measured in
                    // the camera-axes arc) rescales the auto-source search's
                    // buffers. The odd variant (319x251) makes the RGB16
                    // layer odd on both axes, so every pyramid halving
                    // clamps its out-of-bounds tap to the edge; the crop
                    // variant (288x232, even) is the control that isolates
                    // the crop itself from the oddness.
                    static const CameraAxes oddCrop = {0, 0, 256, 320, 0, 0, 319, 251};
                    static const CameraAxes evenCrop = {0, 0, 256, 320, 16, 12, 288, 232};
                    writeFixtureDNGEx(fixture, repairDiagonal, healGainDNG, healProfileDNG,
                                      healAutoOddDNG ? &oddCrop : &evenCrop, dngWidth, dngHeight);
                } else writeFixtureDNG(fixture, repairDiagonal, healGainDNG, healProfileDNG);
            } else writeFixtureTIFF(fixture);
        }
    }
    unsigned char *seed = malloc(SETTINGS_SIZE), *second = malloc(SETTINGS_SIZE);
    require(seed && second, "default snapshots");
    defaults(api, seed, 0); defaults(api, second, 1);
    require(!memcmp(seed, second, SETTINGS_SIZE), "initializer not byte-deterministic");
    printf("{\"uuid\":\"DFACE8CC-189A-3559-BF5B-A7A652FFCBBB\","
           "\"settingsSize\":%d,\"settingsAlignment\":8,\"defaultPoisonComparison\":true}\n", SETTINGS_SIZE);
    for (int edge = 0; edge < 2; ++edge) {
        if (brushSweep) {
            for (size_t i = 0; i < sizeof(brushCases) / sizeof(brushCases[0]); ++i)
                runCoverBrush(api.bitmap, edge, &brushCases[i], 1, 0, NULL, 102);
        } else if (brushBlend) {
            for (size_t i = 0; i < sizeof(blendCases) / sizeof(blendCases[0]); ++i)
                runCoverBrush(api.bitmap, edge, &blendCases[i], 1, 1, NULL, 102);
        } else if (brushPath) {
            for (size_t i = 0; i < sizeof(pathCases) / sizeof(pathCases[0]); ++i)
                runCoverBrush(api.bitmap, edge, &pathCases[i].capture, 1, 0, &pathCases[i], cloneBrushPath ? 103 : 102);
        } else if (brushAirbrush) {
            for (size_t i = 0; i < sizeof(airbrushCases) / sizeof(airbrushCases[0]); ++i)
                runCoverBrush(api.bitmap, edge, &airbrushCases[i].capture, 1, 0, &airbrushCases[i], 102);
        } else if (brushControl) runCoverBrush(api.bitmap, edge, &baseBrush, 0, 0, NULL, 102);
        else if (segmentationDNG) { if (edge == 0) runSegmentationDNG(api.bitmap, api.seg, fixture, seed, edge); }
        else if (healAutoBoxSweep) runHealAutoBoxSweep(api.bitmap, fixture, edge);
        else if (healInpaintShapes) runHealInpaintShapes(api.bitmap, fixture, edge);
        else if (healAutoErasedDNG) runHealAutoErasedDNG(api.bitmap, fixture, edge);
        else if (healAutoErasedReloadDNG) runHealAutoErasedReloadDNG(api.bitmap, fixture, edge);
        else if (healAutoMultiDabDNG) runHealAutoMultiDabDNG(api.bitmap, fixture, edge);
        else if (autoMaskDNG) runAutoMaskDNG(api.bitmap, fixture, seed, edge);
        else if (autoMaskLawDNG) runAutoMaskLawDNG(api.bitmap, fixture, seed, edge);
        else if (compoundBrushDNG)
            runCompoundBrushDNG(api.bitmap, compound, sizeof compound, seed, edge);
        else if (compoundBrushReversedDNG)
            runCompoundBrushDNG(api.bitmap, compoundReversed, sizeof compoundReversed,
                                seed, edge);
        else if (compoundBrushRecomposeDNG)
            runCompoundBrushRecomposeDNG(api.bitmap, compound, sizeof compound, seed, edge);
        else if (compoundAutoMaskDNG)
            runCompoundAutoMaskDNG(api.bitmap, fixture, seed, edge);
        else if (compoundAutoMaskSourceDNG)
            runCompoundAutoMaskSourceDNG(api.bitmap, fixture, seed, edge);
        else if (compoundCombineDNG) runCompoundCombineDNG(api.bitmap, edge);
        else if (coverDeposit) runCoverDeposit(api.bitmap, edge);
        else if (lumaDeposit) runLumaDeposit(api.bitmap, edge, argv[3]);
        else if (compoundBrushLuma) runCompoundBrushLuma(api.bitmap, edge, seed, argv[3]);
        else if (healAutoDNG) runHealAutoSourceDNG(api.bitmap, fixture, edge,
                                                  (healAutoOddDNG || healAutoCropDNG) ? 150.0f :
                                                  (healAutoBigDNG ? 26.0f :
                                                   (healAutoHugeDNG ? 70.0f :
                                                    (healAutoGiantDNG ? 150.0f : 7.0f))),
                                                  healAutoOddDNG ? "odd-" :
                                                  (healAutoCropDNG ? "crop-" : NULL));
        else if (multiLayerDNG) runMultiLayerDNG(api.bitmap, fixture, seed, edge);
        else if (mixedVecDNG) runMixedVecDNG(api.bitmap, fixture, seed, edge);
        else if (healStrokeZonesDNG) runHealStrokeZonesDNG(api.bitmap, fixture, seed, edge);
        else if (zonedCloneDNG) {
            runZonedCloneDNG(api.bitmap, fixture, seed, edge, 0, cloneEditsDNG, cloneDestinationMoveDNG);
            if (!cloneDestinationMoveDNG) runZonedCloneDNG(api.bitmap, fixture, seed, edge, 1, cloneEditsDNG, 0);
        } else if (repairEraseDNG) runRepairEraseDNG(api.bitmap, fixture, seed, edge);
        else if (multiHealDNG) {
            if (!healPreviewDNG && !healDestinationMoveDNG)
                runMultiHealDNG(api.bitmap, fixture, seed, edge, 0, 0, healDeleteDNG, 0);
            runMultiHealDNG(api.bitmap, fixture, seed, edge, 1, healPreviewDNG, healDeleteDNG,
                            healDestinationMoveDNG);
        } else if (healGainDNG) runHealGainDNG(api.bitmap, fixture, seed, edge, healArchivesDNG);
        else if (withRepairDNG) runRepairDNG(api.bitmap, fixture, seed, edge, repairDiagonal, healDNG);
        else if (cameraAxesDNG) runCameraAxesDNG(api.bitmap, getenv("HOME"), seed, edge);
        else if (bitmapControl) runBitmapControl(api.bitmap, fixture, seed, edge, withClone);
        else if (limitCrop) runCropLimits(api, seed, edge);
        else if (pixelAxes) runPixelAxes(api, seed, edge);
        else {
            mutation(api, seed, edge);
            for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); ++i)
                runCase(api, seed, &cases[i], edge);
        }
    }
#ifdef CAPTURE_COVER_RGB16
    if (bitmapControl && !healGainDNG && !cameraAxesDNG) require(unlink(fixture) == 0, "remove synthetic bitmap");
#else
    if (bitmapControl && !cameraAxesDNG) require(unlink(fixture) == 0, "remove synthetic bitmap");
#endif
    free(second); free(seed);
    require(!fflush(stdout) && !ferror(stdout), "coordinate output");
    return 0;
}
