// Isolated, UUID-gated ICPP resize oracle. No application launch or database use.
// Usage: resize ImageCore float|rgb16 input.le output.le srcW srcH dstW dstH
// Input is packed (srcW+2)*(srcH+2), including one caller-owned halo pixel
// on every side. Output is packed dstW*dstH; RGB has three interleaved channels.
#include <dlfcn.h>
#include <mach-o/loader.h>
#include <cerrno>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <type_traits>
#include <vector>

#if !defined(__aarch64__) && !defined(__arm64__)
#error "Requires the inspected arm64 ImageCore ABI"
#endif

struct Tile {
    void *pixels;
    int64_t stride; // Bytes, unlike the independent Swift API's element stride.
    int32_t width, height, format, reserved;
};
static_assert(sizeof(Tile) == 32 && offsetof(Tile, stride) == 8
              && offsetof(Tile, width) == 16 && offsetof(Tile, height) == 20
              && offsetof(Tile, format) == 24, "Uninspected IcppTile layout");
using Init = int (*)();
using Resize = void (*)(const Tile *, Tile *);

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

static bool dimension(const char *text, int &value) {
    char *end;
    errno = 0;
    long number = strtol(text, &end, 10);
    if (errno || end == text || *end || number < 1 || number > 1024) return false;
    value = static_cast<int>(number);
    return true;
}

static bool read(const char *path, std::vector<uint8_t> &bytes) {
    FILE *file = fopen(path, "rb");
    if (!file) return false;
    bool ok = fread(bytes.data(), 1, bytes.size(), file) == bytes.size() && fgetc(file) == EOF && !ferror(file);
    if (fclose(file)) ok = false;
    return ok;
}

template <typename Sample>
static int resize(char **argv, int width, int height, int destinationWidth, int destinationHeight) {
    constexpr bool floating = std::is_same<Sample, float>::value;
    constexpr int channels = floating ? 1 : 3;
    constexpr int format = floating ? 14 : 3;
    constexpr size_t guardElements = 64 / sizeof(Sample);
    const size_t stride = static_cast<size_t>(width + 2) * channels;
    const size_t inputCount = stride * static_cast<size_t>(height + 2);
    const size_t outputCount = static_cast<size_t>(destinationWidth) * destinationHeight * channels;
    std::vector<uint8_t> bytes(inputCount * sizeof(Sample));
    if (!read(argv[3], bytes)) { fprintf(stderr, "Invalid input byte count/read\n"); return 2; }
    std::vector<Sample> input(inputCount + 2 * guardElements);
    memset(input.data(), 0xa5, input.size() * sizeof(Sample));
    Sample *pixels = input.data() + guardElements;
    memcpy(pixels, bytes.data(), bytes.size());
    if constexpr (floating) {
        for (size_t i = 0; i < inputCount; ++i) {
            if (!std::isfinite(pixels[i])) { fprintf(stderr, "Non-finite Float input/halo\n"); return 2; }
        }
    }
    const auto originalInput = input;
    std::vector<Sample> output(outputCount + 2 * guardElements);
    memset(output.data(), 0xa5, output.size() * sizeof(Sample));
    Sample *result = output.data() + guardElements;
    memset(result, 0, outputCount * sizeof(Sample));
    const auto originalOutput = output;
    Tile source{pixels + stride + channels, static_cast<int64_t>(stride * sizeof(Sample)), width, height, format, 0};
    Tile destination{result, static_cast<int64_t>(destinationWidth * channels * sizeof(Sample)),
                     destinationWidth, destinationHeight, format, 0};
    const Tile originalSourceTile = source, originalDestinationTile = destination;

    // Same loader/UUID gate as refine.cpp, without changing that executable.
    // Validate all input before loading native code. Private addresses are valid
    // only for the inspected arm64 UUID DFACE8CC-189A-3559-BF5B-A7A652FFCBBB.
    void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!library) { fprintf(stderr, "%s\n", dlerror()); return 2; }
    auto initialize = reinterpret_cast<Init>(dlsym(library, "IC_StaticInit"));
    Dl_info info{};
    if (!initialize || !dladdr(reinterpret_cast<void *>(initialize), &info)
        || !inspectedUUID(static_cast<const mach_header_64 *>(info.dli_fbase))) {
        fprintf(stderr, "Refusing uninspected ImageCore UUID\n"); return 2;
    }
    const auto base = reinterpret_cast<uintptr_t>(info.dli_fbase);
    int status = 1;
    try {
        if (initialize()) { fprintf(stderr, "IC_StaticInit failed\n"); return 1; }
        auto operation = reinterpret_cast<Resize>(base + (floating ? 0x61e214 : 0x61eb88));
        operation(&source, &destination);
        bool unchanged = memcmp(input.data(), originalInput.data(), input.size() * sizeof(Sample)) == 0;
        bool guarded = memcmp(output.data(), originalOutput.data(), 64) == 0
            && memcmp(result + outputCount, originalOutput.data() + guardElements + outputCount, 64) == 0;
        bool tilesUnchanged = memcmp(&source, &originalSourceTile, sizeof(Tile)) == 0
            && memcmp(&destination, &originalDestinationTile, sizeof(Tile)) == 0;
        if (!unchanged || !guarded || !tilesUnchanged) {
            fprintf(stderr, "Native resize changed input/tile or output guards\n"); return 1;
        }
        FILE *file = fopen(argv[4], "wbx");
        if (!file) { fprintf(stderr, "Cannot create exclusive output: %s\n", strerror(errno)); return 2; }
        bool written = fwrite(result, sizeof(Sample), outputCount, file) == outputCount;
        if (fclose(file)) written = false;
        status = written ? 0 : 1;
    } catch (...) { fprintf(stderr, "Original ICPP resize threw an exception\n"); }
    if (!status) {
        const auto cpuMask = *reinterpret_cast<const uint64_t *>(base + 0x20cafe8);
        printf("resize-%s %dx%d->%dx%d halo=1 input=unchanged guards=unchanged cpu=0x%llx\n",
               floating ? "float" : "rgb16", width, height, destinationWidth, destinationHeight,
               static_cast<unsigned long long>(cpuMask));
    }
    return status;
}

int main(int argc, char **argv) {
    if (argc != 9 || (strcmp(argv[2], "float") && strcmp(argv[2], "rgb16"))) {
        fprintf(stderr, "Usage: %s ImageCore float|rgb16 padded.input.le exclusive.output.le srcW srcH dstW dstH\n", argv[0]);
        return 2;
    }
    int width, height, destinationWidth, destinationHeight;
    if (!dimension(argv[5], width) || !dimension(argv[6], height)
        || !dimension(argv[7], destinationWidth) || !dimension(argv[8], destinationHeight)) {
        fprintf(stderr, "Dimensions must be integers in 1...1024\n"); return 2;
    }
    if (!strcmp(argv[2], "float")) return resize<float>(argv, width, height, destinationWidth, destinationHeight);
    return resize<uint16_t>(argv, width, height, destinationWidth, destinationHeight);
}
