// Standalone arm64 16.7.4.24 reference. Run once per setting in a fresh
// directory so the native high-resolution cache cannot hide a change.
#include "EngineIdentity.hpp"
#include <chrono>
#include <cstdio>
#include <dlfcn.h>
#include <memory>
#include <string>
#include <vector>

using Clock = std::chrono::steady_clock;
using Shared = std::shared_ptr<const void>;
constexpr int width = 6720, height = 4480;

template<typename T> static T field(const void *p, size_t offset) {
    T value;
    memcpy(&value, static_cast<const uint8_t *>(p) + offset, sizeof(value));
    return value;
}

static double elapsed(Clock::time_point start) {
    return std::chrono::duration<double, std::milli>(Clock::now() - start).count();
}

static bool writeRows(const char *name, const uint8_t *pixels, size_t pitch, size_t rowBytes) {
    if (!pixels || pitch < rowBytes || pitch > rowBytes + 4096) return false;
    auto out = fopen(name, "wbx");
    if (!out) return false;
    bool ok = true;
    for (int y = 0; y < height && ok; ++y)
        ok = fwrite(pixels + y * pitch, 1, rowBytes, out) == rowBytes;
    return fclose(out) == 0 && ok;
}

// IC_ProcessSettings. See NativeMaskReference/GEOMETRY_NOTES.md.
// POVariantSettingsFiller writes the handle at 0x1165c. MoveLCC at
// 0x402e18 writes the switches relative to ImageProcessSettings (+0xebb4).
struct Settings {
    alignas(16) uint8_t data[0x12af0]{};

    template<typename T> void put(size_t offset, T value) {
        memcpy(data + offset, &value, sizeof(value));
    }

    bool path(size_t offset, const std::string &name) {
        if (name.size() >= 1024) return false;
        memcpy(data + offset, name.c_str(), name.size() + 1);
        return true;
    }

    bool configure(void *lib, void *source, const std::string &resources,
                   uint32_t token, int color, int light, bool bitmap) {
        auto defaults = (int (*)(void *))dlsym(lib, "IC_GetDefaultProcessSettings");
        auto camera = (int (*)(void *, void *))dlsym(lib, "IC_GetDefaultCameraProcessSettings");
        if (!defaults || !camera || defaults(data) || camera(source, data) ||
            field<int>(data, 0xebb4) != width || field<int>(data, 0xebb8) != height ||
            field<int>(data, 0xec0c) != 1300) return false;
        put(0x25c, token);
        put(0xfd00, color);
        put(0xfd04, 0); // Dust off.
        put(0xfd08, int(light > 0));
        put(0xfd0c, float(light));
        put(0xebc4, 0.f);
        put(0xebc8, 0);
        put(0x12ab0, bitmap ? 2 : 1);
        return path(0x116a4, resources + "FilmCurves/CanonEOSR-Auto.fcrv") &&
               path(0x11ab0, resources + "Profiles/Input/CanonEOSR-ProStandard.icm") &&
               (!bitmap || path(0x11eb0, resources + "Profiles/Output/sRGB Color Space Profile.icm"));
    }
};

static bool guide(uint8_t *base, void *source, Settings &settings, int mode) {
    auto global = reinterpret_cast<Shared (*)()>(base + 0x110a6ac)();
    if (!global) return false;
    auto core = field<const void *>(global.get(), 0x10);
    using Run = int (*)(const void *, const void *, Shared &, int, void *, bool, bool);
    auto run = reinterpret_cast<Run>(base + 0x1139d04);
    Shared output;
    auto start = Clock::now();
    if (!core || run(core, source, output, mode, settings.data, true, false) || !output) return false;
    printf("native guide%d %.3f ms\n", mode, elapsed(start));
    auto buffer = output.get();
    if (field<int32_t>(buffer, 0x18) || field<int32_t>(buffer, 0x1c) ||
        field<int32_t>(buffer, 0x20) != width || field<int32_t>(buffer, 0x24) != height ||
        field<int32_t>(buffer, 0x28) != 3) return false;
    auto data = field<const uint8_t *>(buffer, 0x40);
    auto pitch = field<uint64_t>(buffer, 0x38);
    if (pitch > field<uint64_t>(buffer, 0x48) / height) return false;
    return writeRows(mode == 20 ? "guide20.rgb" : "guide23.rgb", data, pitch, width * 6);
}

