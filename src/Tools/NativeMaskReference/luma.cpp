// Synthetic RGB16 -> native Luma Range oracle. No document, GUI or RAW pipeline.
// Private calls require the inspected arm64 ImageCore LC_UUID.
#include <dlfcn.h>
#include <mach-o/loader.h>
#include <cerrno>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <set>
#include <shared_mutex>
#include <vector>

#if !defined(__aarch64__) && !defined(__arm64__)
#error "Requires the inspected arm64 ImageCore ABI"
#endif

struct alignas(16) Buffer { uint8_t storage[0xb8]; };
struct Parameters { float start, end, falloffStart, falloffEnd, radius, sensitivity; uint8_t inverted, padding[3]; };
static_assert(sizeof(Parameters) == 28, "Luma Range ABI");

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

static bool readExact(const char *path, void *bytes, size_t count) {
    FILE *file = fopen(path, "rb");
    if (!file) return false;
    bool ok = fread(bytes, 1, count, file) == count && fgetc(file) == EOF && !ferror(file);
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

#define LOAD(name, type) auto name = reinterpret_cast<type>(dlsym(library, #name)); \
    if (!name) { fprintf(stderr, "Missing %s\n", #name); return 2; }
#define REQUIRE(call) do { int code = (call); if (code) { \
    fprintf(stderr, "%s failed: %d\n", #call, code); return 1; } } while (0)

int main(int argc, char **argv) {
    if (argc < 9 || argc > 10) {
        fprintf(stderr, "Usage: %s ImageCore draw|compute|scalar|simd4|load rgb16.bin|input.comask width height parameters.bin output.comask output.gray8 [uuid=UUID]\n", argv[0]);
        return 2;
    }
    bool loadMode = !strcmp(argv[2], "load");
    bool computeMode = !strcmp(argv[2], "compute");
    bool drawMode = !strcmp(argv[2], "draw") || loadMode || computeMode, scalarMode = !strcmp(argv[2], "scalar");
    if (!drawMode && !scalarMode && strcmp(argv[2], "simd4")) return 2;
    const char *selection = nullptr;
    if (argc == 10) {
        if (!loadMode || strncmp(argv[9], "uuid=", 5) || strlen(argv[9] + 5) != 36) return 2;
        selection = argv[9] + 5;
        for (size_t i = 0; i < 36; ++i) {
            char c = selection[i];
            if (i == 8 || i == 13 || i == 18 || i == 23) { if (c != '-') return 2; }
            else if (!((c >= '0' && c <= '9') || (c >= 'A' && c <= 'F') || (c >= 'a' && c <= 'f'))) return 2;
        }
    }
    char *end;
    errno = 0;
    long width = strtol(argv[4], &end, 10);
    if (errno || end == argv[4] || *end || width < 1 || width > 4096) return 2;
    long height = strtol(argv[5], &end, 10);
    if (errno || end == argv[5] || *end || height < 1 || height > 4096 || width * height > 4 * 1024 * 1024) return 2;
    if (!drawMode && !scalarMode && width < 4) return 2;
    Parameters parameters{};
    std::vector<uint16_t> guide(static_cast<size_t>(width * height) * 3);
    if ((!loadMode && !readExact(argv[3], guide.data(), guide.size() * sizeof(uint16_t))) ||
        !readExact(argv[6], &parameters, sizeof(parameters))) return 2;
    const float values[] = {parameters.start, parameters.end, parameters.falloffStart,
                            parameters.falloffEnd, parameters.radius, parameters.sensitivity};
    for (float value : values) if (!std::isfinite(value)) return 2;
    if (parameters.inverted > 1) return 2;
    if (computeMode && (parameters.radius < 0 || parameters.radius > 300 ||
                        parameters.sensitivity < 0 || parameters.sensitivity > 100)) return 2;
    void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!library) { fprintf(stderr, "%s\n", dlerror()); return 2; }
    using Init = int (*)();
    using Create = int (*)(uint32_t, uint32_t, uint32_t *);
    using Free = int (*)(uint32_t);
    using SetData = int (*)(uint32_t, uint32_t, uint64_t, const void *);
    using GetParameters = int (*)(uint32_t, Parameters *);
    using Save = int (*)(uint64_t *, void **, uint32_t, uint32_t);
    using SaveFree = int (*)(void *);
    using Load = int (*)(uint64_t, void *, uint32_t *, uint32_t);
    using Next = int (*)(uint32_t, uint32_t *);
    using GetData = int (*)(uint32_t, uint32_t, uint64_t *, uint64_t, void *);
    LOAD(IC_StaticInit, Init);
    Dl_info info{};
    if (!dladdr(reinterpret_cast<void *>(IC_StaticInit), &info) ||
        !inspectedUUID(reinterpret_cast<const mach_header_64 *>(info.dli_fbase))) return 2;
    LOAD(IC_MaskCreate, Create);
    LOAD(IC_MaskFree, Free);
    LOAD(IC_MaskSetDataBlock64, SetData);
    LOAD(IC_MaskRangeLumaGet, GetParameters);
    LOAD(IC_MaskSave64, Save);
    LOAD(IC_MaskSaveFree, SaveFree);
    LOAD(IC_MaskLoad64, Load);
    LOAD(IC_GetNextMask, Next);
    LOAD(IC_MaskGetDataBlock64, GetData);
    REQUIRE(IC_StaticInit());
    uintptr_t base = reinterpret_cast<uintptr_t>(info.dli_fbase);
    auto construct = reinterpret_cast<void (*)(Buffer *)>(base + 0x11b230c);
    auto destruct = reinterpret_cast<void (*)(Buffer *)>(base + 0x11b27a0);
    auto reference = reinterpret_cast<void (*)(Buffer *, int, int, int, int64_t, uint8_t *, bool)>(base + 0x11b4c2c);
    Buffer rgb{}, output{};
    construct(&rgb); construct(&output);
    struct Buffers { Buffer *rgb, *output; void (*destruct)(Buffer *);
        ~Buffers() { destruct(output); destruct(rgb); } } buffers{&rgb, &output, destruct};
    reference(&rgb, static_cast<int>(width), static_cast<int>(height), 3, width * 6,
              reinterpret_cast<uint8_t *>(guide.data()), false);
    std::vector<uint8_t> pixels(static_cast<size_t>(width * height));
    if (!drawMode) {
        reference(&output, static_cast<int>(width), static_cast<int>(height), 12, width, pixels.data(), false);
        using Compute = void (*)(const Buffer *, Buffer *, int, int, int, int, const Parameters *);
        reinterpret_cast<Compute>(base + (scalarMode ? 0x127b574 : 0x127af7c))(
            &rgb, &output, 0, static_cast<int>(width), 0, static_cast<int>(height), &parameters);
    } else {
        uint32_t handle = 0;
        struct Masks { Free free; std::set<uint32_t> handles;
            ~Masks() { for (auto handle : handles) free(handle); } } owned{IC_MaskFree, {}};
        if (loadMode) {
            FILE *file = fopen(argv[3], "rb");
            if (!file) return 2;
            if (fseek(file, 0, SEEK_END)) { fclose(file); return 2; }
            long size = ftell(file);
            if (size < 1 || size > 64 * 1024 * 1024 || fseek(file, 0, SEEK_SET)) { fclose(file); return 2; }
            fclose(file);
            std::vector<uint8_t> archive(static_cast<size_t>(size));
            if (!readExact(argv[3], archive.data(), archive.size())) return 2;
            uint32_t candidate = 0;
            REQUIRE(IC_MaskLoad64(archive.size(), archive.data(), &candidate, 0));
            while (candidate) {
                if (owned.handles.size() >= 65536 || !owned.handles.insert(candidate).second) return 1;
                char id[37]{};
                uint64_t length = 0;
                REQUIRE(IC_MaskGetDataBlock64(candidate, 0, &length, 36, id));
                if (!selection || (length == 36 && !memcmp(id, selection, 36))) {
                    // Without a UUID, only an unambiguous single-root pack is accepted.
                    if (handle || length != 36) return 1;
                    handle = candidate;
                }
                uint32_t next = 0;
                REQUIRE(IC_GetNextMask(candidate, &next));
                candidate = next;
            }
            if (!handle) return 1;
        } else {
            REQUIRE(IC_MaskCreate(static_cast<uint32_t>(width), static_cast<uint32_t>(height), &handle));
            owned.handles.insert(handle);
        }
        const char *id = "11111111-1111-4111-8111-111111111111";
        if (!loadMode) REQUIRE(IC_MaskSetDataBlock64(handle, 0, 36, id));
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
        auto draw = getDraw(manager, handle);
        if (!draw) return 1;
        using Make = int (*)(void *, const Parameters *, const Buffer *);
        if (!loadMode) REQUIRE(reinterpret_cast<Make>(base + 0x1257160)(draw.get(), &parameters, &rgb));
        if (computeMode) {
            // Transcribe IC_MaskRangeLumaCompute after ProcessHighresImage, not
            // a substitute guide/settings object for that public entry point.
            using Copy = uint32_t (*)(void *, uint32_t, int, int, bool);
            using Fast = int (*)(void *, const void *, float);
            using Refine = int (*)(void *, const Buffer *, const void *, const void *, const void *, bool);
            auto copy = reinterpret_cast<Copy>(base + 0x126cc94);
            auto fast = reinterpret_cast<Fast>(base + 0x12596a0);
            auto nextDraw = [&]() -> std::shared_ptr<void> {
                uint32_t next = copy(manager, handle, 0, 0, false);
                if (!next || !owned.handles.insert(next).second) return {};
                handle = next;
                return getDraw(manager, handle);
            };
            float amount = parameters.sensitivity * -0.01f;
            amount = amount + 1.0f;
            amount = amount * 0.1f;
            float sigma = parameters.radius * amount;
            if (sigma > 0.01f) {
                auto destination = nextDraw();
                if (!destination) return 1;
                REQUIRE(fast(destination.get(), draw.get(), sigma));
                draw = destination;
            }
            if (parameters.radius > 0.01f) {
                auto destination = nextDraw();
                if (!destination) return 1;
                if (parameters.sensitivity < 0.5f) REQUIRE(fast(destination.get(), draw.get(), parameters.radius * 1.25f));
                else {
                    float exponent = parameters.sensitivity / -50.0f;
                    exponent = exponent + 1.0f;
                    exponent = exponent * 6.0f;
                    float baseNoise = exp2f(exponent) * 4096.0f;
                    float epsilon = exp2f(-parameters.sensitivity) * 1000000.0f;
                    epsilon = std::fmax(32.0f, epsilon + baseNoise);
                    float settings[2] = {parameters.radius, epsilon};
                    REQUIRE(reinterpret_cast<Refine>(base + 0x125a7cc)(destination.get(), &rgb, draw.get(), settings, nullptr, false));
                }
                draw = destination;
            }
            using Type = void (*)(void *, uint32_t);
            using Set = int (*)(void *, const Parameters *);
            reinterpret_cast<Type>(base + 0x1256efc)(draw.get(), 257);
            REQUIRE(reinterpret_cast<Set>(base + 0x1260a24)(draw.get(), &parameters));
        }
        int32_t actualWidth = 0, actualHeight = 0;
        memcpy(&actualWidth, static_cast<uint8_t *>(draw.get()) + 4, sizeof(actualWidth));
        memcpy(&actualHeight, static_cast<uint8_t *>(draw.get()) + 8, sizeof(actualHeight));
        if (actualWidth != width || actualHeight != height) return 1;
        Parameters restored{};
        REQUIRE(IC_MaskRangeLumaGet(handle, &restored));
        if (memcmp(&restored, &parameters, sizeof(parameters))) return 1;
        {
            std::shared_lock<std::shared_mutex> lock(*reinterpret_cast<std::shared_mutex *>(static_cast<uint8_t *>(draw.get()) + 0x28));
            using GetRect = void (*)(const void *, const int *, void *, uint32_t);
            int rectangle[4] = {0, static_cast<int>(width), 0, static_cast<int>(height)};
            reinterpret_cast<GetRect>(base + 0x124b888)(draw.get(), rectangle, pixels.data(), static_cast<uint32_t>(width));
        }
        uint64_t size = 0;
        void *allocation = nullptr;
        REQUIRE(IC_MaskSave64(&size, &allocation, handle, 0));
        bool written = writeExclusive(argv[7], allocation, size);
        REQUIRE(IC_MaskSaveFree(allocation));
        if (!written) return 1;
    }
    if (!writeExclusive(argv[8], pixels.data(), pixels.size())) return 1;
    printf("luma=%s width=%ld height=%ld\n", argv[2], width, height);
    // ImageCore remains loaded until process exit (global C2PA threads).
    return 0;
}
