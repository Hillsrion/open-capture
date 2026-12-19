// Test-only 16.7.4.24 arm64 reference for a disposable copy of a RAW.
// POLCCGenerator at 0x1f1624 calls ICP_CreateLCCBuffer2 after setSource.
// A warning (45, 46, 47) may still return a profile. No lens overrides.
#include <chrono>
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <dlfcn.h>
#include <mach-o/loader.h>
#include <algorithm>
#include <memory>
#include <vector>
#include <string>
extern "C" {
#include "RawSensorBridge.h"
}

#if !defined(__arm64__)
#error Requires the measured arm64 ABI
#endif
static bool inspectedUUID(const mach_header_64 *header) {
    const uint8_t expected[16] = {223,172,232,204,24,154,53,89,191,91,167,166,82,255,203,187};
    if (header->magic != MH_MAGIC_64 || header->sizeofcmds > 1024 * 1024) return false;
    const uint8_t *start = reinterpret_cast<const uint8_t *>(header + 1), *cursor = start;
    for (uint32_t i = 0; i < header->ncmds; ++i) {
        if (cursor + sizeof(load_command) > start + header->sizeofcmds) return false;
        const auto *command = reinterpret_cast<const load_command *>(cursor);
        if (command->cmdsize < sizeof(load_command) || cursor + command->cmdsize > start + header->sizeofcmds) return false;
        if (command->cmd == LC_UUID && command->cmdsize == sizeof(uuid_command))
            return memcmp(reinterpret_cast<const uuid_command *>(cursor)->uuid, expected, 16) == 0;
        cursor += command->cmdsize;
    }
    return false;
}

// Test-only adapter for CImgOpLensLight::Run. Read the cache belonging
// to the same process that opened this generated profile. No changes to
// application preferences, installed libraries or private cache structures.
struct alignas(16) Buffer { uint8_t bytes[0xb8]; };
// The measured CPU operation reads the geometry of a camera through
// seven integer getters. This test double supplies the EOS R active
// rectangle. The calibration data itself comes from IC_OpenLCCBuffer.
struct Geometry {
    using Getter = int (*)(const Geometry *);
    const Getter *getters;
    Getter slots[0x5b0 / sizeof(Getter)]{};
    Geometry(): getters(slots) {
        slots[0x3a8 / 8] = [](const Geometry *) { return 6720; };
        slots[0x3b0 / 8] = [](const Geometry *) { return 4480; };
        slots[0x3b8 / 8] = slots[0x3c0 / 8] = [](const Geometry *) { return 0; };
        slots[0x3c8 / 8] = [](const Geometry *) { return 58; };
        slots[0x3d0 / 8] = [](const Geometry *) { return 156; };
        slots[0x5a8 / 8] = [](const Geometry *) { return 0; };
    }
};

