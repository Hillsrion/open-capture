// Isolated native composition oracle. Synthetic archives, no GUI/documents.
// All private manager/readback ABI is gated by the inspected arm64 LC_UUID.
#include <dlfcn.h>
#include <mach-o/loader.h>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <map>
#include <memory>
#include <set>
#include <shared_mutex>
#include <string>
#include <vector>

#if !defined(__aarch64__) && !defined(__arm64__)
#error "Requires inspected arm64 ImageCore"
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

static bool validUUID(const char *uuid) {
    if (strlen(uuid) != 36) return false;
    for (size_t i = 0; i < 36; ++i) {
        char c = uuid[i];
        if (i == 8 || i == 13 || i == 18 || i == 23) { if (c != '-') return false; }
        else if (!((c >= '0' && c <= '9') || (c >= 'A' && c <= 'F') || (c >= 'a' && c <= 'f'))) return false;
    }
    return true;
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

static bool writeExclusive(const char *path, const void *bytes, size_t count) {
    FILE *file = fopen(path, "wbx");
    if (!file) return false;
    bool ok = fwrite(bytes, 1, count, file) == count;
    if (fclose(file)) ok = false;
    return ok;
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
    bool build = argc >= 3 && !strcmp(argv[2], "build");
    bool load = argc >= 3 && !strcmp(argv[2], "load");
    bool list = argc >= 3 && !strcmp(argv[2], "list");
    if ((!build && !load && !list) || (load && argc != 7) ||
        (list && argc != 4) ||
        (build && (argc < 9 || argc > 71 || (argc - 7) % 2)) || (!list && !validUUID(argv[6]))) {
        fprintf(stderr, "Usage: %s ImageCore load input.comask output.comask output.gray8 rootUUID\n"
                        "       %s ImageCore build input.comask output.comask output.gray8 rootUUID childUUID composition16.bin ...\n"
                        "       %s ImageCore list input.comask\n", argv[0], argv[0], argv[0]);
        return 2;
    }
    std::vector<uint8_t> bytes;
    if (!readArchive(argv[3], bytes)) return 2;
    std::vector<std::array<uint8_t, 16>> compositions;
    if (build) {
        std::set<std::string> ids;
        for (int i = 7; i < argc; i += 2) {
            if (!validUUID(argv[i]) || !strcmp(argv[i], argv[6]) || !ids.insert(argv[i]).second) return 2;
            std::vector<uint8_t> data;
            if (!readArchive(argv[i + 1], data) || data.size() != 16 || data[0] > 1) return 2;
            float opacity;
            memcpy(&opacity, data.data() + 4, sizeof(opacity));
            if (!std::isfinite(opacity)) return 2;
            std::array<uint8_t, 16> record;
            memcpy(record.data(), data.data(), 16);
            compositions.push_back(record);
        }
    }
    void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!library) { fprintf(stderr, "%s\n", dlerror()); return 2; }
    using Init = int (*)();
    using Handle = int (*)(uint32_t);
    using Next = int (*)(uint32_t, uint32_t *);
    using Read = int (*)(uint64_t, void *, uint32_t *, uint32_t);
    using Get = int (*)(uint32_t, uint32_t, uint64_t *, uint64_t, void *);
    using Set = int (*)(uint32_t, uint32_t, uint64_t, const void *);
    using Composition = int (*)(uint32_t, uint32_t *, const void *);
    using CompositionGet = int (*)(uint32_t, void *);
    using Build = int (*)(const uint32_t *, int, uint32_t *);
    using Save = int (*)(uint64_t *, void **, uint32_t, uint32_t);
    using SaveFree = int (*)(void *);
    LOAD(IC_StaticInit, Init);
    Dl_info info{};
    if (!dladdr(reinterpret_cast<void *>(IC_StaticInit), &info) ||
        !inspectedUUID(reinterpret_cast<const mach_header_64 *>(info.dli_fbase))) return 2;
    LOAD(IC_MaskFree, Handle);
    LOAD(IC_MaskLoad64, Read);
    LOAD(IC_GetNextMask, Next);
    LOAD(IC_MaskGetType, Next);
    LOAD(IC_MaskGetDataBlock64, Get);
    LOAD(IC_MaskSetDataBlock64, Set);
    LOAD(IC_MaskCompositionSet, Composition);
    LOAD(IC_MaskCompositionGet, CompositionGet);
    LOAD(IC_MaskCompositeBuild, Build);
    LOAD(IC_MaskSave64, Save);
    LOAD(IC_MaskSaveFree, SaveFree);
    REQUIRE(IC_StaticInit());
    OwnedMasks owned{IC_MaskFree, {}};
    std::map<std::string, uint32_t> roots;
    uint32_t candidate = 0;
    REQUIRE(IC_MaskLoad64(bytes.size(), bytes.data(), &candidate, 0));
    while (candidate) {
        if (owned.handles.size() >= 65536 || !owned.handles.insert(candidate).second) return 1;
        char uuid[37]{};
        uint64_t length = 0;
        REQUIRE(IC_MaskGetDataBlock64(candidate, 0, &length, 36, uuid));
        if (length != 36 || !validUUID(uuid) || !roots.emplace(uuid, candidate).second) return 1;
        uint32_t next = 0;
        REQUIRE(IC_GetNextMask(candidate, &next)); candidate = next;
    }
    if (list) {
        // What the original's loader materializes as selectable handles.
        for (const auto &[uuid, handle] : roots) {
            uint32_t type = UINT32_MAX;
            REQUIRE(IC_MaskGetType(handle, &type));
            printf("%s %u\n", uuid.c_str(), type);
        }
        return 0;
    }
    uint32_t output = 0;
    if (build) {
        std::vector<uint32_t> children;
        for (size_t i = 0; i < compositions.size(); ++i) {
            auto source = roots.find(argv[7 + i * 2]);
            if (source == roots.end()) return 1;
            uint32_t child = 0;
            int code = IC_MaskCompositionSet(source->second, &child, compositions[i].data());
            if (child) owned.handles.insert(child);
            if (code || !child || child == source->second) return 1;
            std::array<uint8_t, 16> actual{};
            REQUIRE(IC_MaskCompositionGet(child, actual.data()));
            if (actual != compositions[i]) return 1;
            children.push_back(child);
        }
        int code = IC_MaskCompositeBuild(children.data(), static_cast<int>(children.size()), &output);
        if (output) owned.handles.insert(output);
        if (code || !output) { fprintf(stderr, "IC_MaskCompositeBuild failed: %d\n", code); return 1; }
        REQUIRE(IC_MaskSetDataBlock64(output, 0, 36, argv[6]));
    } else {
        auto selected = roots.find(argv[6]);
        if (selected == roots.end()) return 1;
        output = selected->second;
    }
    uint32_t type = UINT32_MAX;
    REQUIRE(IC_MaskGetType(output, &type));
    if (build ? type != 255 : (type != 0 && type != 1 && type != 3 && type != 4 && type != 255 && type != 257)) return 1;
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
    auto draw = reinterpret_cast<GetDraw>(base + 0x126c624)(manager, output);
    if (!draw) return 1;
    int32_t width = 0, height = 0;
    std::vector<uint8_t> pixels;
    {
        std::shared_lock<std::shared_mutex> lock(*reinterpret_cast<std::shared_mutex *>(static_cast<uint8_t *>(draw.get()) + 0x28));
        memcpy(&width, static_cast<uint8_t *>(draw.get()) + 4, sizeof(width));
        memcpy(&height, static_cast<uint8_t *>(draw.get()) + 8, sizeof(height));
        if (width < 1 || height < 1 || static_cast<uint64_t>(width) * height > 64 * 1024 * 1024) return 1;
        pixels.resize(static_cast<size_t>(width) * height);
        using GetRect = void (*)(const void *, const int *, void *, uint32_t);
        int rectangle[4] = {0, width, 0, height};
        reinterpret_cast<GetRect>(base + 0x124b888)(draw.get(), rectangle, pixels.data(), static_cast<uint32_t>(width));
    }
    uint64_t size = 0;
    void *allocation = nullptr;
    REQUIRE(IC_MaskSave64(&size, &allocation, output, 0));
    bool written = writeExclusive(argv[4], allocation, size);
    REQUIRE(IC_MaskSaveFree(allocation));
    if (!written || !writeExclusive(argv[5], pixels.data(), pixels.size())) return 1;
    printf("composite=%s width=%d height=%d bytes=%llu\n", argv[2], width, height, static_cast<unsigned long long>(size));
    // ImageCore remains loaded until process exit (global C2PA threads).
    return 0;
}
