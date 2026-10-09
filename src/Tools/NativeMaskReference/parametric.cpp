// Optional isolated oracle: original gradient creation/checking and Gray8 samples.
// ConstantFill calls the UUID-gated private method on a manager-owned buffer,
// since exported IC_MaskFill produces a drawing. No user documents are opened.
// check-* loads argv[6] read-only; only argv[7] is exclusively created.
#include <dlfcn.h>
#include <mach-o/loader.h>
#include <algorithm>
#include <cerrno>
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

static bool write(const char *path, const uint8_t *bytes, size_t size) {
    FILE *file = fopen(path, "wbx");
    if (!file) return false;
    bool ok = fwrite(bytes, 1, size, file) == size;
    if (fclose(file)) ok = false;
    return ok;
}

static bool read(const char *path, std::vector<uint8_t> &bytes) {
    FILE *file = fopen(path, "rb");
    if (!file) return false;
    bool ok = fread(bytes.data(), 1, bytes.size(), file) == bytes.size() && fgetc(file) == EOF && !ferror(file);
    fclose(file);
    return ok;
}

static bool readArchive(const char *path, std::vector<uint8_t> &bytes) {
    FILE *file = fopen(path, "rb");
    if (!file) return false;
    bool ok = false;
    if (!fseek(file, 0, SEEK_END)) {
        long length = ftell(file);
        if (length > 0 && length <= 64 * 1024 * 1024 && !fseek(file, 0, SEEK_SET)) {
            bytes.resize(static_cast<size_t>(length));
            ok = fread(bytes.data(), 1, bytes.size(), file) == bytes.size() &&
                 fgetc(file) == EOF && !ferror(file);
        }
    }
    if (fclose(file)) ok = false;
    return ok;
}

static bool validUUID(const char *uuid) {
    if (strlen(uuid) != 36) return false;
    for (size_t i = 0; i < 36; ++i) {
        if (i == 8 || i == 13 || i == 18 || i == 23) {
            if (uuid[i] != '-') return false;
        } else if (!((uuid[i] >= '0' && uuid[i] <= '9') ||
                     (uuid[i] >= 'a' && uuid[i] <= 'f') ||
                     (uuid[i] >= 'A' && uuid[i] <= 'F'))) return false;
    }
    return true;
}

struct LoadedRoots {
    int (*freeMask)(uint32_t);
    std::set<uint32_t> handles;
    ~LoadedRoots() { for (uint32_t handle : handles) freeMask(handle); }
};

