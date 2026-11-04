// Isolated arm64 ImageCore oracle: owned exported handles, synthetic data only.
// SetType 0x11d9c68: (w0 input, x1 output*, w2 type), returns status in w0.
// GetType 0x11d9ac0: (w0 input, x1 type*). No private C++ objects or offsets.
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <mach-o/loader.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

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

#define PATTERN_PIXEL 256u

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
        int expectedPixel = pixel < 0 ? (int)(uint8_t)(x * 17 + y * 29 +
                            (x / 16) * 23 + (y / 16) * 37) : pixel;
        if (code || actualPixel != expectedPixel) {
            fprintf(stderr, "Pixel mismatch (%u,%u): status=%d value=%d expected=%d\n",
                    x, y, code, actualPixel, expectedPixel);
            return 0;
        }
    }
    return 1;
}

#define MAX_ROOTS 32u
#define MAX_BYTES (64u * 1024u * 1024u)

typedef struct {
    char uuid[37];
    uint32_t type, pixel;
} ExpectedRoot;

typedef struct {
    InitFn IC_StaticInit;
    CreateFn IC_MaskCreate;
    NextFn IC_MaskFill, IC_GetNextMask, IC_MaskCoverGetType, IC_MaskCoverArrowsGetCount;
    HandleFn IC_MaskFree;
    LinkFn IC_SetNextMask;
    CoverSetFn IC_MaskCoverSetType;
    SetDataFn IC_MaskSetDataBlock64;
    GetDataFn IC_MaskGetDataBlock64;
    SampleFn IC_MaskSampleInt;
    SaveFn IC_MaskSave64;
    SaveFreeFn IC_MaskSaveFree;
    LoadFn IC_MaskLoad64;
} NativeAPI;

static int loadAPI(const char *path, NativeAPI *api) {
    void *library = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (!library) { fprintf(stderr, "%s\n", dlerror()); return 0; }
    api->IC_StaticInit = (InitFn)dlsym(library, "IC_StaticInit");
    Dl_info symbolInfo = {0};
    if (!api->IC_StaticInit || !dladdr((void *)api->IC_StaticInit, &symbolInfo) ||
        !inspectedUUID((const struct mach_header_64 *)symbolInfo.dli_fbase)) {
        fprintf(stderr, "Requires ImageCore arm64 LC_UUID DFACE8CC-189A-3559-BF5B-A7A652FFCBBB\n");
        return 0;
    }
    void *imageBase = symbolInfo.dli_fbase;
#define LOAD(name, type) do { \
    api->name = (type)dlsym(library, #name); \
    if (!api->name || !dladdr((void *)api->name, &symbolInfo) || \
        symbolInfo.dli_fbase != imageBase) { \
        fprintf(stderr, "Missing or foreign symbol: %s\n", #name); return 0; \
    } \
} while (0)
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
#undef LOAD
    // Keep ImageCore loaded through exit; its global native state owns threads.
    return 1;
}

static int parsePixel(const char *text, uint32_t width, uint32_t height, uint32_t *pixel) {
    if (!strcmp(text, "pattern")) {
        *pixel = PATTERN_PIXEL;
        return width == 65 && height == 70;
    }
    return parseUInt32(text, pixel) && *pixel <= 255;
}

static int parseUUID(const char *text, char uuid[37]) {
    if (strlen(text) != 36) return 0;
    for (size_t i = 0; i < 36; ++i) {
        char c = text[i];
        if (i == 8 || i == 13 || i == 18 || i == 23) {
            if (c != '-') return 0;
        } else if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') ||
                     (c >= 'A' && c <= 'F'))) return 0;
    }
    memcpy(uuid, text, 37);
    return 1;
}

