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
    -I Sources/RawSensorBridge/include -L "$(pkg-config --variable=libdir libraw_r)" -lraw_r \
    "$build/RawSensorBridge.build/"{RawSensorBridge,Focus,LCCDust}.c.o Tools/NativeLCCReference/main.cpp -o "$work/reference"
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
if [[ "${CHECK_FIXTURES:-0}" == 1 ]]; then
    python3 Tools/NativeLCCReference/fixtures.py "$work/fixtures"
fi
cd "$work"
if [[ -d fixtures ]]; then
    for fixture in "$work"/fixtures/*.dng; do
        for flag in 0 1 2 3; do
            output="$fixture-$flag.lcc"
            ./reference "$frameworks/ImageCore.framework/Versions/A/ImageCore" "$fixture" "$output" "$flag" |
                tee "$output.log"
            status=$(awk '/^flags / {print $4}' "$output.log")
            ./check "$fixture" "$output" "$flag" "$status" "${fixture%.dng}"
        done
    done
fi
modes=(1 3)
if [[ "${CHECK_DUST:-0}" == 1 ]]; then modes=(0 1 2 3); fi
for i in "${!files[@]}"; do
    cp "${files[$i]}" "$i.CR3"
    if [[ "${CHECK_EIP:-0}" == 1 ]]; then
        printf '<Manifest><File><RawPath>%s.CR3</RawPath></File></Manifest>' "$i" > Manifest.xml
        zip -0 -q "$i.EIP" Manifest.xml "$i.CR3"
    fi
    for flags in "${modes[@]}"; do
        profile="$PWD/$i-$flags.lcc"
        ./reference "$frameworks/ImageCore.framework/Versions/A/ImageCore" "$PWD/$i.CR3" "$profile" "$flags" "$profile.f32" |
            tee "$i-$flags.log"
        status=$(awk '/^flags / {print $4}' "$i-$flags.log")
        ./check "$PWD/$i.CR3" "$profile" "$flags" "$status" "$profile.f32"
        if [[ "${CHECK_EIP:-0}" == 1 ]]; then
            ./check "$PWD/$i.EIP" "$profile" "$flags" "$status" "$profile.f32"
        fi
    done
done
