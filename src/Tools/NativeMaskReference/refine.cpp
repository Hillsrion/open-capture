// Isolated original CRefineMask::Run oracle for synthetic RGB16/Gray8 buffers.
// This tests the raster stage, NOT RAW decoding / IC_MaskRefine's settings pipeline.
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
struct Parameters { float radius, epsilon; };
using Init = int (*)();
using Construct = void (*)(Buffer *);
using Destruct = void (*)(Buffer *);
using Reference = void (*)(Buffer *, int, int, int, int64_t, uint8_t *, bool);
using Run = int (*)(const Buffer *, const Buffer *, Buffer *, const Parameters *, bool);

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

static bool read(const char *path, std::vector<uint8_t> &bytes) {
    FILE *file = fopen(path, "rb");
    if (!file) return false;
    bool ok = fread(bytes.data(), 1, bytes.size(), file) == bytes.size() && fgetc(file) == EOF && !ferror(file);
    fclose(file);
    return ok;
}

int main(int argc, char **argv) {
    if (argc != 8) {
        fprintf(stderr, "Usage: %s ImageCore guide.rgb16le input.gray output.gray width height radius\n", argv[0]);
        return 2;
    }
    char *end;
    errno = 0;
    long width = strtol(argv[5], &end, 10);
    if (errno || *end || end == argv[5] || width < 1 || width > 1024) return 2;
    long height = strtol(argv[6], &end, 10);
    if (errno || *end || end == argv[6] || height < 1 || height > 1024) return 2;
    float radius = strtof(argv[7], &end);
    if (errno || *end || end == argv[7] || !std::isfinite(radius) || radius < 0 || radius > 300) return 2;
    void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!library) { fprintf(stderr, "%s\n", dlerror()); return 2; }
    auto initialize = reinterpret_cast<Init>(dlsym(library, "IC_StaticInit"));
    Dl_info info{};
    if (!initialize || !dladdr(reinterpret_cast<void *>(initialize), &info)
        || !inspectedUUID(static_cast<const mach_header_64 *>(info.dli_fbase))) {
        fprintf(stderr, "Refusing uninspected ImageCore UUID\n"); return 2;
    }
    const auto base = reinterpret_cast<uintptr_t>(info.dli_fbase);
    auto construct = reinterpret_cast<Construct>(base + 0x11b230c);
    auto destruct = reinterpret_cast<Destruct>(base + 0x11b27a0);
    auto reference = reinterpret_cast<Reference>(base + 0x11b4c2c);
    auto run = reinterpret_cast<Run>(base + 0x1292bcc);
    if (initialize()) return 1;
    size_t count = static_cast<size_t>(width) * height;
    std::vector<uint8_t> guide(count * 6), source(count), output(count, 0);
    if (!read(argv[2], guide) || !read(argv[3], source)) return 2;
    const auto originalGuide = guide, originalSource = source;
    Buffer rgb{}, mask{}, result{};
    construct(&rgb); construct(&mask); construct(&result);
    int status = 1;
    try {
        reference(&rgb, static_cast<int>(width), static_cast<int>(height), 3, width * 6, guide.data(), false);
        reference(&mask, static_cast<int>(width), static_cast<int>(height), 12, width, source.data(), false);
        reference(&result, static_cast<int>(width), static_cast<int>(height), 12, width, output.data(), false);
        // Original IC_MaskRefine fixes epsilon=32 before CDrawBuf::Refine.
        // true applies the original per-channel sqrt transfer before regression.
        Parameters parameters{radius, 32};
        int error = run(&rgb, &mask, &result, &parameters, true);
        if (error || guide != originalGuide || source != originalSource) {
            fprintf(stderr, "Refine failed or changed input: %d\n", error);
        } else {
            FILE *file = fopen(argv[4], "wbx");
            if (file) {
                bool written = fwrite(output.data(), 1, output.size(), file) == output.size();
                if (fclose(file)) written = false;
                status = written ? 0 : 1;
            }
        }
    } catch (...) { fprintf(stderr, "Original raster Refine threw an exception\n"); }
    destruct(&result); destruct(&mask); destruct(&rgb);
    if (!status) printf("refine-raster radius=%g width=%ld height=%ld pixels=%zu inputs=unchanged\n", radius, width, height, count);
    return status;
}
