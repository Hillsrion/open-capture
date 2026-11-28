// Bounded synthetic oracle; see COVER_ARROWS_NOTES.md and COVER_CLEAR_NOTES.md.
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <mach-o/loader.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#if !defined(__aarch64__) && !defined(__arm64__)
#error "Requires inspected arm64 ABI"
#endif

// Public POD only, never a fabricated CDrawBuf/CImgCore/cache/image object.
typedef struct { float x, y; } Point;
typedef struct {
    uint32_t type, options;
    int32_t runtimeID;
    Point first, second;
} Arrow;
_Static_assert(sizeof(float) == 4 && sizeof(Point) == 8, "HFA point");
_Static_assert(sizeof(Arrow) == 28 && _Alignof(Arrow) == 4, "GetInfo POD");
_Static_assert(offsetof(Arrow, type) == 0 && offsetof(Arrow, options) == 4 &&
    offsetof(Arrow, runtimeID) == 8 && offsetof(Arrow, first) == 12 &&
    offsetof(Arrow, second) == 20, "GetInfo offsets");

typedef int (*InitFn)(void);
typedef int (*CreateFn)(uint32_t, uint32_t, uint32_t *);
typedef int (*OneFn)(uint32_t);
typedef int (*TwoFn)(uint32_t, uint32_t *);
typedef int (*LinkFn)(uint32_t, uint32_t);
typedef int (*SetTypeFn)(uint32_t, uint32_t *, uint32_t);
// x0=input, x1=output*, w2=type, s0..s3=two HFAs, x3=optional int ID*.
typedef int (*InsertFn)(uint32_t, uint32_t *, uint32_t, Point, Point, int32_t *);
typedef int (*InfoFn)(uint32_t, uint32_t, Arrow *, uint32_t *);
// Proven copy-returning exports; ID is looked up via GetInfo, never an ordinal.
typedef int (*DeleteFn)(uint32_t, uint32_t *, int32_t);
typedef int (*PlacementFn)(uint32_t, uint32_t *, int32_t, Point, Point, uint32_t);
typedef int (*SetDataFn)(uint32_t, uint32_t, uint64_t, const void *);
typedef int (*GetDataFn)(uint32_t, uint32_t, uint64_t *, uint64_t, void *);
typedef int (*SampleFn)(uint32_t, int, int, int *);
typedef int (*SaveFn)(uint64_t *, void **, uint32_t, uint32_t);
typedef int (*SaveFreeFn)(void *);
typedef int (*LoadFn)(uint64_t, void *, uint32_t *, uint32_t);
typedef struct {
    InitFn IC_StaticInit;
    CreateFn IC_MaskCreate;
    OneFn IC_MaskFree;
    TwoFn IC_MaskFill, IC_MaskClear, IC_MaskCoverGetType, IC_MaskCoverArrowsGetCount, IC_GetNextMask;
    LinkFn IC_SetNextMask;
    SetTypeFn IC_MaskCoverSetType;
    InsertFn IC_MaskCoverArrowsInsert;
    InfoFn IC_MaskCoverArrowsGetInfo;
    TwoFn IC_MaskCoverArrowsClear;
    DeleteFn IC_MaskCoverArrowsDelete;
    PlacementFn IC_MaskCoverArrowsSetPlacement;
    SetDataFn IC_MaskSetDataBlock64;
    GetDataFn IC_MaskGetDataBlock64;
    SampleFn IC_MaskSampleInt;
    SaveFn IC_MaskSave64;
    SaveFreeFn IC_MaskSaveFree;
    LoadFn IC_MaskLoad64;
} API;

#define MAX_ARROWS 3u
#define PACK_ARROWS 32u
#define MAX_ROOTS 32u
#define PATTERN_PIXEL 256u
#define MAX_BYTES (64u * 1024u * 1024u)
static const char seed[] = "44444444-4444-4444-8444-444444444444";
static const Point points[3][2] = {
    {{0.125f, 0.25f}, {0.75f, 0.875f}},
    {{0.1875f, 0.3125f}, {0.6875f, 0.8125f}},
    {{0.375f, 0.4375f}, {0.5625f, 0.625f}}
};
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