// This is a size/type guard, NOT a native-loader security boundary or validator.
// The caller must supply only known generated synthetic fixtures/transforms.
static void *readTrustedPack(const char *path, uint64_t *size) {
    int fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) { fprintf(stderr, "Cannot open trusted synthetic pack: %s\n", strerror(errno)); return NULL; }
    struct stat info;
    void *bytes = NULL;
    if (fstat(fd, &info) || !S_ISREG(info.st_mode) || info.st_size <= 0 ||
        (uint64_t)info.st_size > MAX_BYTES) {
        fprintf(stderr, "Trusted pack must be a nonempty regular file <= 64 MiB\n");
        goto done;
    }
    size_t length = (size_t)info.st_size, offset = 0;
    bytes = malloc(length);
    if (!bytes) goto done;
    while (offset < length) {
        ssize_t n = read(fd, (char *)bytes + offset, length - offset);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) goto failed;
        offset += (size_t)n;
    }
    unsigned char extra;
    ssize_t n;
    do { n = read(fd, &extra, 1); } while (n < 0 && errno == EINTR);
    if (n != 0) goto failed;
    *size = length;
    goto done;
failed:
    fprintf(stderr, "Trusted pack read failed or size changed\n");
    free(bytes);
    bytes = NULL;
done:
    close(fd);
    return bytes;
}

static int verifyRoot(const NativeAPI *api, uint32_t handle, uint32_t width,
                      uint32_t height, const ExpectedRoot *root, uint32_t type, uint32_t pixel) {
    return verifyUUID(handle, width, height, type, pixel == PATTERN_PIXEL ? -1 : (int)pixel, api->IC_MaskCoverGetType,
                      api->IC_MaskCoverArrowsGetCount, api->IC_MaskGetDataBlock64,
                      api->IC_MaskSampleInt, root->uuid);
}

static int isFresh(uint32_t handle, const uint32_t *owned, size_t count) {
    if (!handle) { fprintf(stderr, "Native output is a zero handle\n"); return 0; }
    for (size_t i = 0; i < count; ++i) if (owned[i] == handle) {
        fprintf(stderr, "Native output aliases an owned handle\n");
        return 0;
    }
    return 1;
}

static int usage(const char *tool) {
    fprintf(stderr,
        "Usage: %s ImageCore generate-empty|generate-filled output width height type\n"
        "       %s ImageCore generate-pair output width height firstType secondType\n"
        "       %s ImageCore generate-many output width height count\n"
        "       %s ImageCore check-pack input width height UUID type pixel [UUID type pixel ...]\n"
        "       %s ImageCore reject-type width height badType\n"
        "Dimensions: 1..1024; roots: 1..32; types: 0,1,2,101,102; pixels: 0..255 or pattern (65x70 only).\n"
        "Numbers are unsigned decimal UInt32 only; UUIDs are exact 36-byte hex/hyphen strings.\n"
        "check-pack: TRUSTED GENERATED SYNTHETIC FILES ONLY (regular, non-symlink, <=64 MiB).\n",
        tool, tool, tool, tool, tool);
    return 2;
}

