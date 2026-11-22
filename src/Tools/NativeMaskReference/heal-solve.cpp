// Fixed synthetic float arrays for the original Heal diffusion solver.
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
    require(argc == 2 && argv[1][0] == '/', "Usage: heal-solve /absolute/path/to/original/ImageCore");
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