static int loadAPI(const char *path, API *api) {
    void *lib = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (!lib) { fprintf(stderr, "%s\n", dlerror()); return 0; }
    api->IC_StaticInit = (InitFn)dlsym(lib, "IC_StaticInit");
    Dl_info info = {0};
    if (!api->IC_StaticInit || !dladdr((void *)api->IC_StaticInit, &info) ||
        !inspectedUUID((const struct mach_header_64 *)info.dli_fbase)) {
        fprintf(stderr, "Requires arm64 LC_UUID DFACE8CC-189A-3559-BF5B-A7A652FFCBBB\n");
        return 0;
    }
    void *base = info.dli_fbase;
#define LOAD(name, type) do { \
    api->name = (type)dlsym(lib, #name); \
    if (!api->name || !dladdr((void *)api->name, &info) || info.dli_fbase != base) { \
        fprintf(stderr, "Missing/foreign export %s\n", #name); return 0; \
    } \
} while (0)
    LOAD(IC_MaskCreate, CreateFn);
    LOAD(IC_MaskFree, OneFn);
    LOAD(IC_MaskFill, TwoFn);
    // ImageCore 0x11d60ec/f0, 0x11d6130..61a8: input w0, output UInt32* x1.
    LOAD(IC_MaskClear, TwoFn);
    LOAD(IC_GetNextMask, TwoFn);
    LOAD(IC_SetNextMask, LinkFn);
    LOAD(IC_MaskCoverGetType, TwoFn);
    LOAD(IC_MaskCoverArrowsGetCount, TwoFn);
    LOAD(IC_MaskCoverSetType, SetTypeFn);
    LOAD(IC_MaskCoverArrowsInsert, InsertFn);
    LOAD(IC_MaskCoverArrowsGetInfo, InfoFn);
    LOAD(IC_MaskCoverArrowsClear, TwoFn);
    LOAD(IC_MaskCoverArrowsDelete, DeleteFn);
    LOAD(IC_MaskCoverArrowsSetPlacement, PlacementFn);
    LOAD(IC_MaskSetDataBlock64, SetDataFn);
    LOAD(IC_MaskGetDataBlock64, GetDataFn);
    LOAD(IC_MaskSampleInt, SampleFn);
    LOAD(IC_MaskSave64, SaveFn);
    LOAD(IC_MaskSaveFree, SaveFreeFn);
    LOAD(IC_MaskLoad64, LoadFn);
#undef LOAD
    // Native global state/threads outlive this function: do not dlclose.
    return 1;
}

static uint32_t bits(float value) {
    uint32_t word;
    memcpy(&word, &value, 4);
    return word;
}

static int verify(const API *api, uint32_t handle, uint32_t width, uint32_t height,
                  uint32_t type, int pixel, const Arrow *expected, uint32_t count,
                  Arrow *observed, int compareIDs) {
    uint32_t actual = UINT32_MAX, total = UINT32_MAX, next = UINT32_MAX;
    char uuid[37] = {0};
    uint64_t length = 0;
    if (api->IC_MaskCoverGetType(handle, &actual) || actual != type ||
        api->IC_MaskCoverArrowsGetCount(handle, &total) || total != count ||
        total > MAX_ARROWS || api->IC_GetNextMask(handle, &next) || next ||
        api->IC_MaskGetDataBlock64(handle, 0, &length, 36, uuid) ||
        length != 36 || memcmp(uuid, seed, 36)) goto failed;
    // Exercise every capacity 0..4, including truncation and native tail writes.
    // Native GetInfo reports TOTAL count, not number copied. Unused slots only
    // have their type word cleared, not an entire zero-initialized POD.
    for (uint32_t capacity = 0; capacity <= MAX_ARROWS + 1; ++capacity) {
        struct { uint8_t pre[16]; Arrow records[4]; uint8_t post[16]; } guarded;
        memset(&guarded, 0xa5, sizeof(guarded));
        uint32_t reported = UINT32_MAX;
        if (api->IC_MaskCoverArrowsGetInfo(handle, capacity, guarded.records, &reported) ||
            reported != count) goto failed;
        for (size_t j = 0; j < sizeof(guarded.pre); ++j)
            if (guarded.pre[j] != 0xa5 || guarded.post[j] != 0xa5) goto failed;
        for (uint32_t i = 0; i < 4; ++i) {
            Arrow *record = &guarded.records[i];
            if (i < count && i < capacity) {
                if (record->type != expected[i].type || record->options != expected[i].options ||
                    memcmp(&record->first, &expected[i].first, 16) || record->runtimeID <= 0 ||
                    (compareIDs && record->runtimeID != expected[i].runtimeID)) goto failed;
                for (uint32_t j = 0; j < i; ++j)
                    if (guarded.records[j].runtimeID == record->runtimeID) goto failed;
                if (observed) observed[i] = *record;
            } else {
                const uint8_t *bytes = (const uint8_t *)record;
                for (size_t j = 0; j < sizeof(*record); ++j) {
                    uint8_t wanted = i < capacity && j < 4 ? 0 : 0xa5;
                    if (bytes[j] != wanted) goto failed;
                }
            }
        }
    }
    for (uint32_t y = 0; y < height; ++y) for (uint32_t x = 0; x < width; ++x) {
        int value = -1;
        if (api->IC_MaskSampleInt(handle, (int)x, (int)y, &value) || value != pixel) {
            fprintf(stderr, "Raw pixel mismatch at %u,%u\n", x, y);
            return 0;
        }
    }
    return 1;
failed:
    fprintf(stderr, "Metadata/POD/capacity mismatch handle=%u expectedType=%u arrows=%u\n",
            handle, type, count);
    return 0;
}

// Read-only XCon inspector, ONLY for successful Save64 results in this process.
// Bounds apply before all reads; depth/node limits are independent of lengths.
static void vectorBytes(const Arrow *arrow, uint8_t bytes[24]);
typedef struct {
    const uint8_t *bytes;
    size_t size, pos;
    unsigned nodes, covers, headers, vectors;
    uint32_t type, count;
    const Arrow *arrows;
} Inspector;

static int number(Inspector *r, size_t *value) {
    if (r->pos >= r->size) return 0;
    uint8_t digit = r->bytes[r->pos++];
    if (digit >= 128) return 0;
    *value = digit & 63;
    if (!(digit & 64)) return 1;
    for (unsigned i = 0; i < 9; ++i) {
        if (r->pos >= r->size || *value > (SIZE_MAX >> 6)) return 0;
        digit = r->bytes[r->pos++];
        if (digit >= 128) return 0;
        *value = (*value << 6) | (digit & 63);
        if (digit & 64) return 1;
    }
    return 0;
}

static void padding(Inspector *r) {
    while (r->pos < r->size && r->bytes[r->pos] == 255) ++r->pos;
}

static void put32(uint8_t *out, uint32_t word) {
    for (unsigned i = 0; i < 4; ++i) out[i] = (uint8_t)(word >> (i * 8));
}

static int chunk(Inspector *r, unsigned depth, const char *parent) {
    if (depth > 12 || ++r->nodes > 128) return 0;
    size_t start = r->pos, length = 0;
    if (!number(r, &length) || !length || length >= 32 || length > r->size - r->pos) return 0;
    char name[32] = {0};
    memcpy(name, r->bytes + r->pos, length);
    if (memchr(name, 0, length)) return 0;
    r->pos += length;
    if (r->size - r->pos < 2) return 0;
    uint8_t flags = r->bytes[r->pos++], alignment = r->bytes[r->pos++];
    padding(r);
    if (!number(r, &length) || length > r->size - r->pos) return 0;
    size_t payload = r->pos;
    r->pos += length;
    if (!depth && (strcmp(name, "XCon") || length != 6 ||
        memcmp(r->bytes + payload, "\xbe\xba\xfe\xca\x00\x02", 6))) return 0;
    int cover = !strcmp(name, "Cover"), inCover = !strcmp(parent, "Cover");
    int leaf = 0;
    if (cover) {
        if (strcmp(parent, "MaskIndex") || depth != 3 || flags || alignment != 0x22 ||
            length || ++r->covers != 1) return 0;
    }
    if (inCover) {
        if (flags || alignment != 0x22) return 0;
        leaf = 1;
        if (!strcmp(name, "Hdr")) {
            uint8_t wanted[12] = {2, 0, 0, 0};
            put32(wanted + 4, r->type);
            put32(wanted + 8, r->count);
            if (++r->headers != 1 || r->vectors || length != 12 ||
                memcmp(r->bytes + payload, wanted, 12)) return 0;
        } else if (!strcmp(name, "Vec")) {
            if (r->headers != 1 || r->vectors >= r->count || length != 24) return 0;
            const Arrow *arrow = &r->arrows[r->vectors++];
            uint8_t wanted[24];
            vectorBytes(arrow, wanted);
            if (memcmp(r->bytes + payload, wanted, 24)) return 0;
            printf("Vec index=%u offset=%zu bytes=", r->vectors - 1, payload);
            for (size_t i = 0; i < 24; ++i) printf("%02x", wanted[i]);
            putchar('\n');
        } else return 0; // No analysis Data exists in these synthetic cases.
    }
    unsigned children = 0;
    for (;;) {
        padding(r);
        if (r->pos >= r->size) return 0;
        if (r->bytes[r->pos] == 254) {
            ++r->pos;
            size_t span = r->pos - start, stored = 0;
            if (!number(r, &stored) || span != stored || (leaf && children) ||
                (cover && children != 1 + r->count)) return 0;
            return 1;
        }
        if (leaf || !chunk(r, depth + 1, name)) return 0;
        ++children;
    }
}

static int inspect(const void *bytes, uint64_t size, uint32_t type, uint32_t count,
                   const Arrow *arrows) {
    Inspector r = {.bytes = bytes, .size = (size_t)size, .type = type,
                   .count = count, .arrows = arrows};
    int ok = chunk(&r, 0, "");
    padding(&r);
    unsigned present = type || count ? 1 : 0;
    if (!ok || r.pos != r.size || r.covers != present || r.headers != present || r.vectors != count) {
        fprintf(stderr, "Own Save64 Cover/Hdr/Vec framing/layout mismatch\n");
        return 0;
    }
    return 1;
}

// Open each parent below /private/tmp without following symlinks or '..'.
// The retained directory FD also anchors exclusive publication and cleanup.
static int outputParent(const char *path, char basename[NAME_MAX + 1]) {
    const char prefix[] = "/private/tmp/";
    if (strncmp(path, prefix, sizeof(prefix) - 1) || strlen(path) >= PATH_MAX) return -1;
    char rest[PATH_MAX];
    strcpy(rest, path + sizeof(prefix) - 1);
    int fd = open("/private/tmp", O_RDONLY | O_DIRECTORY | O_NOFOLLOW);
    if (fd < 0) return -1;
    char *part = rest;
    for (;;) {
        char *slash = strchr(part, '/');
        if (slash) *slash = 0;
        size_t n = strlen(part);
        if (!n || n > NAME_MAX || !strcmp(part, ".") || !strcmp(part, "..")) break;
        if (!slash) { memcpy(basename, part, n + 1); return fd; }
        int next = openat(fd, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW);
        if (next < 0) break;
        close(fd);
        fd = next;
        part = slash + 1;
    }
    close(fd);
    return -1;
}

static int fresh(uint32_t handle, const uint32_t *owned, size_t count) {
    if (!handle) return 0;
    for (size_t i = 0; i < count; ++i) if (owned[i] == handle) return 0;
    return 1;
}

typedef struct {
    char uuid[37];
    uint32_t type, pixel, count;
    uint8_t vectors[PACK_ARROWS][24];
} ExpectedRoot;

static int hexDigit(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

static int parseUUID(const char *text, char uuid[37]) {
    if (strlen(text) != 36) return 0;
    for (size_t i = 0; i < 36; ++i) {
        if (i == 8 || i == 13 || i == 18 || i == 23) {
            if (text[i] != '-') return 0;
        } else if (hexDigit(text[i]) < 0) return 0;
    }
    memcpy(uuid, text, 37);
    return 1;
}

static int parseVectors(const char *text, ExpectedRoot *root) {
    root->count = 0;
    if (!strcmp(text, "-")) return 1;
    size_t length = strlen(text);
    if (!length || length > PACK_ARROWS * 49 - 1 || (length + 1) % 49) return 0;
    root->count = (uint32_t)(length + 1) / 49;
    for (uint32_t i = 0; i < root->count; ++i) {
        for (size_t j = 0; j < 24; ++j) {
            int high = hexDigit(text[i * 49 + j * 2]);
            int low = hexDigit(text[i * 49 + j * 2 + 1]);
            if (high < 0 || low < 0) return 0;
            root->vectors[i][j] = (uint8_t)((high << 4) | low);
        }
        if (i + 1 < root->count && text[i * 49 + 48] != ',') return 0;
    }
    return 1;
}

// arm64 is little-endian. Copy float storage, never evaluate/normalize NaNs,
// signed zero, infinities or subnormals while comparing serialized Vec bits.
static void vectorBytes(const Arrow *arrow, uint8_t bytes[24]) {
    put32(bytes, arrow->type);
    memcpy(bytes + 4, &arrow->first, 16);
    put32(bytes + 20, arrow->options);
}

// Size/type guards are NOT a native loader security boundary. The caller must
// know the provenance/validity of these generated synthetic bytes before use.
static void *readTrustedPack(const char *path, uint64_t *size) {
    int fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) { fprintf(stderr, "Trusted synthetic pack open: %s\n", strerror(errno)); return NULL; }
    struct stat info;
    void *bytes = NULL;
    if (fstat(fd, &info) || !S_ISREG(info.st_mode) || info.st_size <= 0 ||
        (uint64_t)info.st_size > MAX_BYTES) {
        fprintf(stderr, "Trusted pack must be nonempty regular nonsymlink <=64MiB\n");
        goto done;
    }
    size_t length = (size_t)info.st_size, offset = 0;
    bytes = malloc(length);
    if (!bytes) goto done;
    while (offset < length) {
        ssize_t n = read(fd, (uint8_t *)bytes + offset, length - offset);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) goto failed;
        offset += (size_t)n;
    }
    uint8_t extra;
    ssize_t n;
    do { n = read(fd, &extra, 1); } while (n < 0 && errno == EINTR);
    if (n != 0) goto failed;
    *size = length;
    goto done;
failed:
    fprintf(stderr, "Trusted pack read failed/size changed\n");
    free(bytes);
    bytes = NULL;
done:
    if (close(fd)) { free(bytes); bytes = NULL; }
    return bytes;
}

