// Isolated original-engine mask commands; synthetic archives only, never the GUI.
// Every private ABI access is gated by the inspected arm64 ImageCore LC_UUID.
#include <dlfcn.h>
#include <mach-o/loader.h>
#include <cerrno>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <mutex>
#include <set>
#include <shared_mutex>
#include <vector>

#if !defined(__aarch64__) && !defined(__arm64__)
#error "Requires the inspected arm64 ImageCore ABI"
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

static bool readArchive(const char *path, std::vector<uint8_t> &bytes) {
    FILE *file = fopen(path, "rb");
    if (!file) return false;
    bool ok = false;
    if (!fseek(file, 0, SEEK_END)) {
        long size = ftell(file);
        if (size > 0 && size <= 64 * 1024 * 1024 && !fseek(file, 0, SEEK_SET)) {
            bytes.resize(static_cast<size_t>(size));
            ok = fread(bytes.data(), 1, bytes.size(), file) == bytes.size() && fgetc(file) == EOF && !ferror(file);
        }
    }
    if (fclose(file)) ok = false;
    return ok;
}

static bool writeExclusive(const char *path, const uint8_t *bytes, size_t size) {
    FILE *file = fopen(path, "wbx");
    if (!file) return false;
    bool ok = fwrite(bytes, 1, size, file) == size;
    if (fclose(file)) ok = false;
    return ok;
}

static bool validUUID(const char *uuid) {
    if (strlen(uuid) != 36) return false;
    for (size_t i = 0; i < 36; ++i) {
        if (i == 8 || i == 13 || i == 18 || i == 23) {
            if (uuid[i] != '-') return false;
        } else if (!((uuid[i] >= '0' && uuid[i] <= '9') || (uuid[i] >= 'a' && uuid[i] <= 'f') ||
                     (uuid[i] >= 'A' && uuid[i] <= 'F'))) return false;
    }
    return true;
}

struct OwnedMasks {
    int (*freeMask)(uint32_t);
    std::set<uint32_t> handles;
    ~OwnedMasks() { for (auto handle : handles) freeMask(handle); }
};

