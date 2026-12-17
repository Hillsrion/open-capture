#!/bin/bash
# Run after swift test -c release. Pass copies of EOS R CR3 files.
set -euo pipefail
test "$#" -gt 0
files=()
for file in "$@"; do
    test -f "$file"
    files+=("$(cd "$(dirname "$file")" && pwd -P)/$(basename "$file")")
done
cd "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/OpenC1-LCC.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
build=".build/arm64-apple-macosx/${CONFIGURATION:-release}"
frameworks="$(cd .. && pwd -P)/Capture One.app/Contents/Frameworks"
clang++ -O2 -Wall -std=c++17 -framework Foundation -Wl,-rpath,"$frameworks" \
    Tools/NativeLCCReference/main.cpp -o "$work/reference"
grep -E '/(ImageCore|RawSensorBridge)\.build/' "$build/CaptureOneApp.product/Objects.LinkFileList" > "$work/objects"
swiftc -O -parse-as-library -package-name src -swift-version 5 \
    -I "$build/Modules" -I Sources/CTurboJPEG -I Sources/CLibJXL \
    -Xcc "-I$(pkg-config --variable=includedir libturbojpeg)" -Xcc "-I$(pkg-config --variable=includedir libjxl)" \
    -Xcc "-fmodule-map-file=$build/RawSensorBridge.build/module.modulemap" \
    -L "$(pkg-config --variable=libdir libturbojpeg)" -lturbojpeg \
    -L "$(pkg-config --variable=libdir libjxl)" -ljxl \
    -L "$(pkg-config --variable=libdir libraw_r)" -lraw_r \
    -Xlinker -filelist -Xlinker "$work/objects" Tools/NativeLCCReference/check.swift -o "$work/check"
ln -s "$PWD/$build/CaptureOneReconstructed_ImageCore.bundle" "$work/"
cd "$work"
for i in "${!files[@]}"; do
    cp "${files[$i]}" "$i.CR3"
    ./reference "$frameworks/ImageCore.framework/Versions/A/ImageCore" "$PWD/$i.CR3" "$PWD/$i.lcc" 1
    ./check "$PWD/$i.CR3" "$PWD/$i.lcc"
done
