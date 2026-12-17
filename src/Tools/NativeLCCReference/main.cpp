// Test-only 16.7.4.24 arm64 reference for a disposable copy of a RAW.
// POLCCGenerator at 0x1f1624 calls ICP_CreateLCCBuffer2 after setSource.
// A warning (45, 46, 47) may still return a profile. No lens overrides.
#include <chrono>
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <dlfcn.h>
#include <mach-o/loader.h>

#if !defined(__arm64__)
#error Requires the measured arm64 ABI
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

int main(int argc, char **argv) {
    if (argc != 5 || strlen(argv[4]) != 1 || argv[4][0] < '0' || argv[4][0] > '3') {
        fprintf(stderr, "usage: lcc ImageCore raw-copy new-file flags (1 omit dust, 2 technical camera)\n");
        return 2;
    }
    const auto flags = uint32_t(argv[4][0] - '0');
    setbuf(stdout, nullptr);
    void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!lib) { fprintf(stderr, "%s\n", dlerror()); return 3; }
    auto init = (int (*)())dlsym(lib, "IC_StaticInit");
    Dl_info info{};
    if (!init || !dladdr((void *)init, &info) ||
        !inspectedUUID(static_cast<const mach_header_64 *>(info.dli_fbase))) return 4;
    auto source = (void *(*)(const char *, const char *))dlsym(lib, "ICIF_Create");
    auto close = (void (*)(void *))dlsym(lib, "ICIF_Release");
    auto create = (int (*)(const char *))dlsym(lib, "ICP_Create");
    auto release = (int (*)(int))dlsym(lib, "ICP_Release");
    auto set = (int (*)(int, void *, const char *, int))dlsym(lib, "ICP_SetSource");
    auto generate = (int (*)(int, void **, uint32_t *, uint32_t, void *))dlsym(lib, "ICP_CreateLCCBuffer2");
    auto dispose = (void (*)(void *))dlsym(lib, "ICP_ReleaseLCCBuffer");
    if (!source || !close || !create || !release || !set || !generate || !dispose || init()) return 5;
    void *file = source(argv[2], nullptr);
    if (!file) return 6;
    int processor = create("LCC reference");
    if (processor < 0) { close(file); return 7; }
    int status = set(processor, file, "", 0);
    printf("source status %d\n", status);
    void *data = nullptr;
    uint32_t size = 0;
    bool ok = false;
    if (!status) {
        const auto start = std::chrono::steady_clock::now();
        status = generate(processor, &data, &size, flags, nullptr);
        auto elapsed = std::chrono::steady_clock::now() - start;
        printf("flags %u status %d bytes %u time %.3f ms\n", flags, status, size,
               std::chrono::duration<double, std::milli>(elapsed).count());
        if ((!status || (status >= 45 && status <= 47)) && data && size > 0) {
            if (auto out = fopen(argv[3], "wbx")) {
                auto written = fwrite(data, 1, size, out);
                ok = fclose(out) == 0 && written == size;
            } else perror("profile");
        }
        if (data) dispose(data);
    }
    int cleanup = release(processor);
    close(file);
    return ok && !cleanup ? 0 : 8;
}