static int verifyPackRoot(const API *api, uint32_t handle, uint32_t width,
                          uint32_t height, const ExpectedRoot *root, Arrow *observed) {
    uint32_t type = UINT32_MAX, count = UINT32_MAX;
    char uuid[36] = {0};
    uint64_t length = 0;
    if (api->IC_MaskCoverGetType(handle, &type) || type != root->type ||
        api->IC_MaskCoverArrowsGetCount(handle, &count) || count != root->count ||
        api->IC_MaskGetDataBlock64(handle, 0, &length, sizeof(uuid), uuid) ||
        length != sizeof(uuid) || memcmp(uuid, root->uuid, sizeof(uuid))) {
        fprintf(stderr, "Root UUID/CoverType/count mismatch handle=%u type=%u arrows=%u\n",
                handle, type, count);
        return 0;
    }
    // Fixed maximum allocation, independent of native-reported count. Include
    // every truncated capacity and one spare to check native type-only clears.
    for (uint32_t capacity = 0; capacity <= PACK_ARROWS + 1; ++capacity) {
        struct { uint8_t pre[16]; Arrow records[PACK_ARROWS + 1]; uint8_t post[16]; } guarded;
        memset(&guarded, 0xa5, sizeof(guarded));
        uint32_t reported = UINT32_MAX;
        if (api->IC_MaskCoverArrowsGetInfo(handle, capacity, guarded.records, &reported) ||
            reported != root->count) goto podFailed;
        for (size_t j = 0; j < sizeof(guarded.pre); ++j)
            if (guarded.pre[j] != 0xa5 || guarded.post[j] != 0xa5) goto podFailed;
        for (uint32_t i = 0; i <= PACK_ARROWS; ++i) {
            const Arrow *record = &guarded.records[i];
            if (i < root->count && i < capacity) {
                uint8_t vec[24];
                vectorBytes(record, vec);
                if (memcmp(vec, root->vectors[i], 24) || record->runtimeID <= 0) {
                    fprintf(stderr, "Vec bits/runtimeID mismatch ordinal=%u capacity=%u\n", i, capacity);
                    return 0;
                }
                for (uint32_t j = 0; j < i; ++j)
                    if (record->runtimeID == guarded.records[j].runtimeID) goto podFailed;
                if (capacity == PACK_ARROWS + 1 && observed) memcpy(&observed[i], record, sizeof(*record));
            } else {
                const uint8_t *bytes = (const uint8_t *)record;
                for (size_t j = 0; j < sizeof(*record); ++j)
                    if (bytes[j] != (i < capacity && j < 4 ? 0 : 0xa5)) goto podFailed;
            }
        }
    }
    for (uint32_t y = 0; y < height; ++y) for (uint32_t x = 0; x < width; ++x) {
        int value = -1;
        int wanted = root->pixel == PATTERN_PIXEL ?
            (int)(uint8_t)(x * 17 + y * 29 + (x / 16) * 23 + (y / 16) * 37) : (int)root->pixel;
        if (api->IC_MaskSampleInt(handle, (int)x, (int)y, &value) || value != wanted) {
            fprintf(stderr, "Raw pixel mismatch at %u,%u actual=%d expected=%d\n", x, y, value, wanted);
            return 0;
        }
    }
    return 1;
podFailed:
    fprintf(stderr, "GetInfo count/guard/capacity/distinct-ID mismatch handle=%u\n", handle);
    return 0;
}

