// Standalone arm64 16.7.4.24 detector reference. run.sh checks both Mach-O
// UUIDs before invoking this tool in a disposable model directory.
// The output is a private little-endian stream of count + 19 floats per face.
#if !defined(__arm64__)
#error Requires the inspected arm64 libraries
#endif
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#include <chrono>
#include <cstdio>
#include <dlfcn.h>
@protocol BitmapMethods
- (id)initWithCGImage:(CGImageRef)cg
               format:(int)format
           colorSpace:(CFStringRef)space;
- (void *)bitmapRef;
@end
int main(int argc, char **argv) {
  @autoreleasepool {
    if (argc < 5)
      return 1;
    setbuf(stdout, nullptr);
    void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!lib || !dlopen(argv[2], RTLD_NOW | RTLD_LOCAL)) {
      fprintf(stderr, "%s\n", dlerror());
      return 2;
    }
    auto init = (int (*)())dlsym(lib, "IC_StaticInit");
    auto detect = (int (*)(void *, float **, int *))dlsym(
        lib, "IC_DetectFacesInBitmapV2");
    auto cleanup = (void (*)(float *))dlsym(lib, "IC_DetectedFacesFree");
    auto pref =
        (uint64_t (*)())dlsym(lib, "IC_GetPreferredBitmapSizeForFaceDetection");
    if (!init || !detect || !cleanup || !pref || init() != 0)
      return 3;
    auto size = pref();
    printf("preferred %d %d\n", int(size), int(size >> 32));
    Class cls = NSClassFromString(@"ICBitmap");
    if (!cls)
      return 4;
    FILE *out = fopen(argv[3], "wbx");
    if (!out)
      return 9;
    for (int n = 4; n < argc; ++n)
      @autoreleasepool {
        int edge = 1600;
        auto start = std::chrono::steady_clock::now();
        auto url =
            [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[n]]];
        CGImageSourceRef src =
            CGImageSourceCreateWithURL((__bridge CFURLRef)url, nil);
        if (!src)
          return 5;
        NSDictionary *opts = @{
          (__bridge id)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
          (__bridge id)kCGImageSourceCreateThumbnailWithTransform : @YES,
          (__bridge id)kCGImageSourceThumbnailMaxPixelSize : @(edge),
          (__bridge id)kCGImageSourceShouldCacheImmediately : @YES
        };
        CGImageRef image = CGImageSourceCreateThumbnailAtIndex(
            src, 0, (__bridge CFDictionaryRef)opts);
        CFRelease(src);
        if (!image)
          return 6;
        id<BitmapMethods> bitmap =
            [(id<BitmapMethods>)[cls alloc] initWithCGImage:image
                                                     format:20
                                                 colorSpace:kCGColorSpaceSRGB];
        printf("source %s %zu x %zu\n", url.lastPathComponent.UTF8String,
               CGImageGetWidth(image), CGImageGetHeight(image));
        CGImageRelease(image);
        if (!bitmap || ![bitmap bitmapRef])
          return 7;
        float *faces = nullptr;
        int count = 0;
        auto t = std::chrono::steady_clock::now();
        int status = detect([bitmap bitmapRef], &faces, &count);
        auto end = std::chrono::steady_clock::now();
        printf("status %d count %d detect %.3f total %.3f ms\n", status, count,
               std::chrono::duration<double, std::milli>(end - t).count(),
               std::chrono::duration<double, std::milli>(end - start).count());
        if (status || count < 0 || count > 256 || (count && !faces))
          return 8;
        if (fwrite(&count, sizeof(count), 1, out) != 1)
          return 10;
        if (count &&
            fwrite(faces, sizeof(float) * 19, count, out) != size_t(count))
          return 11;
        if (faces)
          cleanup(faces);
      }
    return fclose(out) == 0 ? 0 : 12;
  }
}
