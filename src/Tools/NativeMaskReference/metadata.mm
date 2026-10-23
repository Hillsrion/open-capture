// Isolated ORIGINAL ImageProcessing wrapper oracle. Synthetic archives only;
// never launches the GUI or opens user documents/preferences. ARC owns genuine
// ICMaskHandle objects; both inspected arm64 libraries are UUID-gated first.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <mach-o/loader.h>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <set>
#include <vector>

#if !defined(__aarch64__) && !defined(__arm64__)
#error "Requires inspected arm64 libraries"
#endif

@protocol MaskReferenceMethods <NSObject>
- (id)initWithHandle:(uint32_t)value;
- (id)loadMaskWithHandle:(id)handle error:(NSError **)error;
- (id)maskByRemovingAIMetadata:(NSError **)error;
- (id)maskByClearingMask:(NSError **)error;
- (id)maskByRasterizingMask:(NSError **)error;
- (id)maskByInvertingMask:(NSError **)error;
- (id)maskByFillingMask:(NSError **)error;
- (id)handle;
- (uint32_t)rawHandle;
@end

static bool inspected(const void *function, const uint8_t expected[16]) {
    Dl_info info{};
    if (!dladdr(function, &info)) return false;
    const auto *header = static_cast<const mach_header_64 *>(info.dli_fbase);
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

static bool writeExclusive(const char *path, const void *bytes, size_t size) {
    FILE *file = fopen(path, "wbx");
    if (!file) return false;
    bool ok = size == 0 || fwrite(bytes, 1, size, file) == size;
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

static int run(int argc, char **argv) {
    if (argc < 7 || argc > 8) {
        fprintf(stderr, "Usage: %s ImageCore ImageProcessing remove|clear|rasterize|invert|fill input.comask output.comask output.metadata [uuid=UUID]\n", argv[0]);
        return 2;
    }
    const char *requestedUUID = nullptr;
    if (argc == 8) {
        if (strncmp(argv[7], "uuid=", 5)) return 2;
        requestedUUID = argv[7] + 5;
        if (strlen(requestedUUID) != 36 || ![[NSUUID alloc] initWithUUIDString:[NSString stringWithUTF8String:requestedUUID]]) return 2;
    }
    SEL operation = nullptr;
    if (!strcmp(argv[3], "remove")) operation = @selector(maskByRemovingAIMetadata:);
    else if (!strcmp(argv[3], "clear")) operation = @selector(maskByClearingMask:);
    else if (!strcmp(argv[3], "rasterize")) operation = @selector(maskByRasterizingMask:);
    else if (!strcmp(argv[3], "invert")) operation = @selector(maskByInvertingMask:);
    else if (!strcmp(argv[3], "fill")) operation = @selector(maskByFillingMask:);
    if (!operation) return 2;
    std::vector<uint8_t> bytes;
    if (!readArchive(argv[4], bytes)) return 2;
    void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!library) { fprintf(stderr, "%s\n", dlerror()); return 2; }
    using Init = int (*)();
    using Handle = int (*)(uint32_t);
    using Next = int (*)(uint32_t, uint32_t *);
    using Get = int (*)(uint32_t, uint32_t, uint64_t *, uint64_t, void *);
    using Load = int (*)(uint64_t, void *, uint32_t *, uint32_t);
    using Save = int (*)(uint64_t *, void **, uint32_t, uint32_t);
    using Free = int (*)(void *);
    LOAD(IC_StaticInit, Init);
    const uint8_t coreUUID[16] = {223,172,232,204,24,154,53,89,191,91,167,166,82,255,203,187};
    if (!inspected(reinterpret_cast<void *>(IC_StaticInit), coreUUID)) return 2;
    if (!dlopen(argv[2], RTLD_NOW | RTLD_LOCAL)) { fprintf(stderr, "%s\n", dlerror()); return 2; }
    Class helperClass = objc_getClass("ImageCoreHelper"), handleClass = objc_getClass("ICMaskHandle");
    Method initializer = helperClass ? class_getInstanceMethod(helperClass, @selector(init)) : nullptr;
    const uint8_t processingUUID[16] = {11,40,17,169,189,59,48,22,184,31,227,166,96,120,237,115};
    if (!initializer || !handleClass ||
        !inspected(reinterpret_cast<void *>(method_getImplementation(initializer)), processingUUID)) return 2;
    LOAD(IC_MaskFree, Handle);
    LOAD(IC_MaskLoad64, Load);
    LOAD(IC_GetNextMask, Next);
    LOAD(IC_MaskGetDataBlock64, Get);
    LOAD(IC_MaskSave64, Save);
    LOAD(IC_MaskSaveFree, Free);
    REQUIRE(IC_StaticInit());
    OwnedMasks owned{IC_MaskFree, {}};
    uint32_t candidate = 0, source = 0;
    REQUIRE(IC_MaskLoad64(bytes.size(), bytes.data(), &candidate, 0));
    while (candidate) {
        if (owned.handles.size() >= 65536 || !owned.handles.insert(candidate).second) return 1;
        char uuid[37]{};
        uint64_t size = 0;
        REQUIRE(IC_MaskGetDataBlock64(candidate, 0, &size, 36, uuid));
        if (!requestedUUID || (size == 36 && !memcmp(uuid, requestedUUID, 36))) {
            if (source || size != 36 || ![[NSUUID alloc] initWithUUIDString:[NSString stringWithUTF8String:uuid]]) return 1;
            source = candidate;
        }
        uint32_t next = 0;
        REQUIRE(IC_GetNextMask(candidate, &next)); candidate = next;
    }
    if (!source) return 1;
    id<MaskReferenceMethods> helper = [[helperClass alloc] init];
    // initWithHandle TAKES ownership; never also free the selected source via
    // OwnedMasks. The original objects retain it through load/command completion.
    id<MaskReferenceMethods> handle = [(id<MaskReferenceMethods>)[handleClass alloc] initWithHandle:source];
    if (!handle) return 1;
    owned.handles.erase(source);
    if (!helper) return 1;
    NSError *error = nil;
    id<MaskReferenceMethods> mask = [helper loadMaskWithHandle:handle error:&error];
    if (!mask || ![mask respondsToSelector:operation]) {
        fprintf(stderr, "Original mask load failed: %s\n", error.description.UTF8String ?: "unknown"); return 1;
    }
    // All five proven selectors have the exact same object/NSError** ABI.
    using Command = id (*)(id, SEL, NSError **);
    auto command = reinterpret_cast<Command>(class_getMethodImplementation(object_getClass(mask), operation));
    id<MaskReferenceMethods> result = command(mask, operation, &error);
    if (!result) { fprintf(stderr, "Original wrapper failed: %s\n", error.description.UTF8String ?: "unknown"); return 1; }
    id<MaskReferenceMethods> resultHandle = [result handle];
    uint32_t output = [resultHandle rawHandle];
    if (!output) return 1;
    uint64_t size = 0;
    REQUIRE(IC_MaskGetDataBlock64(output, 1, &size, 0, nullptr));
    if (size > 64 * 1024 * 1024) return 1;
    std::vector<uint8_t> metadata(static_cast<size_t>(size));
    uint64_t actual = 0;
    REQUIRE(IC_MaskGetDataBlock64(output, 1, &actual, size, metadata.data()));
    if (actual != size) return 1;
    void *allocation = nullptr;
    uint64_t archiveSize = 0;
    REQUIRE(IC_MaskSave64(&archiveSize, &allocation, output, 0));
    bytes.assign(static_cast<uint8_t *>(allocation), static_cast<uint8_t *>(allocation) + archiveSize);
    REQUIRE(IC_MaskSaveFree(allocation));
    if (!writeExclusive(argv[5], bytes.data(), bytes.size()) ||
        !writeExclusive(argv[6], metadata.data(), metadata.size())) return 1;
    printf("wrapper=%s archive=%zu metadata=%zu\n", argv[3], bytes.size(), metadata.size());
    // The libraries stay loaded until exit; original global threads own code.
    return 0;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        @try { return run(argc, argv); }
        @catch (NSException *exception) {
            fprintf(stderr, "Original wrapper exception: %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
            return 1;
        }
    }
}
