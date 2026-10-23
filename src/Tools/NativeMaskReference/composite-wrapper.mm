// Isolated ORIGINAL ImageProcessing add/replace/remove oracle, based on metadata.mm.
// Synthetic packs only: input is read-only; outputs are exclusive. No GUI,
// preferences, user documents, settings development or reconstructed Swift code.
//
// Usage: composite-wrapper ImageCore ImageProcessing add|remove input.comask
//        output.comask output.metadata rootUUID componentUUID [report=output.json]
//        composite-wrapper ImageCore ImageProcessing replace input.comask
//        output.comask output.metadata rootUUID componentUUID newcomponentUUID
//        [report=output.json]
// Add's component and Replace's newcomponent must be explicit pack ROOTS.
// Replace/Remove's component must be an actual immediate target.submasks handle.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <mach-o/loader.h>
#include <cerrno>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <map>
#include <set>
#include <string>
#include <vector>

#if !defined(__aarch64__) && !defined(__arm64__)
#error "Requires inspected arm64 libraries"
#endif

@protocol CompositeWrapperMethods <NSObject>
- (id)initWithHandle:(uint32_t)value;
- (id)loadMaskWithHandle:(id)handle error:(NSError **)error;
- (id)maskByAddingComponent:(id)component error:(NSError **)error;
- (id)maskByReplacingComponent:(id)component withComponent:(id)newcomponent error:(NSError **)error;
- (id)maskByRemovingComponent:(id)component error:(NSError **)error;
- (id)handle;
- (uint32_t)rawHandle;
- (NSArray *)submasks;
- (NSInteger)selectedSubmaskIndex;
- (NSString *)getSubmaskNameFromHandle:(id)handle error:(NSError **)error;
@end

static constexpr size_t maximumBytes = 64 * 1024 * 1024;
static const uint8_t coreUUID[16] = {223,172,232,204,24,154,53,89,191,91,167,166,82,255,203,187};
static const uint8_t processingUUID[16] = {11,40,17,169,189,59,48,22,184,31,227,166,96,120,237,115};
using Get = int (*)(uint32_t, uint32_t, uint64_t *, uint64_t, void *);
using Next = int (*)(uint32_t, uint32_t *);

static bool inspected(const void *function, const uint8_t expected[16]) {
    Dl_info info{};
    if (!dladdr(function, &info) || !info.dli_fbase) return false;
    const auto *header = static_cast<const mach_header_64 *>(info.dli_fbase);
    if (header->magic != MH_MAGIC_64 || header->sizeofcmds > 1024 * 1024) return false;
    const uint8_t *start = reinterpret_cast<const uint8_t *>(header + 1), *cursor = start;
    for (uint32_t i = 0; i < header->ncmds; ++i) {
        if (cursor + sizeof(load_command) > start + header->sizeofcmds) return false;
        const auto *command = reinterpret_cast<const load_command *>(cursor);
        if (command->cmdsize < sizeof(load_command) ||
            cursor + command->cmdsize > start + header->sizeofcmds) return false;
        if (command->cmd == LC_UUID && command->cmdsize == sizeof(uuid_command))
            return memcmp(reinterpret_cast<const uuid_command *>(cursor)->uuid, expected, 16) == 0;
        cursor += command->cmdsize;
    }
    return false;
}

static bool inspectedMethod(Class cls, SEL selector) {
    Method method = cls ? class_getInstanceMethod(cls, selector) : nullptr;
    if (method && inspected(reinterpret_cast<void *>(method_getImplementation(method)), processingUUID)) return true;
    fprintf(stderr, "Missing or uninspected ImageProcessing method: %s\n", sel_getName(selector));
    return false;
}

static NSString *canonicalUUID(const char *value) {
    if (!value || strlen(value) != 36) return nil;
    NSString *text = [NSString stringWithUTF8String:value];
    NSUUID *uuid = text ? [[NSUUID alloc] initWithUUIDString:text] : nil;
    return uuid.UUIDString;
}

static bool readArchive(const char *path, std::vector<uint8_t> &bytes) {
    FILE *file = fopen(path, "rb");
    if (!file) { fprintf(stderr, "Cannot read %s: %s\n", path, strerror(errno)); return false; }
    bool ok = false;
    if (!fseek(file, 0, SEEK_END)) {
        long size = ftell(file);
        if (size > 0 && size <= static_cast<long>(maximumBytes) && !fseek(file, 0, SEEK_SET)) {
            bytes.resize(static_cast<size_t>(size));
            ok = fread(bytes.data(), 1, bytes.size(), file) == bytes.size() && fgetc(file) == EOF && !ferror(file);
        }
    }
    if (fclose(file)) ok = false;
    if (!ok) fprintf(stderr, "Invalid, oversized or unreadable synthetic archive: %s\n", path);
    return ok;
}

