// Isolated, synthetic-only oracle for the UUID-pinned public ImageCore POD ABI.
// See GEOMETRY_NOTES.md for original layout, initializer, and ownership proof.
#include <dlfcn.h>
#include <mach-o/loader.h>
#include <math.h>
#include <signal.h>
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
    SCALE_VIEW = 0x12ae4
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
typedef struct { InitFn init; DefaultsFn defaults; MapFn raw, canvas; SizeFn size; LimitFn limit; } API;

_Static_assert(sizeof(Point) == 8 && _Alignof(Point) == 4, "two-float HFA");
_Static_assert(sizeof(Box) == 16 && _Alignof(Box) == 4, "crop box POD");
_Static_assert(sizeof(int32_t) == 4 && sizeof(void *) == 8, "arm64 POD ABI");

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

static API load(const char *path, int limitCrop) {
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
        limitCrop ? (LimitFn)symbol(lib, base, "IC_LimitCropSize", 0x11d0b28) : NULL
    };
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

static void isolate(void) {
    struct rlimit core = {0, 0}, cpu = {30, 30};
    require(!setrlimit(RLIMIT_CORE, &core) && !setrlimit(RLIMIT_CPU, &cpu), "resource limits");
    alarm(60);
    char dir[] = "/private/tmp/capture-geometry-run.XXXXXX";
    require(mkdtemp(dir) && !chdir(dir), "synthetic working directory");
    require(!setenv("HOME", dir, 1) && !setenv("CFFIXED_USER_HOME", dir, 1) &&
            !setenv("TMPDIR", dir, 1) && !setenv("XDG_CACHE_HOME", dir, 1), "isolated home");
    fprintf(stderr, "Synthetic runtime directory: %s\n", dir);
}

int main(int argc, char **argv) {
    const int limitCrop = argc == 3 && !strcmp(argv[2], "crop-limit");
    if ((argc != 2 && !limitCrop) || argv[1][0] != '/') {
        fprintf(stderr, "Usage: geometry /absolute/path/to/original/ImageCore [crop-limit]\n");
        return 2;
    }
    isolate();
    API api = load(argv[1], limitCrop);
    require(!api.init(), "IC_StaticInit failed; do not bypass or fabricate state");
    unsigned char *seed = malloc(SETTINGS_SIZE), *second = malloc(SETTINGS_SIZE);
    require(seed && second, "default snapshots");
    defaults(api, seed, 0); defaults(api, second, 1);
    require(!memcmp(seed, second, SETTINGS_SIZE), "initializer not byte-deterministic");
    printf("{\"uuid\":\"DFACE8CC-189A-3559-BF5B-A7A652FFCBBB\","
           "\"settingsSize\":%d,\"settingsAlignment\":8,\"defaultPoisonComparison\":true}\n", SETTINGS_SIZE);
    for (int edge = 0; edge < 2; ++edge) {
        if (limitCrop) runCropLimits(api, seed, edge);
        else {
            mutation(api, seed, edge);
            for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); ++i)
                runCase(api, seed, &cases[i], edge);
        }
    }
    free(second); free(seed);
    require(!fflush(stdout) && !ferror(stdout), "coordinate output");
    return 0;
}
