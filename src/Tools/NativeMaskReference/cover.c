// Isolated arm64 ImageCore oracle: owned exported handles, synthetic data only.
// SetType 0x11d9c68: (w0 input, x1 output*, w2 type), returns status in w0.
// GetType 0x11d9ac0: (w0 input, x1 type*). No private C++ objects or offsets.
#include <dlfcn.h>
#include <errno.h>
#include <mach-o/loader.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if !defined(__aarch64__) && !defined(__arm64__)
#error "Requires the inspected arm64 ImageCore ABI"
#endif

typedef int (*InitFn)(void);
typedef int (*CreateFn)(uint32_t, uint32_t, uint32_t *);
typedef int (*HandleFn)(uint32_t);
typedef int (*NextFn)(uint32_t, uint32_t *);
// IC_SetNextMask 0x11d8720: w0 is the existing handle, w1 the next handle.
// 0x11d8734..38 retains x1/x0; 0x11d8790..98 stores w19 in that item's link.
typedef int (*LinkFn)(uint32_t, uint32_t);
typedef int (*CoverSetFn)(uint32_t, uint32_t *, uint32_t);
typedef int (*SetDataFn)(uint32_t, uint32_t, uint64_t, const void *);
typedef int (*GetDataFn)(uint32_t, uint32_t, uint64_t *, uint64_t, void *);
typedef int (*SaveFn)(uint64_t *, void **, uint32_t, uint32_t);
typedef int (*SaveFreeFn)(void *);
typedef int (*LoadFn)(uint64_t, void *, uint32_t *, uint32_t);
typedef int (*SampleFn)(uint32_t, int, int, int *);

static int inspectedUUID(const struct mach_header_64 *header) {
    const uint8_t expected[16] = {
        0xdf, 0xac, 0xe8, 0xcc, 0x18, 0x9a, 0x35, 0x59,
        0xbf, 0x5b, 0xa7, 0xa6, 0x52, 0xff, 0xcb, 0xbb
    };
    if (!header || header->magic != MH_MAGIC_64 || header->cputype != CPU_TYPE_ARM64 ||
        header->sizeofcmds > 1024 * 1024) return 0;
    const uint8_t *cursor = (const uint8_t *)(header + 1);
    size_t remaining = header->sizeofcmds;
    for (uint32_t i = 0; i < header->ncmds; ++i) {
        if (remaining < sizeof(struct load_command)) return 0;
        const struct load_command *command = (const struct load_command *)cursor;
        if (command->cmdsize < sizeof(*command) || command->cmdsize > remaining) return 0;
        if (command->cmd == LC_UUID)
            return command->cmdsize == sizeof(struct uuid_command) &&
                !memcmp(((const struct uuid_command *)cursor)->uuid, expected, 16);
        cursor += command->cmdsize;
        remaining -= command->cmdsize;
    }
    return 0;
}

static int parseUInt32(const char *text, uint32_t *value) {
    if (!text[0]) return 0;
    for (const char *p = text; *p; ++p) if (*p < '0' || *p > '9') return 0;
    char *end = NULL;
    errno = 0;
    unsigned long long number = strtoull(text, &end, 10);
    if (errno || *end || number > UINT32_MAX) return 0;
    *value = (uint32_t)number;
    return 1;
}

static int acceptedType(uint32_t type) {
    return type <= 2 || type == 101 || type == 102;
}

static const char seed[] = "11111111-1111-4111-8111-111111111111";

static int verifyUUID(uint32_t mask, uint32_t width, uint32_t height,
                  uint32_t coverType, int pixel, NextFn getType, NextFn arrowCount,
                  GetDataFn getData, SampleFn sample, const char *expectedUUID) {
    uint32_t actual = UINT32_MAX, arrows = UINT32_MAX;
    char uuid[37] = {0};
    uint64_t length = 0;
    int code = getType(mask, &actual);
    if (!code) code = arrowCount(mask, &arrows);
    if (!code) code = getData(mask, 0, &length, 36, uuid);
    if (code || actual != coverType || arrows || length != 36 || strcmp(uuid, expectedUUID)) {
        fprintf(stderr, "Metadata mismatch: status=%d type=%u expected=%u arrows=%u uuid=%s\n",
                code, actual, coverType, arrows, uuid);
        return 0;
    }
    for (uint32_t y = 0; y < height; ++y) for (uint32_t x = 0; x < width; ++x) {
        int actualPixel = -1;
        code = sample(mask, (int)x, (int)y, &actualPixel);
        if (code || actualPixel != pixel) {
            fprintf(stderr, "Pixel mismatch (%u,%u): status=%d value=%d expected=%d\n",
                    x, y, code, actualPixel, pixel);
            return 0;
        }
    }
    return 1;
}