#define LOAD(name, type) auto name = reinterpret_cast<type>(dlsym(library, #name)); \
    if (!name) { fprintf(stderr, "Missing %s\n", #name); return 2; }
#define REQUIRE(call) do { int code = (call); if (code) { \
    fprintf(stderr, "%s failed: %d\n", #call, code); return 1; } } while (0)

int main(int argc, char **argv) {
    if (argc < 6 || argc > 9) {
        fprintf(stderr, "Usage: %s ImageCore invert|fill|clear|rasterize|fast input.comask output.comask output.gray8 [uuid=UUID] [seed=UInt32] [radius=Float]\n", argv[0]);
        return 2;
    }
    const char *symbol = !strcmp(argv[2], "invert") ? "IC_MaskInvert" :
                         !strcmp(argv[2], "fill") ? "IC_MaskFill" :
                         !strcmp(argv[2], "clear") ? "IC_MaskClear" :
                         !strcmp(argv[2], "rasterize") ? "IC_MaskRasterize" : nullptr;
    bool fast = !strcmp(argv[2], "fast");
    if (!symbol && !fast) return 2;
    const char *uuid = nullptr;
    bool overrideSeed = false;
    uint32_t seed = 0;
    float radius = -1;
    for (int i = 6; i < argc; ++i) {
        if (!strncmp(argv[i], "uuid=", 5) && !uuid && validUUID(argv[i] + 5)) uuid = argv[i] + 5;
        else if (!strncmp(argv[i], "seed=", 5) && !overrideSeed) {
            char *end;
            errno = 0;
            unsigned long long value = strtoull(argv[i] + 5, &end, 10);
            if (errno || end == argv[i] + 5 || *end || value > UINT32_MAX) return 2;
            seed = static_cast<uint32_t>(value); overrideSeed = true;
        } else if (fast && !strncmp(argv[i], "radius=", 7) && radius < 0) {
            char *end;
            errno = 0;
            radius = strtof(argv[i] + 7, &end);
            if (errno || end == argv[i] + 7 || *end || !std::isfinite(radius) || radius < 0 || radius > 375) return 2;
        } else return 2;
    }
    if (fast && radius < 0) return 2;
    std::vector<uint8_t> archive;
    if (!readArchive(argv[3], archive)) return 2;
    void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!library) { fprintf(stderr, "%s\n", dlerror()); return 2; }
    using Init = int (*)();
    using Handle = int (*)(uint32_t);
    using Next = int (*)(uint32_t, uint32_t *);
    using Load = int (*)(uint64_t, void *, uint32_t *, uint32_t);
    using Get = int (*)(uint32_t, uint32_t, uint64_t *, uint64_t, void *);
    using Save = int (*)(uint64_t *, void **, uint32_t, uint32_t);
    using Free = int (*)(void *);
    LOAD(IC_StaticInit, Init);
    Dl_info info{};
    if (!dladdr(reinterpret_cast<void *>(IC_StaticInit), &info) ||
        !inspectedUUID(reinterpret_cast<const mach_header_64 *>(info.dli_fbase))) return 2;
    LOAD(IC_MaskFree, Handle);
    LOAD(IC_MaskLoad64, Load);
    LOAD(IC_MaskGetDataBlock64, Get);
    LOAD(IC_GetNextMask, Next);
    LOAD(IC_MaskGetType, Next);
    LOAD(IC_MaskSave64, Save);
    LOAD(IC_MaskSaveFree, Free);
    auto operation = symbol ? reinterpret_cast<Next>(dlsym(library, symbol)) : nullptr;
    if (symbol && !operation) return 2;
    REQUIRE(IC_StaticInit());
    OwnedMasks owned{IC_MaskFree, {}};
    uint32_t source = 0, candidate = 0;
    REQUIRE(IC_MaskLoad64(archive.size(), archive.data(), &candidate, 0));
    while (candidate) {
        if (owned.handles.size() >= 65536 || !owned.handles.insert(candidate).second) return 1;
        char id[37]{};
        uint64_t length = 0;
        REQUIRE(IC_MaskGetDataBlock64(candidate, 0, &length, 36, id));
        if (!uuid || (length == 36 && !memcmp(id, uuid, 36))) {
            if (source || length != 36 || !validUUID(id)) return 1;
            source = candidate;
        }
        uint32_t next = 0;
        REQUIRE(IC_GetNextMask(candidate, &next));
        candidate = next;
    }
    if (!source) return 1;
    // Manager lookup / shared_ptr ABI from IC_MaskLinearGradientMake, UUID-gated.
    uintptr_t base = reinterpret_cast<uintptr_t>(info.dli_fbase);
    using Global = std::shared_ptr<void> (*)();
    using GetDraw = std::shared_ptr<void> (*)(void *, uint32_t);
    auto global = reinterpret_cast<Global>(base + 0x110a6ac)();
    if (!global) return 1;
    void *implementation = nullptr, *manager = nullptr;
    memcpy(&implementation, static_cast<uint8_t *>(global.get()) + 0x10, sizeof(void *));
    if (!implementation) return 1;
    memcpy(&manager, static_cast<uint8_t *>(implementation) + 0x510, sizeof(void *));
    if (!manager) return 1;
    auto getDraw = reinterpret_cast<GetDraw>(base + 0x126c624);
    if (overrideSeed) {
        // Override the SOURCE, so the operation's actual seed propagation is tested.
        auto draw = getDraw(manager, source);
        if (!draw) return 1;
        std::unique_lock<std::shared_mutex> lock(*reinterpret_cast<std::shared_mutex *>(static_cast<uint8_t *>(draw.get()) + 0x28));
        memcpy(static_cast<uint8_t *>(draw.get()) + 0x18c, &seed, sizeof(seed));
    }
    uint32_t output = 0;
    int code = 0;
    if (fast) {
        // Exactly IC_MaskRangeLumaCompute's copy(false) -> FeatherFast call,
        // with real manager-owned CDrawBuf objects and initialized mutexes.
        using Copy = uint32_t (*)(void *, uint32_t, int, int, bool);
        output = reinterpret_cast<Copy>(base + 0x126cc94)(manager, source, 0, 0, false);
        if (!output || output == source) return 1;
        owned.handles.insert(output);
        auto input = getDraw(manager, source), destination = getDraw(manager, output);
        if (!input || !destination) return 1;
        using Fast = int (*)(void *, const void *, float);
        code = reinterpret_cast<Fast>(base + 0x12596a0)(destination.get(), input.get(), radius);
    } else code = operation(source, &output);
    if (output) owned.handles.insert(output);
    if (code) { fprintf(stderr, "%s failed: %d\n", fast ? "FeatherFast" : symbol, code); return 1; }
    if (!output || output == source) return 1;
    uint32_t type = UINT32_MAX;
    REQUIRE(IC_MaskGetType(output, &type));
    auto draw = getDraw(manager, output);
    if (!draw) return 1;
    int32_t width = 0, height = 0;
    std::vector<uint8_t> pixels;
    {
        std::shared_lock<std::shared_mutex> lock(*reinterpret_cast<std::shared_mutex *>(static_cast<uint8_t *>(draw.get()) + 0x28));
        memcpy(&width, static_cast<const uint8_t *>(draw.get()) + 4, sizeof(width));
        memcpy(&height, static_cast<const uint8_t *>(draw.get()) + 8, sizeof(height));
        if (width < 1 || height < 1 || static_cast<uint64_t>(width) * height > 64 * 1024 * 1024) return 1;
        pixels.resize(static_cast<size_t>(width) * height);
        using GetRect = void (*)(const void *, const int *, void *, uint32_t);
        int rectangle[4] = {0, width, 0, height};
        reinterpret_cast<GetRect>(base + 0x124b888)(draw.get(), rectangle, pixels.data(), static_cast<uint32_t>(width));
    }
    uint64_t size = 0;
    void *allocation = nullptr;
    REQUIRE(IC_MaskSave64(&size, &allocation, output, 0));
    archive.assign(static_cast<uint8_t *>(allocation), static_cast<uint8_t *>(allocation) + size);
    REQUIRE(IC_MaskSaveFree(allocation));
    if (!writeExclusive(argv[4], archive.data(), archive.size()) ||
        !writeExclusive(argv[5], pixels.data(), pixels.size())) return 1;
    printf("operation=%s type=%u width=%d height=%d bytes=%llu\n", argv[2], type, width, height,
           static_cast<unsigned long long>(size));
    // Leave ImageCore loaded until exit: it owns global C2PA state/threads.
    return 0;
}