static int saveBounded(const API *api, uint32_t handle, uint64_t *size, void **bytes) {
    int status = api->IC_MaskSave64(size, bytes, handle, 0);
    if (status || !*bytes || !*size || *size > MAX_BYTES) {
        fprintf(stderr, "Bounded Save64 failed status=%d bytes=%llu\n", status, (unsigned long long)*size);
        return 0;
    }
    return 1;
}

static int sameIDs(const Arrow *a, const Arrow *b, uint32_t count) {
    for (uint32_t i = 0; i < count; ++i) if (a[i].runtimeID != b[i].runtimeID) {
        fprintf(stderr, "Mutation unexpectedly changed survivor/source runtimeID ordinal=%u\n", i);
        return 0;
    }
    return 1;
}

typedef struct {
    const uint8_t *name;
    size_t nameSize;
    uint8_t comp[16];
    unsigned names, infos, comps, masks, maps, users, covers;
} ClearRoot;

// Policy inspection of caller-known valid synthetic input and native Save64,
// NOT a native loader validation/security boundary.
// Reject unknown/zone/CoverData semantics rather than silently discarding them.
static int clearChunk(Inspector *r, unsigned depth, const char *parent,
                      ClearRoot roots[MAX_ROOTS], uint32_t *count, ClearRoot *root) {
    if (depth > 12 || ++r->nodes > 8192) return 0;
    size_t start = r->pos, length = 0;
    if (!number(r, &length) || !length || length >= 32 || length > r->size - r->pos) return 0;
    char name[32] = {0};
    memcpy(name, r->bytes + r->pos, length);
    if (memchr(name, 0, length)) return 0;
    r->pos += length;
    if (r->size - r->pos < 2) return 0;
    uint8_t flags = r->bytes[r->pos++];
    ++r->pos; // Alignment is framing, never an object layout.
    padding(r);
    if (flags != ((!depth || (!strcmp(parent, "XCon") && !strcmp(name, "TYPE"))) ? 192 : 0) ||
        !number(r, &length) || length > r->size - r->pos) return 0;
    const uint8_t *payload = r->bytes + r->pos;
    r->pos += length;
    int container = 0, allowed = 0;
    if (!depth) {
        allowed = !strcmp(name, "XCon") && length == 6 &&
            !memcmp(payload, "\xbe\xba\xfe\xca\x00\x02", 6);
        container = 1;
    } else if (!strcmp(parent, "XCon")) {
        allowed = !strcmp(name, "TYPE") || !strcmp(name, "VER") ||
            !strcmp(name, "MaskInfo") || !strcmp(name, "Blk");
        container = !strcmp(name, "MaskInfo") || !strcmp(name, "Blk");
    } else if (!strcmp(parent, "MaskInfo")) {
        allowed = !strcmp(name, "Hdr") || !strcmp(name, "MaskIndex");
        if (!strcmp(name, "MaskIndex")) {
            uint8_t index[4];
            put32(index, *count);
            if (*count >= MAX_ROOTS || length != 4 || memcmp(payload, index, 4)) return 0;
            root = &roots[(*count)++];
            container = 1;
        }
    } else if (root && !strcmp(parent, "MaskIndex")) {
        allowed = !strcmp(name, "UserInfo") || !strcmp(name, "MaskType") ||
            !strcmp(name, "CompParam") || !strcmp(name, "Map") || !strcmp(name, "Cover");
        container = !strcmp(name, "UserInfo") || !strcmp(name, "Cover");
        if (container && length) return 0;
        if (!strcmp(name, "UserInfo") && ++root->users != 1) return 0;
        if (!strcmp(name, "Cover") && ++root->covers != 1) return 0;
        if (!strcmp(name, "Map") && ++root->maps != 1) return 0;
        if (!strcmp(name, "MaskType") &&
            (++root->masks != 1 || length != 4 || memcmp(payload, "\0\0\0\0", 4))) return 0;
        if (!strcmp(name, "CompParam")) {
            if (++root->comps != 1 || length != sizeof(root->comp)) return 0;
            memcpy(root->comp, payload, sizeof(root->comp));
        }
    } else if (root && !strcmp(parent, "UserInfo")) {
        allowed = !strcmp(name, "Info") || !strcmp(name, "Name");
        if (!strcmp(name, "Info") && (++root->infos != 1 || length != 36)) return 0;
        if (!strcmp(name, "Name")) {
            if (++root->names != 1 || length > 1024 * 1024) return 0;
            root->name = payload;
            root->nameSize = length;
        }
    } else if (root && !strcmp(parent, "Cover")) {
        allowed = (!strcmp(name, "Hdr") && length == 12) ||
            (!strcmp(name, "Vec") && length == 24);
    } else if (!strcmp(parent, "Blk")) {
        allowed = !strcmp(name, "Hdr") || !strcmp(name, "Idx") || !strcmp(name, "dat");
    }
    if (!allowed) return 0;
    for (;;) {
        padding(r);
        if (r->pos >= r->size) return 0;
        if (r->bytes[r->pos] == 254) {
            ++r->pos;
            size_t span = r->pos - start, stored = 0;
            return number(r, &stored) && span == stored;
        }
        if (!container || !clearChunk(r, depth + 1, name, roots, count, root)) return 0;
    }
}

static int clearSnapshot(const void *bytes, uint64_t size, uint32_t count,
                         ClearRoot roots[MAX_ROOTS]) {
    Inspector r = {.bytes = bytes, .size = (size_t)size};
    uint32_t found = 0;
    if (!clearChunk(&r, 0, "", roots, &found, NULL)) goto failed;
    padding(&r);
    if (r.pos != r.size || found != count) goto failed;
    for (uint32_t i = 0; i < found; ++i)
        if (roots[i].names != 1 || roots[i].infos != 1 || roots[i].comps != 1 ||
            roots[i].masks != 1 || roots[i].users != 1) goto failed;
    return 1;
failed:
    fprintf(stderr, "clear-mask requires proven drawing/Hdr/Vec-only roots; "
        "unknown, CoverData, zone or oversized Name semantics refused\n");
    return 0;
}

// Foundation's original parser/writer policy, using public object methods from C.
// No ImageProcessing/private objects, invented C++ layouts or native handles here.
typedef void (*MessageFn)(void);
typedef struct {
    MessageFn send;
    void *(*selector)(const char *);
    void *(*classNamed)(const char *);
} JSONRuntime;

static void *jsonObject(const JSONRuntime *rt, void *json, void *data) {
    return ((void *(*)(void *, void *, void *, unsigned long, void **))rt->send)(
        json, rt->selector("JSONObjectWithData:options:error:"), data, 0, NULL);
}

