// Test-only adapter to the 16.7 arm64 FindHighFreq_Grey16 operation.
// stdin is interleaved RGB16 including the requested halo. stdout is
// the signed 16-bit active rectangle, before proxy scaling and JPEG.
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

using Operation = void (*)(void *, Buffer *, Buffer *, Buffer **);
using Lifecycle = void (*)(void *);

int main(int argc, char **argv) {
    if (argc != 7) {
        fprintf(stderr, "usage: focus ImageCore width height rowStep gain ISO\n");
        return 2;
    }
    int args[5]{};
    for (int i = 0; i < 5; ++i) {
        char *end = nullptr;
        long value = strtol(argv[i + 2], &end, 10);
        if (!end || *end || value < 1 || value > 1000000) return 2;
        args[i] = static_cast<int>(value);
    }
    const int width = args[0], height = args[1], step = args[2];
    if (width > 8192 || height > 8192 || width * height > 12000000 ||
        (step != 2 && step != 4 && step != 8) || args[3] > 16) return 2;
    const int fullWidth = width + 80, fullHeight = height + 80 / step;
    std::vector<uint16_t> rgb(3 * fullWidth * fullHeight);
    if (fread(rgb.data(), 2, rgb.size(), stdin) != rgb.size() || fgetc(stdin) != EOF) return 2;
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
    auto start = reinterpret_cast<Lifecycle>(base + 0x13f8edc);
    auto finish = reinterpret_cast<Lifecycle>(base + 0x13f8fb8);
    auto run = reinterpret_cast<Operation>(base + 0x13f9c90);

    alignas(16) uint8_t op[0x90]{};
    start(op);
    const float gain = args[3], iso = args[4] < 200 ? 1.f : log2f(args[4] / 100.f);
    memcpy(op + 0x70, &step, 4);
    memcpy(op + 0x80, &gain, 4);
    memcpy(op + 0x84, &iso, 4);
    Buffer input{}, output{}, a{}, b{};
    Buffer *scratch[] = {&a, &b};
    std::vector<int16_t> pixels(width * height);
    for (auto buf : {&input, &output, &a, &b}) construct(buf);
    reference(&input, fullWidth, fullHeight, 3, 6 * fullWidth, reinterpret_cast<uint8_t *>(rgb.data()), false);
    int region[4] = {40, 40 / step, width, height};
    memcpy(input.storage + 0x18, region, sizeof(region));
    reference(&output, width, height, 13, 2 * width, reinterpret_cast<uint8_t *>(pixels.data()), false);
    run(op, &input, &output, scratch);
    for (auto buf : {&b, &a, &output, &input}) destruct(buf);
    finish(op);
    return fwrite(pixels.data(), 2, pixels.size(), stdout) == pixels.size() ? 0 : 1;
}