int main(int argc, char **argv) {
    if (argc < 3) return usage(argv[0]);
    int empty = !strcmp(argv[2], "generate-empty");
    int filled = !strcmp(argv[2], "generate-filled");
    int pair = !strcmp(argv[2], "generate-pair");
    int many = !strcmp(argv[2], "generate-many");
    int check = !strcmp(argv[2], "check-pack");
    int reject = !strcmp(argv[2], "reject-type");
    uint32_t width = 0, height = 0, count = 1, badType = 0;
    ExpectedRoot roots[MAX_ROOTS] = {0};
    int first = reject ? 3 : 4;
    if ((!empty && !filled && !pair && !many && !check && !reject) ||
        (reject ? argc != 6 : pair ? argc != 8 : check ?
         (argc < 9 || argc > 6 + 3 * (int)MAX_ROOTS || (argc - 6) % 3) : argc != 7) ||
        !parseUInt32(argv[first], &width) || !parseUInt32(argv[first + 1], &height) ||
        width < 1 || width > 1024 || height < 1 || height > 1024) return usage(argv[0]);
    if (check) {
        count = (uint32_t)(argc - 6) / 3;
        for (uint32_t i = 0; i < count; ++i) {
            if (!parseUUID(argv[6 + 3 * i], roots[i].uuid) ||
                !parseUInt32(argv[7 + 3 * i], &roots[i].type) || !acceptedType(roots[i].type) ||
                !parsePixel(argv[8 + 3 * i], width, height, &roots[i].pixel))
                return usage(argv[0]);
        }
    } else if (many) {
        if (!parseUInt32(argv[6], &count) || count < 1 || count > MAX_ROOTS) return usage(argv[0]);
        const uint32_t types[] = {0, 1, 2, 101, 102};
        for (uint32_t i = 0; i < count; ++i) {
            snprintf(roots[i].uuid, sizeof(roots[i].uuid), "33333333-3333-4333-8333-%012u", i + 1);
            roots[i].type = types[i % 5];
            roots[i].pixel = i % 2 ? 255 : 0;
        }
    } else if (reject) {
        if (!parseUInt32(argv[5], &badType) || acceptedType(badType)) return usage(argv[0]);
        memcpy(roots[0].uuid, seed, sizeof(seed));
    } else {
        count = pair ? 2 : 1;
        memcpy(roots[0].uuid, seed, sizeof(seed));
        roots[0].pixel = filled ? 255 : 0;
        if (!parseUInt32(argv[6], &roots[0].type) || !acceptedType(roots[0].type)) return usage(argv[0]);
        if (pair) {
            memcpy(roots[1].uuid, "22222222-2222-4222-8222-222222222222", 37);
            roots[1].pixel = 255;
            if (!parseUInt32(argv[7], &roots[1].type) || !acceptedType(roots[1].type)) return usage(argv[0]);
        }
    }

    uint64_t size = 0;
    void *inputBytes = NULL, *savedBytes = NULL;
    if (check && !(inputBytes = readTrustedPack(argv[3], &size))) return 1;
    NativeAPI api = {0};
    if (!loadAPI(argv[1], &api)) { free(inputBytes); return 2; }
    uint32_t owned[MAX_ROOTS * 4] = {0}, covered[MAX_ROOTS] = {0}, loaded[MAX_ROOTS] = {0};
    size_t ownedCount = 0;
    uint32_t loadedCount = 0;
    int result = 1;
    FILE *output = NULL;
#define REQUIRE(call) do { int code = (call); if (code) { \
    fprintf(stderr, "%s failed: %d\n", #call, code); goto cleanup; \
} } while (0)
    REQUIRE(api.IC_StaticInit());
    if (!check) {
        for (uint32_t i = 0; i < count; ++i) {
            uint32_t *created = &owned[ownedCount++];
            REQUIRE(api.IC_MaskCreate(width, height, created));
            if (!isFresh(*created, owned, ownedCount - 1)) goto cleanup;
            REQUIRE(api.IC_MaskSetDataBlock64(*created, 0, 36, roots[i].uuid));
            if (!verifyRoot(&api, *created, width, height, &roots[i], 0, 0)) goto cleanup;
            uint32_t source = *created;
            if (roots[i].pixel) {
                uint32_t *full = &owned[ownedCount++];
                REQUIRE(api.IC_MaskFill(*created, full));
                if (!isFresh(*full, owned, ownedCount - 1)) goto cleanup;
                source = *full;
            }
            uint32_t *typed = &owned[ownedCount++];
            int status = api.IC_MaskCoverSetType(source, typed, reject ? badType : roots[i].type);
            if (reject) {
                if (status != 4 || *typed || !verifyRoot(&api, source, width, height, &roots[i], 0, 0)) {
                    fprintf(stderr, "Unexpected bad-type result: status=%d output=%u\n", status, *typed);
                    goto cleanup;
                }
                result = 0;
                goto cleanup;
            }
            if (status || !isFresh(*typed, owned, ownedCount - 1)) {
                fprintf(stderr, "SetType failed or aliased input: status=%d output=%u\n", status, *typed);
                goto cleanup;
            }
            covered[i] = *typed;
            if (!verifyRoot(&api, *created, width, height, &roots[i], 0, 0) ||
                !verifyRoot(&api, source, width, height, &roots[i], 0, roots[i].pixel) ||
                !verifyRoot(&api, *typed, width, height, &roots[i], roots[i].type, roots[i].pixel)) goto cleanup;
        }
        for (uint32_t i = 0; i < count; ++i) {
            uint32_t expectedNext = i + 1 < count ? covered[i + 1] : 0, next = 0;
            // Only real returned handles are linked; no private native list.
            REQUIRE(api.IC_SetNextMask(covered[i], expectedNext));
            REQUIRE(api.IC_GetNextMask(covered[i], &next));
            if (next != expectedNext) goto cleanup;
        }
        REQUIRE(api.IC_MaskSave64(&size, &savedBytes, covered[0], 0));
        if (!savedBytes || !size || size > MAX_BYTES) goto cleanup;
    }
    uint32_t head = 0;
    REQUIRE(api.IC_MaskLoad64(size, check ? inputBytes : savedBytes, &head, 0));
    // Enumerate the entire bounded list before metadata comparisons, so mismatch
    // cleanup still detaches/frees every discovered independently owned root.
    while (head) {
        if (loadedCount == MAX_ROOTS || !isFresh(head, owned, ownedCount)) {
            fprintf(stderr, "Loaded list exceeds bound, cycles or aliases owned handles\n");
            goto cleanup;
        }
        loaded[loadedCount++] = head;
        owned[ownedCount++] = head;
        REQUIRE(api.IC_GetNextMask(head, &head));
    }
    if (loadedCount != count) {
        fprintf(stderr, "Root count mismatch: actual=%u expected=%u\n", loadedCount, count);
        goto cleanup;
    }
    for (uint32_t i = 0; i < count; ++i) {
        if (!verifyRoot(&api, loaded[i], width, height, &roots[i], roots[i].type, roots[i].pixel)) {
            fprintf(stderr, "Readback failed at root index=%u\n", i);
            goto cleanup;
        }
    }
    if (!check) {
        output = fopen(argv[3], "wbx");
        if (!output) { fprintf(stderr, "Cannot exclusively create %s: %s\n", argv[3], strerror(errno)); goto cleanup; }
        int written = fwrite(savedBytes, 1, (size_t)size, output) == size;
        if (fclose(output)) written = 0;
        output = NULL;
        if (!written) { fprintf(stderr, "Output write failed\n"); goto cleanup; }
    }
    result = 0;
