// Test-only on arm64. Use the same public settings record as
// NativeMaskReference/geometry.c with a fixed pair of EOS R curves.
#include <dlfcn.h>
#include <mach-o/loader.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if !defined(__arm64__)
#error The settings layout was measured on arm64.
#endif

typedef struct { float x, y; } Point;
typedef int (*Map)(void *, int, int, Point, Point *);
typedef struct {
    int32_t enabled;
    float amount;
    int32_t count;
    Point knots[16];
    int32_t crop;
    float scale;
} Curve;
_Static_assert(sizeof(Curve) == 0x94, "geometric aberration record");

static int measured(const struct mach_header_64 *header) {
    const uint8_t expected[] = {223,172,232,204,24,154,53,89,191,91,167,166,82,255,203,187};
    if (header->magic != MH_MAGIC_64 || header->sizeofcmds > 1024 * 1024) return 0;
    const unsigned char *p = (const unsigned char *)(header + 1);
    size_t left = header->sizeofcmds;
    for (unsigned i = 0; i < header->ncmds && left >= sizeof(struct load_command); ++i) {
        const struct load_command *command = (const struct load_command *)p;
        if (command->cmdsize < sizeof(*command) || command->cmdsize > left) return 0;
        if (command->cmd == LC_UUID && command->cmdsize == sizeof(struct uuid_command))
            return !memcmp(((const struct uuid_command *)command)->uuid, expected, 16);
        left -= command->cmdsize;
        p += command->cmdsize;
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc != 2) return 1;
    void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!lib) { fprintf(stderr, "%s\n", dlerror()); return 2; }
    int (*init)(void) = dlsym(lib, "IC_StaticInit");
    int (*defaults)(void *) = dlsym(lib, "IC_GetDefaultProcessSettings");
    int (*size)(void *, int, int, Point *) = dlsym(lib, "IC_CanvasSize");
    int (*reset)(void *) = dlsym(lib, "IC_ResetCrop");
    Map raw = dlsym(lib, "IC_Raw2Canvas"), canvas = dlsym(lib, "IC_Canvas2Raw");
    Dl_info info = {0};
    if (!init || !defaults || !size || !reset || !raw || !canvas ||
        !dladdr((void *)init, &info) || !measured(info.dli_fbase) || init()) return 3;
    const Curve profiles[] = {
        {1, 0, 4, {{0,0}, {8191,-36.3f}, {14130,-163.3f}, {22157,-512.5f}}, -1, 100},
        {1, 0, 5, {{0,0}, {10181.84f,63.7f}, {17547.42f,290.32f}, {20255.36f,408.23f},
                    {22963.29f,508.75f}}, -1, 100}
    };
    const int32_t dimensions[] = {6720, 4480};
    const Point pitch = {5.36f, 5.36f};
    const float angles[] = {0, 90, -90, 180};
    for (int lens = 0; lens < 2; ++lens)
    for (int clip = 1; clip <= 2; ++clip)
    for (int angle = 0; angle < 4; ++angle)
    for (int pct = 0; pct <= 100; pct += 25) {
        _Alignas(16) unsigned char settings[0x12af0] = {0};
        if (defaults(settings)) return 4;
        Curve curve = profiles[lens];
        curve.amount = pct;
        memcpy(settings + 0xebb4, dimensions, sizeof(dimensions));
        memcpy(settings + 0xebbc, &pitch, sizeof(pitch));
        memcpy(settings + 0xebc4, &angles[angle], sizeof(float));
        memcpy(settings + 0xebf4, &clip, sizeof(clip));
        memcpy(settings + 0x10140, &curve, sizeof(curve));
        Point s, crop;
        if (size(settings, 0, 0, &s) || reset(settings)) return 5;
        memcpy(&crop, settings + 0x12ad8, sizeof(crop));
        printf("case %d %d %.9g %d %.9g %.9g %.9g %.9g\n", clip, lens, angles[angle], pct, s.x, s.y, crop.x, crop.y);
        for (int j = 0; j <= 24; ++j)
        for (int i = 0; i <= 36; ++i) {
            Point p = {i * 6720 / 36.f, j * 4480 / 24.f}, f;
            Point q = {i * s.x / 36.f, j * s.y / 24.f}, r;
            if (raw(settings, 0, 0, p, &f) || canvas(settings, 0, 0, q, &r)) return 6;
            printf("%.9g %.9g %.9g %.9g %.9g %.9g %.9g %.9g\n",
                   p.x, p.y, f.x, f.y, q.x, q.y, r.x, r.y);
        }
    }
    return ferror(stdout) ? 7 : 0;
}