static int cleanName(const ClearRoot *source, uint8_t **owned, size_t *size) {
    *size = source->nameSize;
    if (!*size) return 1;
    void *library = dlopen("/System/Library/Frameworks/Foundation.framework/Foundation", RTLD_NOW | RTLD_LOCAL);
    JSONRuntime rt = {0};
    if (!library) return 0;
    rt.send = (MessageFn)dlsym(library, "objc_msgSend");
    rt.selector = (void *(*)(const char *))dlsym(library, "sel_registerName");
    rt.classNamed = (void *(*)(const char *))dlsym(library, "objc_getClass");
    if (!rt.send || !rt.selector || !rt.classNamed) return 0;
#define SEND0(object, method) ((void *(*)(void *, void *))rt.send)(object, rt.selector(method))
#define SEND1(object, method, value) ((void *(*)(void *, void *, void *))rt.send)(object, rt.selector(method), value)
    void *pool = SEND0(SEND0(rt.classNamed("NSAutoreleasePool"), "alloc"), "init");
    int result = 0;
    if (!pool) return 0;
    void *json = rt.classNamed("NSJSONSerialization"), *dictClass = rt.classNamed("NSDictionary");
    void *dataClass = rt.classNamed("NSData"), *stringClass = rt.classNamed("NSString");
    if (!json || !dictClass || !dataClass || !stringClass) goto done;
    void *data = ((void *(*)(void *, void *, const void *, unsigned long))rt.send)(
        dataClass, rt.selector("dataWithBytes:length:"), source->name, (unsigned long)*size);
    if (!data) goto done;
    void *dict = jsonObject(&rt, json, data);
    if (!dict || !((_Bool (*)(void *, void *, void *))rt.send)(dict, rt.selector("isKindOfClass:"), dictClass)) {
        result = 1; goto done; // Original ignores generator lookup errors.
    }
    void *generatorKey = SEND1(stringClass, "stringWithUTF8String:", (void *)"MaskGenerator");
    void *generator = SEND1(dict, "objectForKey:", generatorKey);
    const char *values[] = {"AISubject", "AIBackground", "AISkin"};
    int matches = 0;
    for (size_t i = 0; i < 3; ++i) {
        void *value = SEND1(stringClass, "stringWithUTF8String:", (void *)values[i]);
        if (((_Bool (*)(void *, void *, void *))rt.send)(generator, rt.selector("isEqual:"), value)) matches = 1;
    }
    if (!matches) { result = 1; goto done; }
    const char *keys[] = {"MaskGenerator", "SkinOptions"};
    for (size_t i = 0; i < 2; ++i) {
        // Reparse and pretty-print EACH setter, as at ImageProcessing 0x99b0.
        dict = jsonObject(&rt, json, data);
        if (!dict || !((_Bool (*)(void *, void *, void *))rt.send)(dict, rt.selector("isKindOfClass:"), dictClass)) goto done;
        void *mutable = SEND0(dict, "mutableCopy");
        if (!mutable) goto done;
        void *key = SEND1(stringClass, "stringWithUTF8String:", (void *)keys[i]);
        ((void (*)(void *, void *, void *))rt.send)(mutable, rt.selector("removeObjectForKey:"), key);
        int valid = ((_Bool (*)(void *, void *, void *))rt.send)(json, rt.selector("isValidJSONObject:"), mutable);
        data = valid ? ((void *(*)(void *, void *, void *, unsigned long, void **))rt.send)(
            json, rt.selector("dataWithJSONObject:options:error:"), mutable, 1, NULL) : NULL;
        ((void (*)(void *, void *))rt.send)(mutable, rt.selector("release"));
        if (!data) {
            fprintf(stderr, "AI metadata intermediate JSON cannot be serialized; refusing publication\n");
            goto done;
        }
    }
    unsigned long length = ((unsigned long (*)(void *, void *))rt.send)(data, rt.selector("length"));
    const void *bytes = SEND0(data, "bytes");
    if (!length || length > 1024 * 1024 || !bytes) goto done;
    *owned = malloc(length);
    if (!*owned) goto done;
    memcpy(*owned, bytes, length);
    *size = length;
    result = 1;
done:
    ((void (*)(void *, void *))rt.send)(pool, rt.selector("drain"));
#undef SEND0
#undef SEND1
    // As with ImageCore, do not unload a framework containing runtime classes.
    return result;
}

