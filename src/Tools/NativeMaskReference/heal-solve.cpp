// Fixed synthetic arrays for the original Heal diffusion and zone math.
#include <dlfcn.h>
#include <mach-o/loader.h>
#include <sys/resource.h>
#include <unistd.h>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>

#if !defined(__aarch64__) || defined(__arm64e__)
#error "Requires the inspected arm64 ABI, not arm64e"
#endif

static void require(bool check, const char *message) {
    if (!check) { std::fprintf(stderr, "%s\n", message); std::exit(1); }
}

static bool isPinned(const mach_header_64 *header) {
    const uint8_t uuid[] = {0xdf,0xac,0xe8,0xcc,0x18,0x9a,0x35,0x59,0xbf,0x5b,0xa7,0xa6,0x52,0xff,0xcb,0xbb};
    if (!header || header->magic != MH_MAGIC_64 || header->cputype != CPU_TYPE_ARM64 ||
        header->sizeofcmds > 1024 * 1024) return false;
    const auto *p = reinterpret_cast<const uint8_t *>(header + 1);
    size_t remaining = header->sizeofcmds;
    bool found = false;
    for (uint32_t i = 0; i < header->ncmds; ++i) {
        if (remaining < sizeof(load_command)) return false;
        const auto *command = reinterpret_cast<const load_command *>(p);
        if (command->cmdsize < sizeof(load_command) || command->cmdsize > remaining ||
            command->cmdsize % 8) return false;
        if (command->cmd == LC_UUID) {
            if (found || command->cmdsize != sizeof(uuid_command) ||
                std::memcmp(reinterpret_cast<const uuid_command *>(p)->uuid, uuid, sizeof(uuid))) return false;
            found = true;
        }
        p += command->cmdsize;
        remaining -= command->cmdsize;
    }
    return found && !remaining;
}

// The optimized local entry uses x0 for the result slot and stores one
// new[] pointer there (0x1280bd8..0x1280c08). Inputs are x1/x2 and w3/w4.
using Solve = void (*)(float **, const float *, const float *, int32_t, int32_t);

static void emitBits(const float *values, int count) {
    std::printf("[");
    for (int i = 0; i < count; ++i) {
        uint32_t bits;
        std::memcpy(&bits, values + i, sizeof(bits));
        std::printf("%s%u", i ? "," : "", bits);
    }
    std::printf("]");
}

struct ZoneBlock {
    uint16_t reserved, first, second, third;
    uint8_t firstWeights[4], secondWeights[4];
};
struct ZoneWeights { float first, second, third; };
struct Tile {
    void *pixels;
    int64_t stride;
    int32_t width, height, format, reserved;
};
static_assert(sizeof(ZoneBlock) == 16 && sizeof(ZoneWeights) == 12 && sizeof(Tile) == 32);
static_assert(offsetof(ZoneBlock, firstWeights) == 8 && offsetof(Tile, format) == 24);
using Weights = ZoneWeights (*)(ZoneBlock, int32_t, int32_t, float, float, float,
                                const ZoneBlock *, int32_t, int32_t, int32_t);
using Resize = void (*)(const Tile *, Tile *);

