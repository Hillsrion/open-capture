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
// The inspected optimized REF entry has NO this pointer despite its C++ symbol.
// Four mean buffers become coefficients in place, followed by nine moment planes.
using Fit = void (*)(Buffer *, Buffer *, Buffer *, Buffer *, const Buffer *, const Buffer *,
                    const Buffer *, const Buffer *, const Buffer *, const Buffer *, const Buffer *,
                    const Buffer *, const Buffer *, float, float);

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

static int coefficients(char **argv, uintptr_t base, Construct construct, Destruct destruct, Reference reference) {
    char *end;
    errno = 0;
    long count = strtol(argv[5], &end, 10);
    if (errno || *end || end == argv[5] || count < 1 || count > 1024) return 2;
    std::vector<uint8_t> bytes(static_cast<size_t>(count) * 13 * sizeof(float));
    if (!read(argv[3], bytes)) return 2;
    std::vector<float> values(static_cast<size_t>(count) * 13);
    memcpy(values.data(), bytes.data(), bytes.size());
    for (float value : values) if (!std::isfinite(value)) return 2;
    const auto source = values;
    Buffer buffers[13]{};
    for (auto &buffer : buffers) construct(&buffer);
    int status = 1;
    try {
        for (int i = 0; i < 13; ++i)
            reference(&buffers[i], static_cast<int>(count), 1, 14, count * sizeof(float),
                      reinterpret_cast<uint8_t *>(values.data() + i * count), false);
        auto fit = reinterpret_cast<Fit>(base + 0x128e27c);
        fit(&buffers[0], &buffers[1], &buffers[2], &buffers[3], &buffers[4], &buffers[5], &buffers[6],
            &buffers[7], &buffers[8], &buffers[9], &buffers[10], &buffers[11], &buffers[12], 1024, 1.0f / 4096);
        bool unchanged = memcmp(values.data() + 4 * count, source.data() + 4 * count,
                                static_cast<size_t>(count) * 9 * sizeof(float)) == 0;
        if (unchanged) {
            FILE *output = fopen(argv[4], "wbx");
            if (output) {
                bool written = fwrite(values.data(), sizeof(float), static_cast<size_t>(count) * 4, output)
                               == static_cast<size_t>(count) * 4;
                if (fclose(output)) written = false;
                status = written ? 0 : 1;
            }
        } else fprintf(stderr, "Refine fit changed a const moment plane\n");
    } catch (...) { fprintf(stderr, "Original Refine coefficients threw an exception\n"); }
    for (auto &buffer : buffers) destruct(&buffer);
    if (!status) printf("refine-coefficients pixels=%ld moments=unchanged\n", count);
    return status;
}

int main(int argc, char **argv) {
    bool fitting = argc == 6 && strcmp(argv[2], "coefficients") == 0;
    if (argc != 8 && !fitting) {
        fprintf(stderr, "Usage: %s ImageCore guide.rgb16le input.gray output.gray width height radius\n", argv[0]);
        fprintf(stderr, "   or: %s ImageCore coefficients moments.float32le output.float32le count\n", argv[0]);
        return 2;
    }
    char *end;
    long width = 0, height = 0;
    float radius = 0;
    if (!fitting) {
        errno = 0;
        width = strtol(argv[5], &end, 10);
        if (errno || *end || end == argv[5] || width < 1 || width > 1024) return 2;
        height = strtol(argv[6], &end, 10);
        if (errno || *end || end == argv[6] || height < 1 || height > 1024) return 2;
        radius = strtof(argv[7], &end);
        if (errno || *end || end == argv[7] || !std::isfinite(radius) || radius < 0 || radius > 300) return 2;
    }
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
    if (fitting) return coefficients(argv, base, construct, destruct, reference);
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
        // true applies trunc(sqrt(Float(channel) * 65535)) before regression
        // (0x129377c..0x1293788 sets Float bits 0x477fff00; 0x1293b48..0x1293bac).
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
