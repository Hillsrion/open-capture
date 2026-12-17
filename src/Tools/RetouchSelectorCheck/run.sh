#!/bin/bash
# Run after swift test -c release. The product and test modules must be from the same revision.
set -euo pipefail
if [ "$#" -ne 1 ]; then
    echo "Expected the directory containing 2856.CR3, 2835.CR3 and 2900.CR3" >&2
    exit 2
fi
fixtures=$(cd "$1" && pwd -P)
cd "$(dirname "$0")/../.."
build=".build/arm64-apple-macosx/release"
work=$(mktemp -d "${TMPDIR:-/tmp}/OpenC1-Retouch.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cp -R "$build/CaptureOneReconstructed_AppCoreShared.bundle" "$work/"
cp -R "$build/CaptureOneReconstructed_ImageCore.bundle" "$work/"
grep -v '/CaptureOneApp.build/' "$build/CaptureOneApp.product/Objects.LinkFileList" > "$work/objects"
swiftc -O -parse-as-library -package-name src -swift-version 5 \
    -I "$build/Modules" -I Sources/CTurboJPEG -I Sources/CLibJXL \
    -Xcc "-I$(pkg-config --variable=includedir libturbojpeg)" -Xcc "-I$(pkg-config --variable=includedir libjxl)" \
    -Xcc "-fmodule-map-file=$build/RawSensorBridge.build/module.modulemap" \
    -L "$(pkg-config --variable=libdir libturbojpeg)" -lturbojpeg \
    -L "$(pkg-config --variable=libdir libjxl)" -ljxl \
    -L "$(pkg-config --variable=libdir libraw_r)" -lraw_r \
    -Xlinker -filelist -Xlinker "$work/objects" Tools/RetouchSelectorCheck/main.swift -o "$work/check"
"$work/check" "$fixtures"