#define LOAD(name, type) \
    type name = (type)dlsym(library, #name); \
    if (!name || !dladdr((void *)name, &symbolInfo) || \
        symbolInfo.dli_fbase != imageBase) { \
        fprintf(stderr, "Missing or foreign symbol: %s\n", #name); return 2; \
    }
#define REQUIRE(call) do { int code = (call); if (code) { \
    fprintf(stderr, "%s failed: %d\n", #call, code); goto cleanup; \
} } while (0)
#define VERIFY(handle, type, pixel) do { \
    if (!verifyUUID(handle, width, height, type, pixel, IC_MaskCoverGetType, \
                IC_MaskCoverArrowsGetCount, IC_MaskGetDataBlock64, IC_MaskSampleInt, seed)) \
        goto cleanup; \
} while (0)
#define VERIFY_SECOND(handle, type) do { \
    if (!verifyUUID(handle, width, height, type, 255, IC_MaskCoverGetType, \
                IC_MaskCoverArrowsGetCount, IC_MaskGetDataBlock64, IC_MaskSampleInt, secondUUID)) \
        goto cleanup; \
} while (0)

int main(int argc, char **argv) {
    int empty = argc > 2 && !strcmp(argv[2], "generate-empty");
    int filled = argc > 2 && !strcmp(argv[2], "generate-filled");
    int reject = argc > 2 && !strcmp(argv[2], "reject-type");
    int pair = argc > 2 && !strcmp(argv[2], "generate-pair");
    uint32_t width = 0, height = 0, type = 0, secondType = 0;
    int first = reject ? 3 : 4;
    if ((!empty && !filled && !reject && !pair) || argc != (reject ? 6 : (pair ? 8 : 7)) ||
        !parseUInt32(argv[first], &width) || !parseUInt32(argv[first + 1], &height) ||
        !parseUInt32(argv[first + 2], &type) || width < 1 || width > 1024 ||
        height < 1 || height > 1024 || (reject ? acceptedType(type) : !acceptedType(type)) ||
        (pair && (!parseUInt32(argv[7], &secondType) || !acceptedType(secondType)))) {
        fprintf(stderr, "Usage: %s ImageCore generate-empty|generate-filled output width height type\n"
                        "       %s ImageCore reject-type width height badType\n"
                        "       %s ImageCore generate-pair output width height firstType secondType\n"
                        "Dimensions: 1..1024; accepted types: 0,1,2,101,102; decimal UInt32 only.\n",
                argv[0], argv[0], argv[0]);
        return 2;
    }
    void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!library) { fprintf(stderr, "%s\n", dlerror()); return 2; }
    InitFn IC_StaticInit = (InitFn)dlsym(library, "IC_StaticInit");
    Dl_info symbolInfo = {0};
    if (!IC_StaticInit || !dladdr((void *)IC_StaticInit, &symbolInfo) ||
        !inspectedUUID((const struct mach_header_64 *)symbolInfo.dli_fbase)) {
        fprintf(stderr, "Requires ImageCore arm64 LC_UUID DFACE8CC-189A-3559-BF5B-A7A652FFCBBB\n");
        return 2;
    }
    void *imageBase = symbolInfo.dli_fbase;
    LOAD(IC_MaskCreate, CreateFn);
    LOAD(IC_MaskFill, NextFn);
    LOAD(IC_MaskFree, HandleFn);
    LOAD(IC_GetNextMask, NextFn);
    LOAD(IC_SetNextMask, LinkFn);
    LOAD(IC_MaskCoverSetType, CoverSetFn);
    LOAD(IC_MaskCoverGetType, NextFn);
    LOAD(IC_MaskCoverArrowsGetCount, NextFn);
    LOAD(IC_MaskSetDataBlock64, SetDataFn);
    LOAD(IC_MaskGetDataBlock64, GetDataFn);
    LOAD(IC_MaskSampleInt, SampleFn);
    LOAD(IC_MaskSave64, SaveFn);
    LOAD(IC_MaskSaveFree, SaveFreeFn);
    LOAD(IC_MaskLoad64, LoadFn);
    uint32_t created = 0, full = 0, covered = 0, reloaded = 0;
    uint32_t secondCreated = 0, secondFull = 0, secondCovered = 0, loadedSecond = 0;
    const char *secondUUID = "22222222-2222-4222-8222-222222222222";
    uint64_t size = 0;
    void *bytes = NULL;
    FILE *output = NULL;
    int result = 1;
    REQUIRE(IC_StaticInit());
    REQUIRE(IC_MaskCreate(width, height, &created));
    if (!created) goto cleanup;
    REQUIRE(IC_MaskSetDataBlock64(created, 0, 36, seed));
    VERIFY(created, 0, 0);
    uint32_t source = created;
    if (filled) {
        REQUIRE(IC_MaskFill(created, &full));
        if (!full || full == created) goto cleanup;
        source = full;
        VERIFY(source, 0, 255);
    }
    int status = IC_MaskCoverSetType(source, &covered, type);
    if (reject) {
        // 0x11d9dc8 returns 4 before copying or touching the output pointer.
        if (status != 4 || covered) {
            fprintf(stderr, "Unexpected bad-type result: status=%d output=%u\n", status, covered);
            goto cleanup;
        }
        VERIFY(source, 0, 0);
        printf("rejected type=%u nativeStatus=%d output=0 source=unchanged\n", type, status);
        result = 0;
        goto cleanup;
    }
    if (status || !covered || covered == source || covered == created) {
        fprintf(stderr, "SetType failed or aliased input: status=%d output=%u\n", status, covered);
        goto cleanup;
    }
    VERIFY(source, 0, filled ? 255 : 0);
    VERIFY(created, 0, 0);
    VERIFY(covered, type, filled ? 255 : 0);
    if (pair) {
        REQUIRE(IC_MaskCreate(width, height, &secondCreated));
        if (!secondCreated || secondCreated == created || secondCreated == covered) goto cleanup;
        REQUIRE(IC_MaskFill(secondCreated, &secondFull));
        if (!secondFull || secondFull == secondCreated || secondFull == created || secondFull == covered) goto cleanup;
        REQUIRE(IC_MaskSetDataBlock64(secondFull, 0, 36, secondUUID));
        VERIFY_SECOND(secondFull, 0);
        REQUIRE(IC_MaskCoverSetType(secondFull, &secondCovered, secondType));
        if (!secondCovered || secondCovered == secondFull || secondCovered == secondCreated ||
            secondCovered == created || secondCovered == covered) goto cleanup;
        VERIFY_SECOND(secondFull, 0);
        VERIFY_SECOND(secondCovered, secondType);
        // Only link real owned handles. Never synthesize a private native list.
        REQUIRE(IC_SetNextMask(covered, secondCovered));
        uint32_t linked = 0;
        REQUIRE(IC_GetNextMask(covered, &linked));
        if (linked != secondCovered) goto cleanup;
    }
    REQUIRE(IC_MaskSave64(&size, &bytes, covered, 0));
    if (!bytes || !size || size > 64 * 1024 * 1024) goto cleanup;
    // Only our own successful Save64 bytes enter Load64, never arbitrary input.
    REQUIRE(IC_MaskLoad64(size, bytes, &reloaded, 0));
    if (!reloaded || reloaded == created || reloaded == full || reloaded == covered ||
        reloaded == secondCreated || reloaded == secondFull || reloaded == secondCovered) goto cleanup;
    VERIFY(reloaded, type, filled ? 255 : 0);
    uint32_t next = 0;
    REQUIRE(IC_GetNextMask(reloaded, &next));
    if (pair) {
        loadedSecond = next;
        if (!loadedSecond || loadedSecond == reloaded || loadedSecond == created || loadedSecond == covered ||
            loadedSecond == secondCreated || loadedSecond == secondFull || loadedSecond == secondCovered) goto cleanup;
        VERIFY_SECOND(loadedSecond, secondType);
        REQUIRE(IC_GetNextMask(loadedSecond, &next));
    }
    if (next) { fprintf(stderr, "Unexpected additional root in synthetic output\n"); goto cleanup; }
    output = fopen(argv[3], "wbx");
    if (!output) { fprintf(stderr, "Cannot exclusively create %s: %s\n", argv[3], strerror(errno)); goto cleanup; }
    int written = fwrite(bytes, 1, (size_t)size, output) == size;
    if (fclose(output)) written = 0;
    output = NULL;
    if (!written) { fprintf(stderr, "Output write failed\n"); goto cleanup; }
    printf("cover type=%u arrows=0 width=%u height=%u pixel=%d bytes=%llu "
           "source=unchanged output=new reload=verified pixels=%u\n",
           type, width, height, filled ? 255 : 0, (unsigned long long)size, width * height);
    if (pair) printf("second type=%u uuid=%s arrows=0 pixel=255 roots=2 reload=verified\n", secondType, secondUUID);
    result = 0;
cleanup:
    if (output) fclose(output);
    if (bytes && IC_MaskSaveFree(bytes)) { fprintf(stderr, "SaveFree failed\n"); result = 1; }
    // Links do not transfer the independently owned handles to this helper.
    // Detach before releasing each handle; no recursive free is assumed.
    if (pair && covered && IC_SetNextMask(covered, 0)) result = 1;
    if (pair && reloaded && IC_SetNextMask(reloaded, 0)) result = 1;
    uint32_t owned[] = {loadedSecond, reloaded, secondCovered, secondFull, secondCreated, covered, full, created};
    for (size_t i = 0; i < sizeof(owned) / sizeof(owned[0]); ++i) {
        if (!owned[i]) continue;
        int duplicate = 0;
        for (size_t j = 0; j < i; ++j) if (owned[j] == owned[i]) duplicate = 1;
        if (!duplicate && IC_MaskFree(owned[i])) { fprintf(stderr, "MaskFree failed\n"); result = 1; }
    }
    // Keep ImageCore loaded through exit; its global native state owns threads.
    return result;
}