static bool bitmap(void *lib, void *source, Settings &settings) {
    auto create = (int (*)(const char *))dlsym(lib, "ICP_Create");
    auto release = (int (*)(int))dlsym(lib, "ICP_Release");
    auto attach = (int (*)(int, void *, const char *, int))dlsym(lib, "ICP_SetSource");
    auto allocate = (void *(*)(int, int, int))dlsym(lib, "ICB_CreateAlloc");
    auto freeBitmap = (void (*)(void *))dlsym(lib, "ICB_Release");
    auto w = (int (*)(void *))dlsym(lib, "ICB_GetWidth");
    auto h = (int (*)(void *))dlsym(lib, "ICB_GetHeight");
    auto stride = (int (*)(void *))dlsym(lib, "ICB_GetStride");
    auto format = (int (*)(void *))dlsym(lib, "ICB_GetPixelFormat");
    auto data = (const uint8_t *(*)(void *))dlsym(lib, "ICB_GetData");
    using Process = int (*)(int, const void *, int, void *, uintptr_t, uintptr_t, int);
    auto process = (Process)dlsym(lib, "ICP_ProcessToBitmap");
    if (!create || !release || !attach || !allocate || !freeBitmap || !w || !h ||
        !stride || !format || !data || !process) return false;
    int id = create("LCC full resolution");
    if (id < 0) return false;
    void *out = allocate(width, height, 5);
    bool ok = out && attach(id, source, "", 0) == 0;
    auto start = Clock::now();
    if (ok) ok = !process(id, settings.data, 1, out, 0, 0, 0);
    printf("native bitmap %.3f ms\n", elapsed(start));
    // Processing can replace the allocation, format and stride.
    if (ok) ok = w(out) == width && h(out) == height && format(out) == 5 &&
                 writeRows("bitmap.argb", data(out), stride(out), width * 4);
    if (out) freeBitmap(out);
    return release(id) == 0 && ok;
}

int main(int argc, char **argv) {
    if (argc != 6 || (strcmp(argv[4], "0") && strcmp(argv[4], "1")) ||
        (strcmp(argv[5], "0") && strcmp(argv[5], "25") && strcmp(argv[5], "100"))) return 1;
    std::string resources(argv[1]);
    auto marker = resources.rfind("/ImageCore.framework/");
    if (marker == std::string::npos) return 2;
    resources.resize(marker);
    resources += "/ImageProcessing.framework/Versions/A/Resources/";
    auto lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!lib) { fprintf(stderr, "%s\n", dlerror()); return 3; }
    auto init = (int (*)())dlsym(lib, "IC_StaticInit");
    Dl_info info{};
    if (!init || !dladdr((void *)init, &info) ||
        !inspectedUUID(static_cast<const mach_header_64 *>(info.dli_fbase))) return 4;
    auto config = (int (*)(const char *))dlsym(lib, "IC_LoadConfigFile");
    auto source = (void *(*)(const char *, const char *))dlsym(lib, "ICIF_Create");
    auto close = (void (*)(void *))dlsym(lib, "ICIF_Release");
    using Open = int (*)(void *, uint32_t, uint32_t, uint32_t, uint32_t *);
    auto openLCC = (Open)dlsym(lib, "IC_OpenLCCBuffer");
    auto closeLCC = (int (*)(uint32_t))dlsym(lib, "IC_CloseLCC");
    if (!source || !close || !config || !openLCC || !closeLCC || init() || config(resources.c_str())) return 5;
    int color = atoi(argv[4]), light = atoi(argv[5]);
    std::vector<uint8_t> table(1024 * 1024);
    uint32_t token = 0;
    if (color || light) {
        FILE *f = fopen(argv[3], "rb");
        if (!f) return 6;
        size_t n = fread(table.data(), 1, table.size(), f);
        bool read = feof(f) && !ferror(f);
        if (fclose(f) || !read || !n || openLCC(table.data(), n, 0, 0, &token) || !token) return 7;
    }
    void *file = source(argv[2], nullptr);
    bool ok = file != nullptr;
    for (int mode : {20, 23, 0}) {
        Settings settings;
        if (!ok || !settings.configure(lib, file, resources, token, color, light, mode == 0)) {
            ok = false;
            break;
        }
        ok = mode ? guide(static_cast<uint8_t *>(info.dli_fbase), file, settings, mode)
                  : bitmap(lib, file, settings);
    }
    if (file) close(file);
    if (token && closeLCC(token)) return 8;
    return ok ? 0 : 9;
}