#define LOAD(name, type) auto name = reinterpret_cast<type>(dlsym(library, #name)); \
    if (!name) { fprintf(stderr, "Missing %s\n", #name); return 2; }
#define REQUIRE(call) do { int code = (call); if (code) { \
    fprintf(stderr, "%s failed: %d\n", #call, code); return 1; } } while (0)

int main(int argc, char **argv) {
    if (argc < 8 || argc > 11) {
        fprintf(stderr, "Usage: %s ImageCore linear|radial|constant width height parameters.bin output.comask output.gray8 [samples] [seed=UInt32]\n"
                        "       %s ImageCore check-linear|check-radial|check-constant width height expectedparams.bin input.comask output.gray8 [samples] [seed=UInt32] [uuid=UUID]\n",
                argv[0], argv[0]);
        return 2;
    }
    bool samples = false, overrideSeed = false;
    uint32_t requestedSeed = 0;
    const char *requestedUUID = nullptr;
    for (int i = 8; i < argc; ++i) {
        if (!strcmp(argv[i], "samples") && !samples) samples = true;
        else if (!strncmp(argv[i], "seed=", 5) && !overrideSeed) {
            char *end;
            errno = 0;
            unsigned long long value = strtoull(argv[i] + 5, &end, 10);
            if (errno || end == argv[i] + 5 || *end || value > UINT32_MAX) return 2;
            requestedSeed = static_cast<uint32_t>(value); overrideSeed = true;
        } else if (!strncmp(argv[i], "uuid=", 5) && !requestedUUID && validUUID(argv[i] + 5)) {
            requestedUUID = argv[i] + 5;
        } else return 2;
    }
    const bool check = !strncmp(argv[2], "check-", 6);
    const char *kind = check ? argv[2] + 6 : argv[2];
    const bool linear = !strcmp(kind, "linear"), radial = !strcmp(kind, "radial"), constant = !strcmp(kind, "constant");
    if (!linear && !radial && !constant) return 2;
    if (requestedUUID && !check) return 2;
    char *end;
    errno = 0;
    long width = strtol(argv[3], &end, 10);
    if (errno || end == argv[3] || *end || width < 1 || width > 4096) return 2;
    errno = 0;
    long height = strtol(argv[4], &end, 10);
    if (errno || end == argv[4] || *end || height < 1 || height > 4096) return 2;
    std::vector<uint8_t> parameters(linear ? 20 : (radial ? 32 : 4));
    if (!read(argv[5], parameters)) return 2;
    std::vector<uint8_t> archive;
    if (check && !readArchive(argv[6], archive)) {
        fprintf(stderr, "Cannot read input archive (must be nonempty and <=64 MiB)\n"); return 2;
    }
    void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!library) { fprintf(stderr, "%s\n", dlerror()); return 2; }
    using Init = int (*)();
    using Create = int (*)(uint32_t, uint32_t, uint32_t *);
    using Handle = int (*)(uint32_t);
    using Gradient = int (*)(uint32_t, uint32_t *, const void *);
    using Set = int (*)(uint32_t, uint32_t, uint64_t, const void *);
    using Get = int (*)(uint32_t, uint32_t, uint64_t *, uint64_t, void *);
    using Next = int (*)(uint32_t, uint32_t *);
    using GetParameters = int (*)(uint32_t, void *);
    using IsConstant = int (*)(uint32_t, int *, float *);
    using Save = int (*)(uint64_t *, void **, uint32_t, uint32_t);
    using Load = int (*)(uint64_t, void *, uint32_t *, uint32_t);
    using Free = int (*)(void *);
    using Sample = int (*)(uint32_t, int, int, int *);
    LOAD(IC_StaticInit, Init);
    Dl_info info{};
    if (!dladdr(reinterpret_cast<void *>(IC_StaticInit), &info) ||
        !inspectedUUID(reinterpret_cast<const mach_header_64 *>(info.dli_fbase))) {
        fprintf(stderr, "ImageCore UUID is not the inspected arm64 build\n"); return 2;
    }
    LOAD(IC_MaskCreate, Create);
    LOAD(IC_MaskFree, Handle);
    LOAD(IC_MaskLinearGradientMake, Gradient);
    LOAD(IC_MaskRadialGradientMake, Gradient);
    LOAD(IC_MaskSetDataBlock64, Set);
    LOAD(IC_MaskGetDataBlock64, Get);
    LOAD(IC_GetNextMask, Next);
    LOAD(IC_MaskGetType, Next);
    LOAD(IC_MaskLinearGradientGet, GetParameters);
    LOAD(IC_MaskRadialGradientGet, GetParameters);
    LOAD(IC_MaskIsConstant, IsConstant);
    LOAD(IC_MaskSave64, Save);
    LOAD(IC_MaskSaveFree, Free);
    LOAD(IC_MaskLoad64, Load);
    LOAD(IC_MaskSampleInt, Sample);
    REQUIRE(IC_StaticInit());
    // Shared-pointer return ABI and manager lookup from IC_MaskLinearGradientMake
    // (0x11db674..688); only reached after the LC_UUID check above.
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
    uint32_t source = 0, mask = 0;
    LoadedRoots loadedRoots{IC_MaskFree, {}};
    uint64_t size = 0;
    void *allocation = nullptr;
    if (check) {
        size = archive.size();
        uint32_t candidate = 0;
        REQUIRE(IC_MaskLoad64(size, archive.data(), &candidate, 0));
        while (candidate) {
            if (loadedRoots.handles.size() >= 65536 || !loadedRoots.handles.insert(candidate).second) {
                fprintf(stderr, "Invalid or excessive root chain\n"); return 1;
            }
            char uuid[37]{};
            uint64_t length = 0;
            // IC_MaskGetDataBlock64 (0x11d7fb4..8038) returns the full length,
            // but copies only min(length, capacity); UUID userdata is type 0.
            REQUIRE(IC_MaskGetDataBlock64(candidate, 0, &length, 36, uuid));
            if (!requestedUUID || (length == 36 && !memcmp(uuid, requestedUUID, 36))) {
                if (mask) {
                    fprintf(stderr, "Ambiguous roots; specify a unique uuid=UUID\n"); return 1;
                }
                if (length != 36 || !validUUID(uuid)) {
                    fprintf(stderr, "Invalid root UUID userdata\n"); return 1;
                }
                mask = candidate;
            }
            uint32_t next = 0;
            REQUIRE(IC_GetNextMask(candidate, &next));
            candidate = next;
        }
        if (!mask) {
            fprintf(stderr, "No root matches expected UUID %s\n", requestedUUID ? requestedUUID : "(single root)");
            return 1;
        }
        // Public getters copy all parameter bytes verbatim: linear type 3,
        // 0x11db908..924; radial type 4, 0x11dbd0c..d20. Constant type 1 is
        // returned unchanged by IsConstantLocked (0x125569c..56b0).
        uint32_t type = UINT32_MAX;
        REQUIRE(IC_MaskGetType(mask, &type));
        if (type != (linear ? 3U : (radial ? 4U : 1U))) {
            fprintf(stderr, "Wrong native mask type: %u\n", type); return 1;
        }
        std::vector<uint8_t> actual(parameters.size());
        if (linear) REQUIRE(IC_MaskLinearGradientGet(mask, actual.data()));
        else if (radial) REQUIRE(IC_MaskRadialGradientGet(mask, actual.data()));
        else {
            int isConstant = 0;
            float value = 0;
            REQUIRE(IC_MaskIsConstant(mask, &isConstant, &value));
            if (isConstant != 1) { fprintf(stderr, "Native mask is not constant\n"); return 1; }
            memcpy(actual.data(), &value, sizeof(value));
        }
        if (memcmp(actual.data(), parameters.data(), parameters.size())) {
            fprintf(stderr, "Native parameters differ from expectedparams.bin\n"); return 1;
        }
        auto draw = reinterpret_cast<GetDraw>(base + 0x126c624)(manager, mask);
        if (!draw) return 1;
        auto *mutex = reinterpret_cast<std::shared_mutex *>(static_cast<uint8_t *>(draw.get()) + 0x28);
        std::shared_lock<std::shared_mutex> lock(*mutex);
        // CDrawBuf ctor 0x12494a8..9538 passes width/height to init;
        // init 0x1248fe0..ff4 stores them at +4/+8. GetInfo is NOT dimensions.
        int32_t nativeWidth = 0, nativeHeight = 0;
        memcpy(&nativeWidth, static_cast<const uint8_t *>(draw.get()) + 4, sizeof(nativeWidth));
        memcpy(&nativeHeight, static_cast<const uint8_t *>(draw.get()) + 8, sizeof(nativeHeight));
        if (nativeWidth != width || nativeHeight != height) {
            fprintf(stderr, "Wrong native dimensions: %d x %d, expected %ld x %ld\n",
                    nativeWidth, nativeHeight, width, height); return 1;
        }
    } else {
        REQUIRE(IC_MaskCreate(static_cast<uint32_t>(width), static_cast<uint32_t>(height), &source));
        const char *uuid = "11111111-1111-4111-8111-111111111111";
        REQUIRE(IC_MaskSetDataBlock64(source, 0, strlen(uuid), uuid));
        if (constant) {
            using Constant = int (*)(void *, const void *);
            auto draw = reinterpret_cast<GetDraw>(base + 0x126c624)(manager, source);
            if (!draw) return 1;
            REQUIRE(reinterpret_cast<Constant>(base + 0x1257900)(draw.get(), parameters.data()));
            mask = source; source = 0;
        } else if (linear) REQUIRE(IC_MaskLinearGradientMake(source, &mask, parameters.data()));
        else REQUIRE(IC_MaskRadialGradientMake(source, &mask, parameters.data()));
        if (source) REQUIRE(IC_MaskFree(source));
        REQUIRE(IC_MaskSave64(&size, &allocation, mask, 0));
        REQUIRE(IC_MaskFree(mask));
        archive.assign(static_cast<uint8_t *>(allocation), static_cast<uint8_t *>(allocation) + size);
        REQUIRE(IC_MaskSaveFree(allocation));
        REQUIRE(IC_MaskLoad64(archive.size(), archive.data(), &mask, 0));
    }
    if (overrideSeed) {
        // Isolate quantization from the original parser's transient cache-ID
        // reseeding (MakeLinearGradient 0x1256814..6820, radial 0x125782c..7838).
        // Set the proven field under its real owned mutex before any raster read.
        // Generation native-saves this state; CHECK never saves its input.
        auto draw = reinterpret_cast<GetDraw>(base + 0x126c624)(manager, mask);
        if (!draw) return 1;
        auto *mutex = reinterpret_cast<std::shared_mutex *>(static_cast<uint8_t *>(draw.get()) + 0x28);
        std::unique_lock<std::shared_mutex> lock(*mutex);
        memcpy(static_cast<uint8_t *>(draw.get()) + 0x18c, &requestedSeed, sizeof(requestedSeed));
    }
    if (!check) {
        REQUIRE(IC_MaskSave64(&size, &allocation, mask, 0));
        archive.assign(static_cast<uint8_t *>(allocation), static_cast<uint8_t *>(allocation) + size);
        REQUIRE(IC_MaskSaveFree(allocation));
    }
    std::vector<uint8_t> pixels(static_cast<size_t>(width) * height);
    if (!samples) {
        // A full request is not equivalent to SampleInt repeated: each rectangle
        // resets and advances the procedural dithering sequence differently.
        auto draw = reinterpret_cast<GetDraw>(base + 0x126c624)(manager, mask);
        if (!draw) return 1;
        auto *mutex = reinterpret_cast<std::shared_mutex *>(static_cast<uint8_t *>(draw.get()) + 0x28);
        std::shared_lock<std::shared_mutex> lock(*mutex);
        using GetRect = void (*)(const void *, const int *, void *, uint32_t);
        int rectangle[4] = {0, static_cast<int>(width), 0, static_cast<int>(height)};
        reinterpret_cast<GetRect>(base + 0x124b888)(draw.get(), rectangle, pixels.data(), static_cast<uint32_t>(width));
    } else for (int y = 0; y < height; ++y) for (int x = 0; x < width; ++x) {
        int sample = -1;
        REQUIRE(IC_MaskSampleInt(mask, x, y, &sample));
        if (sample < 0 || sample > 255) return 1;
        pixels[static_cast<size_t>(y) * width + x] = static_cast<uint8_t>(sample);
    }
    if (check) {
        while (!loadedRoots.handles.empty()) {
            auto first = loadedRoots.handles.begin();
            uint32_t handle = *first;
            loadedRoots.handles.erase(first);
            REQUIRE(IC_MaskFree(handle));
        }
    } else REQUIRE(IC_MaskFree(mask));
    if ((!check && !write(argv[6], archive.data(), archive.size())) ||
        !write(argv[7], pixels.data(), pixels.size())) return 1;
    printf("parametric=%s width=%ld height=%ld bytes=%llu pixels=%zu request=%s\n", argv[2], width, height,
           static_cast<unsigned long long>(size), pixels.size(), samples ? "samples" : "full");
    // Leave the library loaded until process exit; it owns global state/threads.
    return 0;
}