static bool checkMosaic(uint8_t *base, void *cache, uint32_t token, const std::string &path, const char *raw, bool color, bool dust) {
    using Lifecycle = void (*)(void *);
    using Run = void (*)(const void *, Buffer *, Buffer *, void *);
    using Reference = void (*)(Buffer *, int, int, int, int64_t, uint8_t *, bool);
    Geometry camera;
    Geometry *sensor = &camera;
    alignas(16) uint8_t op[0x100]{}, settings[0x11000]{}, thread[0x200]{};
    memcpy(settings, &sensor, sizeof(sensor));
    memcpy(settings + 0x50, &cache, sizeof(cache));
    memcpy(settings + 0x1688, &token, sizeof(token));
    settings[0x168c] = color;
    settings[0x168d] = dust;
    settings[0xd0] = 1;
    const int mode = 7; // retain the supplied black pedestal
    memcpy(settings + 0x90, &mode, sizeof(mode));
    reinterpret_cast<Lifecycle>(base + 0x132b480)(op);
    Buffer input{};
    reinterpret_cast<Lifecycle>(base + 0x11b230c)(&input);
    constexpr int width = 128, height = 128;
    std::vector<uint16_t> pixels(width * height);
    reinterpret_cast<Reference>(base + 0x11b4c2c)(&input, width, height, 13, 2 * width,
                                                  reinterpret_cast<uint8_t *>(pixels.data()), false);
    FILE *out = fopen(path.c_str(), "wbx");
    bool ok = out != nullptr;
    for (int black : {0, 2048, 8192}) {
        // 0x132b610 uses ADD #0x10, LSL #12 followed by #0x250 + #0x60.
        memcpy(settings + 0x102b0, &black, sizeof(black));
        reinterpret_cast<void (*)(void *,void *,void *)>(base + 0x132b5ec)(op, settings, thread);
        if (memcmp(op + 0x78, &black, sizeof(black))) { ok = false; break; }
        for (int y : {0, 2176, 4352}) for (int x : {0, 3296, 6592}) {
            const int origin[2] = {x, y};
            memcpy(thread + 0x1b0, origin, sizeof(origin));
            for (int i = 0; i < width * height; ++i)
                pixels[i] = uint16_t(i * 337 + x + y);
            reinterpret_cast<Run>(base + 0x132b6e4)(op, &input, &input, thread);
            if (ok) ok = fwrite(pixels.data(), sizeof(uint16_t), pixels.size(), out) == pixels.size();
        }
    }
    if (out && fclose(out)) ok = false;
    reinterpret_cast<Lifecycle>(base + 0x11b27a0)(&input);
    // Both implementations receive exactly the same active plane and black.
    // The test isolates the operation from upstream decoder differences.
    constexpr int w = 6720, h = 4480;
    std::vector<uint16_t> plane(w * h);
    uint16_t pedestal = 0;
    if (ok) ok = OpenC1ReadEOSRBayerMosaic(raw, nullptr, 0, plane.data(), plane.size(), &pedestal);
    if (ok) {
        const int black = pedestal;
        memcpy(settings + 0x102b0, &black, sizeof(black));
        reinterpret_cast<void (*)(void *,void *,void *)>(base + 0x132b5ec)(op, settings, thread);
        ok = memcmp(op + 0x78, &black, sizeof(black)) == 0;
        memset(thread + 0x1b0, 0, 8);
        Buffer full{};
        reinterpret_cast<Lifecycle>(base + 0x11b230c)(&full);
        reinterpret_cast<Reference>(base + 0x11b4c2c)(&full, w, h, 13, w * 2, reinterpret_cast<uint8_t *>(plane.data()), false);
        const auto start = std::chrono::steady_clock::now();
        reinterpret_cast<Run>(base + 0x132b6e4)(op, &full, &full, thread);
        const auto elapsed = std::chrono::steady_clock::now() - start;
        printf("Native mosaic %zu black %d time %.3f ms\n", plane.size(), black,
               std::chrono::duration<double, std::milli>(elapsed).count());
        reinterpret_cast<Lifecycle>(base + 0x11b27a0)(&full);
        auto file = fopen((path + ".full").c_str(), "wbx");
        ok = ok && file && fwrite(plane.data(), sizeof(uint16_t), plane.size(), file) == plane.size();
        if (file && fclose(file)) ok = false;
    }
    reinterpret_cast<Lifecycle>(base + 0x132b534)(op);
    return ok;
}

static bool checkLight(void *lib, uint8_t *base, void *data, uint32_t size, const char *path, const char *raw, bool dust) {
    using Lifecycle = void (*)(void *);
    using Run = void (*)(const void *, Buffer *, Buffer *, void *);
    using Reference = void (*)(Buffer *, int, int, int, int64_t, uint8_t *, bool);
    auto open = (int (*)(void *, uint32_t, uint32_t, uint32_t, uint32_t *))dlsym(lib, "IC_OpenLCCBuffer");
    auto close = (int (*)(uint32_t))dlsym(lib, "IC_CloseLCC");
    auto global = reinterpret_cast<std::shared_ptr<uint8_t> (*)()>(base + 0x110a6ac)();
    if (!open || !close || !global) return false;
    uint32_t token = 0;
    if (open(data, size, 0, 0, &token) || !token) return false;
    auto core = *reinterpret_cast<uint8_t **>(global.get() + 0x10);
    auto cache = *reinterpret_cast<void **>(core + 0x508);
    alignas(16) uint8_t op[0x100]{}, settings[0x11000]{}, thread[0x200]{};
    const double scale = 1;
    memcpy(settings + 0x50, &cache, sizeof(cache));
    memcpy(settings + 0x110, &scale, sizeof(scale));
    memcpy(settings + 0x1688, &token, sizeof(token));
    settings[0x168e] = 1;
    reinterpret_cast<Lifecycle>(base + 0x141c560)(op);
    reinterpret_cast<void (*)(void *,void *,void *)>(base + 0x141c6e0)(op, settings, thread);
    Buffer input{};
    reinterpret_cast<Lifecycle>(base + 0x11b230c)(&input);
    constexpr int width = 96, height = 96;
    std::vector<float> pixels(width * height * 3);
    reinterpret_cast<Reference>(base + 0x11b4c2c)(&input, width, height, 4, 12 * width,
                                                  reinterpret_cast<uint8_t *>(pixels.data()), false);
    FILE *out = fopen(path, "wbx");
    bool ok = out != nullptr;
    for (float amount : {25.f, 100.f}) {
        memcpy(settings + 0x1690, &amount, sizeof(amount));
        for (int tile = 0; tile < 3 && ok; ++tile) {
            const int origin[2] = {3312 * tile, 2192 * tile};
            memcpy(thread + 0x1b0, origin, sizeof(origin));
            std::fill(pixels.begin(), pixels.end(), 1.f);
            reinterpret_cast<Run>(base + 0x141d77c)(op, &input, &input, thread);
            ok = fwrite(pixels.data(), sizeof(float), pixels.size(), out) == pixels.size();
        }
    }
    if (out && fclose(out)) ok = false;
    reinterpret_cast<Lifecycle>(base + 0x11b27a0)(&input);
    reinterpret_cast<Lifecycle>(base + 0x141c628)(op);
    if (ok) ok = checkMosaic(base, cache, token, std::string(path) + ".u16", raw, true, false);
    if (ok && dust) ok = checkMosaic(base, cache, token, std::string(path) + ".dust", raw, false, true);
    if (ok && dust) ok = checkMosaic(base, cache, token, std::string(path) + ".both", raw, true, true);
    return close(token) == 0 && ok;
}