// Output is ONLY the selected root's new owned copy, with owning index remapped
// to zero by native Save64. The original loaded pack/list remains unchanged.
static int mutateRoot(const API *api, uint32_t head, uint32_t source,
                       const uint32_t *loaded, uint32_t loadedCount,
                       uint32_t width, uint32_t height, const ExpectedRoot *root,
                       const Arrow *before, uint32_t ordinal, const char *operation,
                       const char *path) {
    char basename[NAME_MAX + 1] = {0};
    int parent = outputParent(path, basename);
    if (parent < 0) { fprintf(stderr, "Mutation output requires /private/tmp nonsymlink parents\n"); return 2; }
    int fd = openat(parent, basename, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600);
    if (fd < 0) { fprintf(stderr, "Exclusive mutation output: %s\n", strerror(errno)); close(parent); return 1; }
    ExpectedRoot expected = *root;
    Arrow wanted[PACK_ARROWS] = {0}, actual[PACK_ARROWS] = {0};
    memcpy(wanted, before, root->count * sizeof(*before));
    uint32_t destination = 0, reloaded = 0, cleared = 0;
    void *sourceSave = NULL, *sourceAfter = NULL, *saved = NULL, *resaved = NULL;
    uint64_t sourceSize = 0, afterSize = 0, size = 0, resavedSize = 0;
    int result = 1, ownsDestination = 0, ownsReloaded = 0, ownsCleared = 0;
    int clearMask = !strcmp(operation, "clear-mask");
    ClearRoot snapshots[MAX_ROOTS] = {0}, outputSnapshot[MAX_ROOTS] = {0};
    uint8_t *cleanedName = NULL;
    size_t nameSize = 0;
    uint32_t selected = 0;
    int32_t id = 0;
    if (!saveBounded(api, head, &sourceSize, &sourceSave)) goto cleanup;
    if (clearMask) {
        while (selected < loadedCount && loaded[selected] != source) ++selected;
        if (selected == loadedCount ||
            !clearSnapshot(sourceSave, sourceSize, loadedCount, snapshots) ||
            !cleanName(&snapshots[selected], &cleanedName, &nameSize)) goto cleanup;
    } else id = root->count ? before[ordinal].runtimeID : 0;
    int status;
    if (clearMask) {
        status = api->IC_MaskClear(source, &cleared);
        // Retain a fresh returned handle BEFORE testing status, including error.
        ownsCleared = fresh(cleared, loaded, loadedCount);
        if (status || !ownsCleared) {
            fprintf(stderr, "IC_MaskClear failed status=%d or output aliases loaded handles\n", status);
            goto cleanup;
        }
        expected.type = 0;
        expected.count = 0;
        expected.pixel = 0;
        if (!verifyPackRoot(api, cleared, width, height, &expected, actual)) goto cleanup;
        // Original LocalAdjustmentMask 0x46d8..4708 restores ONLY nonzero type.
        if (root->type) {
            status = api->IC_MaskCoverSetType(cleared, &destination, root->type);
        } else {
            destination = cleared;
            ownsCleared = 0; // Transfer, never free this handle twice.
        }
        expected.type = root->type;
    } else if (!strcmp(operation, "delete")) {
        status = api->IC_MaskCoverArrowsDelete(source, &destination, id);
        --expected.count;
        memmove(wanted + ordinal, wanted + ordinal + 1, (expected.count - ordinal) * sizeof(*wanted));
    } else if (!strcmp(operation, "clear")) {
        status = api->IC_MaskCoverArrowsClear(source, &destination);
        expected.count = 0;
    } else {
        int sourceOnly = operation[0] == 's';
        int destinationOnly = operation[0] == 'd';
        uint32_t mode = (uint32_t)(operation[sourceOnly ? 6 : (destinationOnly ? 4 : 5)] - '0');
        // Deliberately asymmetric finite pairs; no coordinate-space semantics.
        Point first = {0.0625f, 0.9375f};
        Point second = {0.8125f, 0.1875f};
        // ImageProcessing 0x6ca4 forwards the selected POD's existing second
        // pair. Copy storage without evaluating NaNs or changing signed zero.
        // Destination-only (measured, NATIVE_REPAIR_DESTINATION_MOVE_NOTES)
        // forwards the existing source pair instead: the source never follows.
        if (sourceOnly) memcpy(&second, &before[ordinal].second, sizeof(second));
        if (destinationOnly) memcpy(&first, &before[ordinal].first, sizeof(first));
        status = api->IC_MaskCoverArrowsSetPlacement(source, &destination, id, first, second, mode);
        memcpy(&wanted[ordinal].first, &first, sizeof(first));
        memcpy(&wanted[ordinal].second, &second, sizeof(second));
        wanted[ordinal].options |= 0x10;
        for (uint32_t i = 0; i < expected.count; ++i) {
            wanted[i].options &= ~UINT32_C(4);
            if (mode == 1 && i != ordinal) wanted[i].options |= 4;
        }
    }
    ownsDestination = fresh(destination, loaded, loadedCount) && (!ownsCleared || destination != cleared);
    if (status || !ownsDestination) {
        fprintf(stderr, "Mutation failed status=%d or output aliases loaded handles\n", status);
        goto cleanup;
    }
    // The copied handle is published as a single-root pack, never a rewritten
    // version of the caller's pack. Source list equality is checked below.
    if (api->IC_SetNextMask(destination, 0)) goto cleanup;
    if (clearMask && cleanedName && api->IC_MaskSetDataBlock64(destination, 1, nameSize, cleanedName)) goto cleanup;
    for (uint32_t i = 0; i < expected.count; ++i) vectorBytes(&wanted[i], expected.vectors[i]);
    if (!verifyPackRoot(api, destination, width, height, &expected, actual) ||
        !sameIDs(wanted, actual, expected.count) ||
        !verifyPackRoot(api, source, width, height, root, actual) ||
        !sameIDs(before, actual, root->count) ||
        !saveBounded(api, head, &afterSize, &sourceAfter) ||
        sourceSize != afterSize || memcmp(sourceSave, sourceAfter, (size_t)sourceSize)) {
        fprintf(stderr, "Mutation source/destination preservation failed\n"); goto cleanup;
    }
    if (!saveBounded(api, destination, &size, &saved) ||
        !inspect(saved, size, expected.type, expected.count, wanted)) goto cleanup;
    if (clearMask) {
        const uint8_t *name = cleanedName ? cleanedName : snapshots[selected].name;
        // Clear-copy skips CompParam copying (0x1249890..98); init defaults at
        // 0x12490bc..cc survive. Nondefault native-wrapper probes confirm reset.
        static const uint8_t clearComp[16] = {1, 0, 0, 0, 0, 0, 0x80, 0x3f};
        if (!clearSnapshot(saved, size, 1, outputSnapshot) || outputSnapshot[0].maps ||
            memcmp(clearComp, outputSnapshot[0].comp, sizeof(clearComp)) ||
            outputSnapshot[0].nameSize != nameSize || memcmp(name, outputSnapshot[0].name, nameSize)) {
            fprintf(stderr, "Clear Name/default CompParam/canonical empty drawing verification failed\n");
            goto cleanup;
        }
    }
    // This roundtrip loads ONLY our just-produced native Save64, not arbitrary bytes.
    status = api->IC_MaskLoad64(size, saved, &reloaded, 0);
    ownsReloaded = reloaded != destination && (!ownsCleared || reloaded != cleared) &&
        fresh(reloaded, loaded, loadedCount);
    if (status || !ownsReloaded) { fprintf(stderr, "Mutation roundtrip load failed\n"); goto cleanup; }
    uint32_t next = UINT32_MAX;
    if (api->IC_GetNextMask(reloaded, &next) || next ||
        !verifyPackRoot(api, reloaded, width, height, &expected, actual) ||
        !saveBounded(api, reloaded, &resavedSize, &resaved) ||
        resavedSize != size || memcmp(saved, resaved, (size_t)size)) {
        fprintf(stderr, "Mutation save/load/save preservation failed\n"); goto cleanup;
    }
    size_t offset = 0;
    while (offset < size) {
        ssize_t n = write(fd, (const uint8_t *)saved + offset, (size_t)size - offset);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) { fprintf(stderr, "Mutation output write failed\n"); goto cleanup; }
        offset += (size_t)n;
    }
    result = 0;
cleanup:
    free(cleanedName);
    if (sourceSave && api->IC_MaskSaveFree(sourceSave)) result = 1;
    if (sourceAfter && api->IC_MaskSaveFree(sourceAfter)) result = 1;
    if (saved && api->IC_MaskSaveFree(saved)) result = 1;
    if (resaved && api->IC_MaskSaveFree(resaved)) result = 1;
    if (ownsReloaded) {
        if (api->IC_SetNextMask(reloaded, 0)) result = 1;
        if (api->IC_MaskFree(reloaded)) result = 1;
    }
    if (ownsDestination) {
        if (api->IC_SetNextMask(destination, 0)) result = 1;
        if (api->IC_MaskFree(destination)) result = 1;
    }
    if (ownsCleared) {
        if (api->IC_SetNextMask(cleared, 0)) result = 1;
        if (api->IC_MaskFree(cleared)) result = 1;
    }
    if (close(fd)) result = 1;
    if (result && unlinkat(parent, basename, 0)) fprintf(stderr, "Mutation failed-output removal failed\n");
    if (close(parent)) result = 1;
    if (!result) printf("mutation operation=%s ordinal=%u lookedUpID=%d coverType=%u arrows=%u "
        "sourcePack=byte-identical outputRoots=1 bytes=%llu saveLoadSave=identical\n",
        operation, ordinal, id, root->type, expected.count, (unsigned long long)size);
    return result;
}

