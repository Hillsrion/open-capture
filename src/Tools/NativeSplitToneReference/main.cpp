// Test-only adapter for the arm64 ImageCore 16.7 CPU split tone operation.
// A complete identity ramp enters as linear luminance. Output is the native
// interleaved RGB16 buffer, before the optional destination ICC conversion.
#include <dlfcn.h>
#include <mach-o/loader.h>
#include <cerrno>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

#if !defined(__aarch64__) && !defined(__arm64__)
#error "Requires the inspected arm64 ImageCore ABI"
#endif

struct alignas(16) Buffer { uint8_t storage[0xb8]; };
using Init = int (*)();
using Construct = void (*)(Buffer *);
using Destruct = void (*)(Buffer *);
using Reference = void (*)(Buffer *, int, int, int, int64_t, uint8_t *, bool);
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

using Lifecycle = void (*)(void *);
using SetParameters = void (*)(void *, void *, void *);
using Run = void (*)(const void *, Buffer *, Buffer *, void *);

int main(int argc, char **argv) {
    if (argc != 6) {
        fprintf(stderr, "usage: tones ImageCore darkHue darkSaturation lightHue lightSaturation\n");
        return 2;
    }
    float tones[4];
    for (int i = 0; i < 4; ++i) {
        char *end = nullptr;
        tones[i] = strtof(argv[i + 2], &end);
        if (!end || end == argv[i + 2] || *end || !std::isfinite(tones[i]) ||
            tones[i] < 0 || tones[i] > (i % 2 ? 100 : 360)) return 2;
    }
    void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!library) { fprintf(stderr, "%s\n", dlerror()); return 2; }
    auto initialize = reinterpret_cast<Init>(dlsym(library, "IC_StaticInit"));
    Dl_info info{};
    if (!initialize || !dladdr(reinterpret_cast<void *>(initialize), &info)
        || !inspectedUUID(static_cast<const mach_header_64 *>(info.dli_fbase))) return 2;
    if (initialize()) return 1;
    auto base = static_cast<uint8_t *>(info.dli_fbase);
    auto construct = reinterpret_cast<Construct>(base + 0x11b230c);
    auto destruct = reinterpret_cast<Destruct>(base + 0x11b27a0);
    auto reference = reinterpret_cast<Reference>(base + 0x11b4c2c);
    auto start = reinterpret_cast<Lifecycle>(base + 0x136e7f8);
    auto finish = reinterpret_cast<Lifecycle>(base + 0x136e8b0);
    auto set = reinterpret_cast<SetParameters>(base + 0x136ecd8);
    auto run = reinterpret_cast<Run>(base + 0x136ee30);

    alignas(16) uint8_t op[0xc0]{}, settings[0x2000]{};
    // The destination is absent. ApplyColorProfile returns before accessing
    // the transform cache (0x10ec838), preserving the Adobe RGB buffer.
    settings[0x165e] = 1;
    memcpy(settings + 0x1678, tones, sizeof(tones));
    start(op);
    set(op, settings, nullptr);
    int32_t coefficients[14];
    memcpy(coefficients, op + 0x78, sizeof(coefficients));
    fprintf(stderr, "%u", op[0xb0]);
    for (auto v : coefficients) fprintf(stderr, " %d", v);
    fprintf(stderr, "\n");

    constexpr int width = 256, height = 256;
    std::vector<uint16_t> gray(3 * width * height), pixels(gray.size());
    for (int i = 0; i < width * height; ++i) gray[3 * i] = i;
    Buffer input{}, output{};
    construct(&input);
    construct(&output);
    reference(&input, width, height, 3, 6 * width, reinterpret_cast<uint8_t *>(gray.data()), false);
    reference(&output, width, height, 3, 6 * width, reinterpret_cast<uint8_t *>(pixels.data()), false);
    run(op, &input, &output, nullptr);
    destruct(&output);
    destruct(&input);
    finish(op);
    return fwrite(pixels.data(), 2, pixels.size(), stdout) == pixels.size() ? 0 : 1;
}