cleanup:
    if (output) fclose(output);
    if (savedBytes && api.IC_MaskSaveFree(savedBytes)) { fprintf(stderr, "SaveFree failed\n"); result = 1; }
    free(inputBytes);
    // Detach ALL known links before freeing any handle. Free unique handles
    // once even if a failed native call unexpectedly returned an alias.
    for (uint32_t i = 0; i < MAX_ROOTS; ++i) {
        if (covered[i] && api.IC_SetNextMask(covered[i], 0)) result = 1;
        if (loaded[i] && api.IC_SetNextMask(loaded[i], 0)) result = 1;
    }
    for (size_t i = 0; i < ownedCount; ++i) {
        if (!owned[i]) continue;
        int duplicate = 0;
        for (size_t j = 0; j < i; ++j) if (owned[j] == owned[i]) duplicate = 1;
        if (!duplicate && api.IC_MaskFree(owned[i])) { fprintf(stderr, "MaskFree failed\n"); result = 1; }
    }
    if (!result) {
        if (reject) printf("rejected type=%u nativeStatus=4 output=0 source=unchanged\n", badType);
        else {
            for (uint32_t i = 0; i < count; ++i) {
                char pixel[16];
                snprintf(pixel, sizeof(pixel), "%u", roots[i].pixel);
                printf("root index=%u uuid=%s type=%u arrows=0 pixel=%s pixels=%u\n",
                       i, roots[i].uuid, roots[i].type,
                       roots[i].pixel == PATTERN_PIXEL ? "pattern" : pixel, width * height);
            }
            printf("verified mode=%s roots=%u width=%u height=%u bytes=%llu\n",
                   argv[2], count, width, height, (unsigned long long)size);
        }
    }
    return result;
}