static int usage(const char *tool) {
    fprintf(stderr, "Usage: %s ImageCore generate|transition-zero /private/tmp/... width height "
        "empty|filled coverType arrowType count\n"
        "width/height: 1..1024; coverType: 1,2,101,102; arrowType: 0,1,2; count: 1..3.\n"
        "transition-zero requires coverType 2; these modes load only their own Save64.\n"
        "       %s ImageCore check-pack PACK width height UUID coverType pixel VecHexCSV "
        "[UUID coverType pixel VecHexCSV ...]\n"
        "check-pack: ONLY caller-known valid Swift/native-generated synthetic packs; "
        "regular nonsymlink <=64MiB. NOT a nativeLoad security claim.\n"
        "1..32 roots, 0..32 arrows/root; coverType 0,1,2,101,102; pixel 0..255 "
        "or pattern (65x70 only).\n"
        "VecHexCSV: '-' or comma-separated 48-hex serialized Vec records "
        "(type, four Float32 bit patterns, options; LE). No runtimeID.\n"
        "       %s ImageCore mutate-pack PACK /private/tmp/OUT width height ROOT ARROW "
        "delete|clear|clear-mask|place0|place1|place2|source0|source1|source2|dest0|dest1|dest2 "
        "UUID coverType pixel VecHexCSV [...]\n"
        "ROOT/ARROW: zero-based ordinals; clear/clear-mask require ARROW=0 (also on empty root).\n"
        "clear clears arrows ONLY; clear-mask clears drawing+arrows, restores nonzero CoverType, "
        "and removes AI metadata using the original two-pass JSON policy.\n"
        "clear-mask refuses unknown/CoverData/zone/non-drawing roots and Name >1MiB.\n"
        "Placement uses fixed pairs (0.0625,0.9375),(0.8125,0.1875). "
        "Source-only uses the same fixed source and exact existing destination bits. "
        "Destination-only uses the exact existing source bits and the fixed destination pair "
        "(measured: the source never follows a destination move). "
        "Output is the selected mutated root ONLY; input pack unchanged.\n", tool, tool, tool);
    return 2;
}

static int checkPack(int argc, char **argv) {
    uint32_t width = 0, height = 0;
    int mutation = !strcmp(argv[2], "mutate-pack");
    int groupStart = mutation ? 10 : 6, dimension = mutation ? 5 : 4;
    uint32_t selected = 0, ordinal = 0;
    ExpectedRoot roots[MAX_ROOTS] = {0};
    if (argc < groupStart + 4 || argc > groupStart + 4 * (int)MAX_ROOTS || (argc - groupStart) % 4 ||
        !parseUInt32(argv[dimension], &width) || !width || width > 1024 ||
        !parseUInt32(argv[dimension + 1], &height) || !height || height > 1024) return usage(argv[0]);
    uint32_t count = (uint32_t)(argc - groupStart) / 4;
    for (uint32_t i = 0; i < count; ++i) {
        ExpectedRoot *root = &roots[i];
        if (!parseUUID(argv[groupStart + i * 4], root->uuid) ||
            !parseUInt32(argv[groupStart + 1 + i * 4], &root->type) ||
            !(root->type <= 2 || root->type == 101 || root->type == 102) ||
            !parseVectors(argv[groupStart + 3 + i * 4], root)) return usage(argv[0]);
        const char *pixel = argv[groupStart + 2 + i * 4];
        if (!strcmp(pixel, "pattern")) {
            if (width != 65 || height != 70) return usage(argv[0]);
            root->pixel = PATTERN_PIXEL;
        } else if (!parseUInt32(pixel, &root->pixel) || root->pixel > 255) return usage(argv[0]);
    }
    if (mutation) {
        const char *op = argv[9];
        if (!parseUInt32(argv[7], &selected) || selected >= count ||
            !parseUInt32(argv[8], &ordinal) ||
            (strcmp(op, "delete") && strcmp(op, "clear") && strcmp(op, "clear-mask") && strcmp(op, "place0") &&
             strcmp(op, "place1") && strcmp(op, "place2") && strcmp(op, "source0") &&
             strcmp(op, "source1") && strcmp(op, "source2") && strcmp(op, "dest0") &&
             strcmp(op, "dest1") && strcmp(op, "dest2")) ||
            ((!strcmp(op, "clear") || !strcmp(op, "clear-mask")) ?
                ordinal != 0 : ordinal >= roots[selected].count)) return usage(argv[0]);
        char basename[NAME_MAX + 1];
        int parent = outputParent(argv[4], basename);
        if (parent < 0) return usage(argv[0]);
        if (close(parent)) return 1;
    }
    uint64_t size = 0;
    void *input = readTrustedPack(argv[3], &size);
    if (!input) return 1;
    if (mutation && !strcmp(argv[9], "clear-mask")) {
        ClearRoot inputSnapshot[MAX_ROOTS] = {0};
        // Refuse unproven semantics before nativeLoad can discard any chunks.
        if (!clearSnapshot(input, size, count, inputSnapshot)) { free(input); return 1; }
    }
    API api = {0};
    if (!loadAPI(argv[1], &api)) { free(input); return 2; }
    uint32_t loaded[MAX_ROOTS] = {0}, head = 0, loadedCount = 0;
    Arrow observed[MAX_ROOTS][PACK_ARROWS] = {0};
    int result = 1;
    int status = api.IC_StaticInit();
    if (status) { fprintf(stderr, "StaticInit status=%d\n", status); goto cleanup; }
    status = api.IC_MaskLoad64(size, input, &head, 0);
    // Enumerate before comparisons so wrong expectations still clean all roots.
    while (head) {
        if (loadedCount == MAX_ROOTS || !fresh(head, loaded, loadedCount)) {
            fprintf(stderr, "Loaded list exceeds 32 roots or cycles\n");
            goto cleanup;
        }
        loaded[loadedCount++] = head;
        if (api.IC_GetNextMask(head, &head)) { fprintf(stderr, "GetNextMask failed\n"); goto cleanup; }
    }
    if (status || loadedCount != count) {
        fprintf(stderr, "Load/root count mismatch status=%d actual=%u expected=%u\n", status, loadedCount, count);
        goto cleanup;
    }
    for (uint32_t i = 0; i < count; ++i) {
        if (!verifyPackRoot(&api, loaded[i], width, height, &roots[i], observed[i])) {
            fprintf(stderr, "Readback failed root index=%u\n", i);
            goto cleanup;
        }
    }
    result = mutation ? mutateRoot(&api, loaded[0], loaded[selected], loaded, loadedCount,
        width, height, &roots[selected], observed[selected], ordinal, argv[9], argv[4]) : 0;
cleanup:
    // Each loaded root is independently owned. Detach every known link first.
    for (uint32_t i = 0; i < loadedCount; ++i)
        if (api.IC_SetNextMask(loaded[i], 0)) { fprintf(stderr, "Detach failed\n"); result = 1; }
    for (uint32_t i = 0; i < loadedCount; ++i)
        if (api.IC_MaskFree(loaded[i])) { fprintf(stderr, "MaskFree failed\n"); result = 1; }
    free(input);
    if (!result) {
        for (uint32_t i = 0; i < count; ++i) {
            printf("root index=%u uuid=%s coverType=%u arrowCount=%u pixel=%s pixels=%u\n",
                i, roots[i].uuid, roots[i].type, roots[i].count, argv[groupStart + 2 + i * 4], width * height);
            for (uint32_t j = 0; j < roots[i].count; ++j) {
                printf("root=%u arrow=%u runtimeID=%d Vec=", i, j, observed[i][j].runtimeID);
                for (size_t k = 0; k < 24; ++k) printf("%02x", roots[i].vectors[j][k]);
                putchar('\n');
            }
        }
        printf("verified mode=%s roots=%u width=%u height=%u bytes=%llu cleanup=ok\n",
            argv[2], count, width, height, (unsigned long long)size);
    }
    return result;
}