static bool writeExclusive(const char *path, const void *bytes, size_t size) {
    FILE *file = fopen(path, "wbx");
    if (!file) { fprintf(stderr, "Cannot exclusively create %s: %s\n", path, strerror(errno)); return false; }
    bool ok = size == 0 || fwrite(bytes, 1, size, file) == size;
    if (fclose(file)) ok = false;
    if (!ok) fprintf(stderr, "Output write failed: %s\n", path);
    return ok;
}

static NSString *maskUUID(Get get, uint32_t handle) {
    char text[37]{};
    uint64_t size = 0;
    int code = get(handle, 0, &size, 36, text);
    NSString *uuid = !code && size == 36 ? canonicalUUID(text) : nil;
    if (!uuid) fprintf(stderr, "Invalid native UUID for handle %u (code %d, size %llu)\n",
                       handle, code, static_cast<unsigned long long>(size));
    return uuid;
}

static bool metadata(Get get, uint32_t handle, std::vector<uint8_t> &bytes) {
    uint64_t size = 0;
    int code = get(handle, 1, &size, 0, nullptr);
    if (code || size > maximumBytes) {
        fprintf(stderr, "Metadata size query failed: %d, size %llu\n", code, static_cast<unsigned long long>(size));
        return false;
    }
    bytes.resize(static_cast<size_t>(size));
    if (!size) return true;
    uint64_t actual = 0;
    code = get(handle, 1, &actual, size, bytes.data());
    if (code || actual != size) { fprintf(stderr, "Metadata read failed: %d\n", code); return false; }
    return true;
}

struct OwnedMasks {
    int (*freeMask)(uint32_t);
    std::set<uint32_t> handles;
    ~OwnedMasks() { for (auto handle : handles) freeMask(handle); }
};

struct SavedMask {
    int (*freeBytes)(void *);
    void *bytes = nullptr;
    ~SavedMask() { if (bytes) freeBytes(bytes); }
};

// Helpers return values from ORIGINAL getters. Raw metadata remains available
// even when it is opaque/non-JSON; getter errors are observations, not guesses.
static NSDictionary *describeHandle(id<CompositeWrapperMethods> handle,
                                    id<CompositeWrapperMethods> helper, Get get, Next getType) {
    uint32_t raw = [handle rawHandle], type = 0;
    NSString *uuid = maskUUID(get, raw);
    std::vector<uint8_t> bytes;
    if (!raw || !uuid || getType(raw, &type) || !metadata(get, raw, bytes)) return nil;
    NSError *error = nil;
    NSString *name = [helper getSubmaskNameFromHandle:handle error:&error];
    NSData *data = [NSData dataWithBytes:bytes.data() length:bytes.size()];
    return @{
        @"uuid": uuid, @"maskType": @(type),
        @"submaskName": name ?: (id)[NSNull null],
        @"submaskNameError": error.localizedDescription ?: (id)[NSNull null],
        @"metadataBase64": [data base64EncodedStringWithOptions:0]
    };
}

static NSDictionary *describeMask(id<CompositeWrapperMethods> mask,
                                  id<CompositeWrapperMethods> helper, Get get, Next getType) {
    NSDictionary *root = describeHandle([mask handle], helper, get, getType);
    NSArray *children = [mask submasks];
    if (!root || (children && ![children isKindOfClass:[NSArray class]]) || children.count > 1024) return nil;
    NSMutableArray *components = [NSMutableArray array];
    for (id<CompositeWrapperMethods> child in children) {
        NSDictionary *item = describeHandle(child, helper, get, getType);
        if (!item) return nil;
        [components addObject:item];
    }
    NSMutableDictionary *result = [root mutableCopy];
    result[@"SelectedSubmaskIndex"] = @([mask selectedSubmaskIndex]);
    result[@"components"] = components;
    return result;
}