static void captureZones(uintptr_t base) {
    uint32_t instruction;
    constexpr uintptr_t weightsOffset = 0x1395414, resizeOffset = 0x61dfa0;
    std::memcpy(&instruction, reinterpret_cast<const void *>(base + weightsOffset), sizeof(instruction));
    require(instruction == 0xd10403ff, "unexpected original zone weight entry");
    const auto weights = reinterpret_cast<Weights>(base + weightsOffset);
    std::memcpy(&instruction, reinterpret_cast<const void *>(base + resizeOffset), sizeof(instruction));
    require(instruction == 0xd10383ff, "unexpected original Gray8 resize entry");
    const auto resize = reinterpret_cast<Resize>(base + resizeOffset);
    const ZoneBlock full = {0,10000,0,0,{255,255,255,255},{0,0,0,0}};
    const ZoneBlock empty = {0,0,0,0,{255,255,255,255},{0,0,0,0}};
    ZoneBlock map[25];
    for (int i = 0; i < 25; ++i) {
        const int x = i % 5, y = i / 5;
        map[i] = (x >= 1 && x <= 2 && y >= 1 && y <= 2) ? full : empty;
    }
    const int points[][2] = {{4,4},{5,4},{5,5},{11,11},{12,11},{6,10}};
    std::printf("{\"case\":\"render-weights\",\"points\":[");
    for (size_t i = 0; i < sizeof(points) / sizeof(points[0]); ++i) {
        const int x = points[i][0], y = points[i][1], bx = x / 4, by = y / 4;
        const ZoneBlock &block = map[by * 5 + bx];
        const auto result = weights(block, bx, by, float(x), float(y), 1.0f, map, 5, 5, 5);
        const float repair = block.first == 10000 ? result.first : 0;
        std::printf("%s[%d,%d,%.9g]", i ? "," : "", x, y, repair);
    }
    std::printf("]}\n");

    // Mask of a cropped 3x2-block zone, one hole in the first row.
    // GetZoneMask's CImageBuffer has a two-pixel zero halo before the
    // bilinear call. Stride is 6 active bytes plus four halo bytes.
    uint8_t half[80] = {}, output[96] = {};
    uint8_t *interior = half + 2 * 10 + 2;
    for (int y = 0; y < 4; ++y) for (int x = 0; x < 6; ++x)
        interior[y * 10 + x] = (y < 2 && x >= 2 && x < 4) ? 0 : 255;
    const Tile src = {interior, 10, 6, 4, 12, 0};
    Tile dst = {output, 12, 12, 8, 12, 0};
    resize(&src, &dst);
    std::printf("{\"case\":\"analysis-resize\",\"width\":12,\"height\":8,\"gray8\":\"");
    for (uint8_t value : output) std::printf("%02x", unsigned(value));
    std::printf("\"}\n");
}

template<size_t N>
static void capture(Solve solve, int32_t width, int32_t height, const float (&obs)[N], const float (&conf)[N]) {
    const int count = width * height;
    require(size_t(count) == N, "bad synthetic dimensions");
    float *result = nullptr;
    solve(&result, obs, conf, width, height);
    std::unique_ptr<float[]> out(result);
    require(out != nullptr, "no original result");
    std::printf("{\"width\":%d,\"height\":%d,\"observations\":", width, height);
    emitBits(obs, count);
    std::printf(",\"confidence\":");
    emitBits(conf, count);
    std::printf(",\"solution\":");
    emitBits(out.get(), count);
    std::printf("}\n");
}

int main(int argc, char **argv) {
    const bool zone = argc == 3 && std::strcmp(argv[2], "zone") == 0;
    require((argc == 2 || zone) && argv[1][0] == '/', "Usage: heal-solve /absolute/path/to/original/ImageCore [zone]");
    const rlimit core = {0, 0}, cpu = {10, 10};
    require(!setrlimit(RLIMIT_CORE, &core) && !setrlimit(RLIMIT_CPU, &cpu), "resource limits");
    alarm(15);
    void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    require(library != nullptr, "ImageCore load failed");
    const void *anchor = dlsym(library, "IC_StaticInit");
    Dl_info info = {};
    require(anchor && dladdr(anchor, &info) && isPinned(static_cast<const mach_header_64 *>(info.dli_fbase)),
            "requires the inspected arm64 ImageCore UUID");
    const uintptr_t base = reinterpret_cast<uintptr_t>(info.dli_fbase);
    require(reinterpret_cast<uintptr_t>(anchor) - base == 0x11bac24, "unexpected ImageCore slide");
    if (zone) {
        captureZones(base);
        return std::fflush(stdout) || std::ferror(stdout);
    }
    constexpr uintptr_t solverOffset = 0x1280ba8;
    uint32_t instruction;
    std::memcpy(&instruction, reinterpret_cast<const void *>(base + solverOffset), sizeof(instruction));
    require(instruction == 0xd10283ff, "unexpected original solver entry");
    const auto solve = reinterpret_cast<Solve>(base + solverOffset);
    capture(solve, 2, 2, {1.25f, -0.25f, 0.5f, -0.75f}, {1.0f, 0.0f, 0.25f, 0.8f});
    capture(solve, 5, 3,
            {0.7f,0.0f,-0.4f,0.0f,0.5f, 1.25f,-0.4f,0.0f,0.9f,0.0f, -1.0f,0.0f,0.5f,0.0f,0.3f},
            {1.0f,0.0f,0.3f,0.0f,0.7f, 0.3f,0.6f,0.0f,0.8f,0.0f, 0.9f,0.0f,0.5f,0.0f,0.1f});
    capture(solve, 1, 4, {0.8f, -0.2f, -0.3f, 0.0f}, {1.0f, 0.0f, 0.4f, 0.0f});
    return std::fflush(stdout) || std::ferror(stdout);
}