int main(int argc, char **argv) {
    if ((argc != 5 && argc != 6) || strlen(argv[4]) != 1 || argv[4][0] < '0' || argv[4][0] > '3') {
        fprintf(stderr, "usage: lcc ImageCore raw-copy new-file flags (1 omit dust, 2 technical camera)\n");
        return 2;
    }
    const auto flags = uint32_t(argv[4][0] - '0');
    setbuf(stdout, nullptr);
    void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!lib) { fprintf(stderr, "%s\n", dlerror()); return 3; }
    auto init = (int (*)())dlsym(lib, "IC_StaticInit");
    Dl_info info{};
    if (!init || !dladdr((void *)init, &info) ||
        !inspectedUUID(static_cast<const mach_header_64 *>(info.dli_fbase))) return 4;
    auto source = (void *(*)(const char *, const char *))dlsym(lib, "ICIF_Create");
    auto close = (void (*)(void *))dlsym(lib, "ICIF_Release");
    auto create = (int (*)(const char *))dlsym(lib, "ICP_Create");
    auto release = (int (*)(int))dlsym(lib, "ICP_Release");
    auto set = (int (*)(int, void *, const char *, int))dlsym(lib, "ICP_SetSource");
    auto generate = (int (*)(int, void **, uint32_t *, uint32_t, void *))dlsym(lib, "ICP_CreateLCCBuffer2");
    auto dispose = (void (*)(void *))dlsym(lib, "ICP_ReleaseLCCBuffer");
    if (!source || !close || !create || !release || !set || !generate || !dispose || init()) return 5;
    void *file = source(argv[2], nullptr);
    if (!file) return 6;
    int processor = create("LCC reference");
    if (processor < 0) { close(file); return 7; }
    int status = set(processor, file, "", 0);
    printf("source status %d\n", status);
    void *data = nullptr;
    uint32_t size = 0;
    bool ok = false;
    if (!status) {
        const auto start = std::chrono::steady_clock::now();
        status = generate(processor, &data, &size, flags, nullptr);
        auto elapsed = std::chrono::steady_clock::now() - start;
        printf("flags %u status %d bytes %u time %.3f ms\n", flags, status, size,
               std::chrono::duration<double, std::milli>(elapsed).count());
        if ((!status || (status >= 45 && status <= 47)) && data && size > 0) {
            if (auto out = fopen(argv[3], "wbx")) {
                auto written = fwrite(data, 1, size, out);
                ok = fclose(out) == 0 && written == size;
            } else perror("profile");
            if (ok && argc == 6) ok = checkLight(lib, static_cast<uint8_t *>(info.dli_fbase), data, size, argv[5], argv[2], !(flags & 1));
        }
        if (data) dispose(data);
    }
    int cleanup = release(processor);
    close(file);
    return ok && !cleanup ? 0 : 8;
}
