#!/bin/bash
# Run after swift test -c release. The product and test modules must be from the same revision.
set -euo pipefail
fixtures=()
if [ "$#" -ge 2 ] && [ "$1" = --detector ]; then
    shift
    files=()
    for file in "$@"; do
        test -f "$file"
        files+=("$(cd "$(dirname "$file")" && pwd -P)/$(basename "$file")")
    done
elif [ "$#" -eq 1 ] || [ "$#" -eq 2 ]; then
    for folder in "$@"; do fixtures+=("$(cd "$folder" && pwd -P)"); done
else
    echo "Expected duo and optional single portrait directories or --detector followed by image copies" >&2
    exit 2
fi
cd "$(dirname "$0")/../.."
build=".build/arm64-apple-macosx/release"
work=$(mktemp -d "${TMPDIR:-/tmp}/OpenC1-Retouch.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
ln -s "$PWD/$build/CaptureOneReconstructed_AppCoreShared.bundle" "$work/"
ln -s "$PWD/$build/CaptureOneReconstructed_ImageCore.bundle" "$work/"
grep -v '/CaptureOneApp.build/' "$build/CaptureOneApp.product/Objects.LinkFileList" > "$work/objects"
swiftc -O -parse-as-library -package-name src -swift-version 5 \
    -I "$build/Modules" -I Sources/CTurboJPEG -I Sources/CLibJXL \
    -Xcc "-I$(pkg-config --variable=includedir libturbojpeg)" -Xcc "-I$(pkg-config --variable=includedir libjxl)" \
    -Xcc "-fmodule-map-file=$build/RawSensorBridge.build/module.modulemap" \
    -L "$(pkg-config --variable=libdir libturbojpeg)" -lturbojpeg \
    -L "$(pkg-config --variable=libdir libjxl)" -ljxl \
    -L "$(pkg-config --variable=libdir libraw_r)" -lraw_r \
    -Xlinker -filelist -Xlinker "$work/objects" Tools/RetouchSelectorCheck/{main,DetectorCheck}.swift -o "$work/check"
if [ "${#fixtures[@]}" -gt 0 ]; then
    "$work/check" "${fixtures[@]}"
else
    frameworks="$(cd .. && pwd -P)/Capture One.app/Contents/Frameworks"
    core="$frameworks/ImageCore.framework/Versions/A/ImageCore"
    processing="$frameworks/ImageProcessing.framework/Versions/A/ImageProcessing"
    xcrun dwarfdump --uuid "$core" | grep -F 'DFACE8CC-189A-3559-BF5B-A7A652FFCBBB (arm64)'
    xcrun dwarfdump --uuid "$processing" | grep -F '0B2811A9-BD3B-3016-B81F-E3A66078ED73 (arm64)'
    clang++ -O2 -std=c++17 -fobjc-arc -framework Foundation -framework CoreGraphics -framework ImageIO \
        Tools/RetouchSelectorCheck/reference.mm -Wl,-rpath,"$frameworks" -o "$work/reference"
    ln -s "$(dirname "$processing")/Resources/AIModels" "$work/AIModels"
    (cd "$work" && ./reference "$core" "$processing" faces.bin "${files[@]}")
    "$work/check" --detector "$work/faces.bin" "${files[@]}"
fi
