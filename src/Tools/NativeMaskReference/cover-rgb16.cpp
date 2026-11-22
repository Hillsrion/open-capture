// Opt-in geometry sidecar: read output 21 for the fixed textured DNG only.
#include <dlfcn.h>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <memory>

#if !defined(__aarch64__) || defined(__arm64e__)
#error "Requires the inspected arm64 ABI"
#endif

template<typename T>
static T field(const void *p, size_t offset) {
    T value;
    std::memcpy(&value, static_cast<const uint8_t *>(p) + offset, sizeof(value));
    return value;
}

extern "C" int captureCoverRGB16(void *anchor, const void *file, int width, int height, int edge) {
    if (!file || width != 320 || height != 256 || edge < 0 || edge > 1) return 1;
    Dl_info info = {};
    if (!dladdr(anchor, &info)) return 2;
    const uintptr_t base = reinterpret_cast<uintptr_t>(info.dli_fbase);
    // geometry.c verified the ImageCore UUID and public update entry.
    if (reinterpret_cast<uintptr_t>(anchor) - base != 0x11db134) return 2;
    constexpr uintptr_t globalOffset = 0x110a6ac, prepareOffset = 0x1139bf4;
    const auto *mapped = reinterpret_cast<const void *>(base);
    if (field<uint32_t>(mapped, globalOffset) != 0xa9bd57f6 ||
        field<uint32_t>(mapped, prepareOffset) != 0xd10183ff) return 3;

    // IC_MaskCoverUpdate 0x11db364..0x11db37c borrows the same real image
    // rep and passes an owned shared_ptr output by reference. The helper
    // neither fabricates a CImageBuffer nor mutates native private storage.
    using Shared = std::shared_ptr<const void>;
    static_assert(sizeof(Shared) == 16);
    const auto global = reinterpret_cast<Shared (*)()>(base + globalOffset)();
    if (!global) return 4;
    const auto core = field<const void *>(global.get(), 0x10);
    if (!core) return 4;
    const auto prepare = reinterpret_cast<int (*)(const void *, const void *, Shared &, int, bool)>(base + prepareOffset);
    Shared prepared;
    if (prepare(core, file, prepared, 21, true) || !prepared) return 5;

    const void *buffer = prepared.get();
    if (field<int32_t>(buffer, 0x18) || field<int32_t>(buffer, 0x1c) ||
        field<int32_t>(buffer, 0x20) != width || field<int32_t>(buffer, 0x24) != height ||
        field<int32_t>(buffer, 0x28) != 3) return 6;
    const auto data = field<const uint8_t *>(buffer, 0x40);
    const auto stride = field<int64_t>(buffer, 0x38);
    const auto bytes = field<uint64_t>(buffer, 0x48);
    const size_t rowBytes = size_t(width) * 6;
    if (!data || stride < int64_t(rowBytes) || stride > int64_t(rowBytes) + 4096 ||
        bytes < uint64_t(stride) * height) return 7;
    char name[32];
    std::snprintf(name, sizeof(name), "cover-rgb16-%d.rgb", edge);
    FILE *fileOut = std::fopen(name, "wbx");
    if (!fileOut) return 8;
    bool ok = true;
    for (int y = 0; y < height && ok; ++y)
        ok = std::fwrite(data + y * stride, rowBytes, 1, fileOut) == 1;
    return std::fclose(fileOut) || !ok ? 9 : 0;
}
