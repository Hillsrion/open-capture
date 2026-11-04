// Bounded synthetic metadata oracle; see COVER_ARROWS_NOTES.md for disassembly.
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
typedef int (*SetTypeFn)(uint32_t, uint32_t *, uint32_t);
// x0=input, x1=output*, w2=type, s0..s3=two HFAs, x3=optional int ID*.
typedef int (*InsertFn)(uint32_t, uint32_t *, uint32_t, Point, Point, int32_t *);
typedef int (*InfoFn)(uint32_t, uint32_t, Arrow *, uint32_t *);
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
    TwoFn IC_MaskFill, IC_MaskCoverGetType, IC_MaskCoverArrowsGetCount, IC_GetNextMask;
    SetTypeFn IC_MaskCoverSetType;
    InsertFn IC_MaskCoverArrowsInsert;
    InfoFn IC_MaskCoverArrowsGetInfo;
    SetDataFn IC_MaskSetDataBlock64;
    GetDataFn IC_MaskGetDataBlock64;
    SampleFn IC_MaskSampleInt;
    SaveFn IC_MaskSave64;
    SaveFreeFn IC_MaskSaveFree;
    LoadFn IC_MaskLoad64;
} API;

#define MAX_ARROWS 3u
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
    LOAD(IC_GetNextMask, TwoFn);
    LOAD(IC_MaskCoverGetType, TwoFn);
    LOAD(IC_MaskCoverArrowsGetCount, TwoFn);
    LOAD(IC_MaskCoverSetType, SetTypeFn);
    LOAD(IC_MaskCoverArrowsInsert, InsertFn);
    LOAD(IC_MaskCoverArrowsGetInfo, InfoFn);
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
            put32(wanted, arrow->type);
            put32(wanted + 4, bits(arrow->first.x));
            put32(wanted + 8, bits(arrow->first.y));
            put32(wanted + 12, bits(arrow->second.x));
            put32(wanted + 16, bits(arrow->second.y));
            put32(wanted + 20, arrow->options);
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
    if (!ok || r.pos != r.size || r.covers != 1 || r.headers != 1 || r.vectors != count) {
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

static int usage(const char *tool) {
    fprintf(stderr, "Usage: %s ImageCore generate|transition-zero /private/tmp/... width height "
        "empty|filled coverType arrowType count\n"
        "width/height: 1..1024; coverType: 1,2,101,102; arrowType: 0,1,2; count: 1..3.\n"
        "transition-zero requires coverType 2; no input archive is accepted.\n", tool);
    return 2;
}

int main(int argc, char **argv) {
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