#define LOAD(name, type) auto name = reinterpret_cast<type>(dlsym(library, #name)); \
    if (!name || !inspected(reinterpret_cast<void *>(name), coreUUID)) { \
        fprintf(stderr, "Missing or uninspected ImageCore symbol: %s\n", #name); return 2; }
#define REQUIRE(call) do { int code = (call); if (code) { \
    fprintf(stderr, "%s failed: %d\n", #call, code); return 1; } } while (0)

static int run(int argc, char **argv) {
    const bool add = argc > 3 && !strcmp(argv[3], "add");
    const bool replace = argc > 3 && !strcmp(argv[3], "replace");
    const bool remove = argc > 3 && !strcmp(argv[3], "remove");
    const int required = replace ? 10 : 9;
    if ((!add && !replace && !remove) || (argc != required && argc != required + 1)) {
        fprintf(stderr, "Usage: %s ImageCore ImageProcessing add|remove input.comask output.comask output.metadata rootUUID componentUUID [report=output.json]\n"
                        "       %s ImageCore ImageProcessing replace input.comask output.comask output.metadata rootUUID componentUUID newcomponentUUID [report=output.json]\n",
                        argv[0], argv[0]);
        return 2;
    }
    NSString *rootID = canonicalUUID(argv[7]), *componentID = canonicalUUID(argv[8]);
    NSString *newID = replace ? canonicalUUID(argv[9]) : (add ? componentID : nil);
    if (!rootID || !componentID || (replace && !newID) ||
        (add && [rootID isEqual:componentID]) || (newID && [rootID isEqual:newID]) ||
        (replace && [componentID isEqual:newID])) {
        fprintf(stderr, "Explicit, distinct root/component UUIDs are required.\n"); return 2;
    }
    const char *reportPath = nullptr;
    if (argc == required + 1) {
        if (strncmp(argv[required], "report=", 7) || !argv[required][7]) return 2;
        reportPath = argv[required] + 7;
    }
    std::vector<uint8_t> bytes;
    if (!readArchive(argv[4], bytes)) return 2;
    void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!library) { fprintf(stderr, "%s\n", dlerror()); return 2; }
    using Init = int (*)();
    using Handle = int (*)(uint32_t);
    using Load = int (*)(uint64_t, void *, uint32_t *, uint32_t);
    using Save = int (*)(uint64_t *, void **, uint32_t, uint32_t);
    using Free = int (*)(void *);
    LOAD(IC_StaticInit, Init);
    LOAD(IC_MaskFree, Handle);
    LOAD(IC_MaskLoad64, Load);
    LOAD(IC_GetNextMask, Next);
    LOAD(IC_MaskGetType, Next);
    LOAD(IC_MaskGetDataBlock64, Get);
    LOAD(IC_MaskSave64, Save);
    LOAD(IC_MaskSaveFree, Free);
    if (!dlopen(argv[2], RTLD_NOW | RTLD_LOCAL)) { fprintf(stderr, "%s\n", dlerror()); return 2; }
    Class helperClass = objc_getClass("ImageCoreHelper"), handleClass = objc_getClass("ICMaskHandle");
    Class maskClass = objc_getClass("LocalAdjustmentMask");
    const SEL operation = replace ? @selector(maskByReplacingComponent:withComponent:error:)
        : (add ? @selector(maskByAddingComponent:error:) : @selector(maskByRemovingComponent:error:));
    for (SEL selector : {@selector(init), @selector(loadMaskWithHandle:error:), @selector(getSubmaskNameFromHandle:error:)})
        if (!inspectedMethod(helperClass, selector)) return 2;
    for (SEL selector : {@selector(initWithHandle:), @selector(rawHandle)})
        if (!inspectedMethod(handleClass, selector)) return 2;
    for (SEL selector : {operation, @selector(handle), @selector(submasks), @selector(selectedSubmaskIndex)})
        if (!inspectedMethod(maskClass, selector)) return 2;
    REQUIRE(IC_StaticInit());
    OwnedMasks owned{IC_MaskFree, {}};
    std::map<std::string, uint32_t> roots;
    uint32_t candidate = 0;
    int loadCode = IC_MaskLoad64(bytes.size(), bytes.data(), &candidate, 0);
    if (loadCode) {
        if (candidate) owned.handles.insert(candidate);
        fprintf(stderr, "IC_MaskLoad64 failed: %d\n", loadCode); return 1;
    }
    while (candidate) {
        if (owned.handles.size() >= 65536 || !owned.handles.insert(candidate).second) return 1;
        NSString *uuid = maskUUID(IC_MaskGetDataBlock64, candidate);
        if (!uuid || !roots.emplace(uuid.UTF8String, candidate).second) return 1;
        uint32_t next = 0;
        REQUIRE(IC_GetNextMask(candidate, &next));
        candidate = next;
    }
    auto target = roots.find(rootID.UTF8String);
    if (target == roots.end()) { fprintf(stderr, "Target root UUID not found.\n"); return 1; }
    id<CompositeWrapperMethods> helper = [[helperClass alloc] init];
    if (!helper) return 1;
    // initWithHandle CONSUMES ownership. Remove it from raw cleanup before the
    // initializer, including its failure path; ARC alone owns adopted handles.
    owned.handles.erase(target->second);
    id<CompositeWrapperMethods> targetHandle =
        [(id<CompositeWrapperMethods>)[handleClass alloc] initWithHandle:target->second];
    if (!targetHandle) return 1;
    NSError *error = nil;
    id<CompositeWrapperMethods> mask = [helper loadMaskWithHandle:targetHandle error:&error];
    if (!mask || ![mask isKindOfClass:maskClass]) {
        fprintf(stderr, "Original root load failed: %s\n", error.description.UTF8String ?: "unknown"); return 1;
    }
    id<CompositeWrapperMethods> component = nil;
    NSArray *children = [mask submasks];
    if ((children && ![children isKindOfClass:[NSArray class]]) || children.count > 1024) return 1;
    if (replace || remove) {
        for (id<CompositeWrapperMethods> child in children) {
            if (![child isKindOfClass:handleClass]) return 1;
            NSString *uuid = maskUUID(IC_MaskGetDataBlock64, [child rawHandle]);
            if (!uuid) return 1;
            if ([uuid isEqual:componentID]) {
                if (component) { fprintf(stderr, "Ambiguous immediate component UUID.\n"); return 1; }
                component = child;
            }
        }
        if (!component) {
            fprintf(stderr, "Component UUID is not an immediate target.submasks child; no root promotion.\n"); return 1;
        }
    }
    id<CompositeWrapperMethods> newcomponent = nil;
    if (newID) {
        auto incoming = roots.find(newID.UTF8String);
        if (incoming == roots.end()) { fprintf(stderr, "Incoming component root UUID not found.\n"); return 1; }
        owned.handles.erase(incoming->second);
        newcomponent = [(id<CompositeWrapperMethods>)[handleClass alloc] initWithHandle:incoming->second];
        if (!newcomponent) return 1;
    }
    NSDictionary *before = reportPath ? describeMask(mask, helper, IC_MaskGetDataBlock64, IC_MaskGetType) : nil;
    if (reportPath && !before) return 1;
    error = nil;
    // Exact object/object/NSError** selectors; OLD is the genuine array object,
    // never a new wrapper built from a root with a coincident UUID.
    id<CompositeWrapperMethods> result = nil;
    if (add) result = [mask maskByAddingComponent:newcomponent error:&error];
    else if (replace) result = [mask maskByReplacingComponent:component withComponent:newcomponent error:&error];
    else result = [mask maskByRemovingComponent:component error:&error];
    if (!result || ![result isKindOfClass:maskClass]) {
        fprintf(stderr, "Original %s wrapper failed: %s\n", argv[3], error.description.UTF8String ?: "unknown"); return 1;
    }
    id<CompositeWrapperMethods> resultHandle = [result handle];
    uint32_t output = [resultHandle rawHandle];
    if (!output) return 1;
    std::vector<uint8_t> outputMetadata;
    if (!metadata(IC_MaskGetDataBlock64, output, outputMetadata)) return 1;
    NSData *report = nil;
    if (reportPath) {
        NSDictionary *after = describeMask(result, helper, IC_MaskGetDataBlock64, IC_MaskGetType);
        if (!after) return 1;
        NSDictionary *observations = @{
            @"operation": [NSString stringWithUTF8String:argv[3]],
            @"rootUUID": rootID, @"componentUUID": componentID,
            @"newcomponentUUID": newID ?: (id)[NSNull null],
            @"before": before, @"after": after
        };
        report = [NSJSONSerialization dataWithJSONObject:observations options:NSJSONWritingPrettyPrinted error:&error];
        if (!report) { fprintf(stderr, "Report serialization failed: %s\n", error.description.UTF8String); return 1; }
    }
    SavedMask saved{IC_MaskSaveFree};
    uint64_t archiveSize = 0;
    REQUIRE(IC_MaskSave64(&archiveSize, &saved.bytes, output, 0));
    if (!saved.bytes || !archiveSize || archiveSize > maximumBytes) return 1;
    if (!writeExclusive(argv[5], saved.bytes, static_cast<size_t>(archiveSize)) ||
        !writeExclusive(argv[6], outputMetadata.data(), outputMetadata.size()) ||
        (reportPath && !writeExclusive(reportPath, report.bytes, report.length))) return 1;
    printf("wrapper=%s archive=%llu metadata=%zu report=%s\n", argv[3],
           static_cast<unsigned long long>(archiveSize), outputMetadata.size(), reportPath ? "yes" : "no");
    // Keep both libraries loaded until exit: original global threads own code.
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