int main(int argc, char **argv) {
    if (argc >= 3 && (!strcmp(argv[2], "check-pack") || !strcmp(argv[2], "mutate-pack")))
        return checkPack(argc, argv);
    uint32_t width = 0, height = 0, type = 0, arrowType = 0, count = 0;
    if (argc != 10) return usage(argv[0]);
    int transition = !strcmp(argv[2], "transition-zero");
    int filled = !strcmp(argv[6], "filled");
    if ((!transition && strcmp(argv[2], "generate")) ||
        !parseUInt32(argv[4], &width) || !width || width > 1024 ||
        !parseUInt32(argv[5], &height) || !height || height > 1024 ||
        (!filled && strcmp(argv[6], "empty")) ||
        !parseUInt32(argv[7], &type) || !(type == 1 || type == 2 || type == 101 || type == 102) ||
        (transition && type != 2) || !parseUInt32(argv[8], &arrowType) || arrowType > 2 ||
        !parseUInt32(argv[9], &count) || !count || count > MAX_ARROWS) return usage(argv[0]);
    char basename[NAME_MAX + 1] = {0};
    int parent = outputParent(argv[3], basename);
    if (parent < 0) { fprintf(stderr, "Output must be below /private/tmp with nonsymlink parents\n"); return 2; }
    int fd = openat(parent, basename, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600);
    if (fd < 0) { fprintf(stderr, "Exclusive output failed: %s\n", strerror(errno)); close(parent); return 1; }
    API api = {0};
    int result = 2;
    // Slots include returned handles even on native failure, for unique cleanup.
    uint32_t owned[8] = {0};
    size_t ownedCount = 0;
    void *saved = NULL, *resaved = NULL;
    uint64_t size = 0, resavedSize = 0;
    Arrow expected[3] = {0}, loadedArrows[3] = {0};
    uint32_t typed = 0, current = 0, reloaded = 0;
    if (!loadAPI(argv[1], &api)) goto cleanup;
    result = 1;
#define REQUIRE(call) do { int status = (call); if (status) { \
    fprintf(stderr, "%s status=%d\n", #call, status); goto cleanup; \
} } while (0)
#define NEW_HANDLE(call) do { \
    uint32_t *out = &owned[ownedCount++]; \
    REQUIRE(call); \
    if (!fresh(*out, owned, ownedCount - 1)) { \
        fprintf(stderr, "Zero/aliased owned output\n"); goto cleanup; \
    } \
    current = *out; \
} while (0)
    REQUIRE(api.IC_StaticInit());
    NEW_HANDLE(api.IC_MaskCreate(width, height, out));
    REQUIRE(api.IC_MaskSetDataBlock64(current, 0, 36, seed));
    if (!verify(&api, current, width, height, 0, 0, expected, 0, NULL, 1)) goto cleanup;
    if (filled) NEW_HANDLE(api.IC_MaskFill(current, out));
    uint32_t source = current;
    NEW_HANDLE(api.IC_MaskCoverSetType(current, out, type));
    typed = current;
    int pixel = filled ? 255 : 0;
    if (!verify(&api, source, width, height, 0, pixel, expected, 0, NULL, 1) ||
        !verify(&api, typed, width, height, type, pixel, expected, 0, NULL, 1)) goto cleanup;
    for (uint32_t i = 0; i < count; ++i) {
        uint32_t previous = current;
        int32_t id = -1;
        NEW_HANDLE(api.IC_MaskCoverArrowsInsert(current, out, arrowType,
                   points[i][0], points[i][1], &id));
        expected[i] = (Arrow){arrowType, 0, id, points[i][0], points[i][1]};
        if (id <= 0 || !verify(&api, previous, width, height, type, pixel, expected, i, NULL, 1) ||
            !verify(&api, current, width, height, type, pixel, expected, i + 1, NULL, 1)) goto cleanup;
    }
    if (transition) {
        uint32_t previous = current;
        NEW_HANDLE(api.IC_MaskCoverSetType(current, out, 0));
        if (!verify(&api, previous, width, height, type, pixel, expected, count, NULL, 1)) goto cleanup;
        type = 0;
    }
    if (!verify(&api, current, width, height, type, pixel, expected, count, NULL, 1)) goto cleanup;
    REQUIRE(api.IC_MaskSave64(&size, &saved, current, 0));
    if (!saved || !size || size > MAX_BYTES || !inspect(saved, size, type, count, expected)) goto cleanup;
    // Absolutely no external input or transformed bytes ever reach Load64.
    NEW_HANDLE(api.IC_MaskLoad64(size, saved, out, 0));
    reloaded = current;
    if (!verify(&api, reloaded, width, height, type, pixel, expected, count, loadedArrows, 0)) goto cleanup;
    REQUIRE(api.IC_MaskSave64(&resavedSize, &resaved, reloaded, 0));
    if (!resaved || resavedSize != size || memcmp(saved, resaved, (size_t)size)) {
        fprintf(stderr, "Save/load/save byte equality failed\n"); goto cleanup;
    }
    for (uint32_t i = 0; i < count; ++i)
        printf("arrow=%u type=%u options=%u runtimeID=%d loadedID=%d points=%08x,%08x,%08x,%08x\n",
               i, expected[i].type, expected[i].options, expected[i].runtimeID,
               loadedArrows[i].runtimeID, bits(expected[i].first.x), bits(expected[i].first.y),
               bits(expected[i].second.x), bits(expected[i].second.y));
    size_t offset = 0;
    while (offset < size) {
        ssize_t n = write(fd, (const char *)saved + offset, (size_t)size - offset);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) { fprintf(stderr, "Output write failed\n"); goto cleanup; }
        offset += (size_t)n;
    }
    result = 0;
cleanup:
    if (resaved && api.IC_MaskSaveFree(resaved)) { fprintf(stderr, "ResaveFree failed\n"); result = 1; }
    if (saved && api.IC_MaskSaveFree(saved)) { fprintf(stderr, "SaveFree failed\n"); result = 1; }
    for (size_t i = 0; i < ownedCount; ++i) {
        if (!owned[i]) continue;
        int duplicate = 0;
        for (size_t j = 0; j < i; ++j) if (owned[j] == owned[i]) duplicate = 1;
        if (!duplicate && api.IC_MaskFree(owned[i])) { fprintf(stderr, "MaskFree failed\n"); result = 1; }
    }
    if (close(fd)) { fprintf(stderr, "Output close failed\n"); result = 1; }
    if (result && unlinkat(parent, basename, 0)) fprintf(stderr, "Failed-output removal failed\n");
    if (close(parent)) { fprintf(stderr, "Output directory close failed\n"); result = 1; }
    if (!result) printf("verified mode=%s uuid=%s coverType=%u arrowType=%u arrows=%u "
        "pixels=%u pixel=%d bytes=%llu saveLoadSave=identical cleanup=ok\n", argv[2], seed,
        type, arrowType, count, width * height, filled ? 255 : 0, (unsigned long long)size);
    return result;
}
