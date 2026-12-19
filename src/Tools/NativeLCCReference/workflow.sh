#!/bin/bash
# Run after swift test in the selected configuration.
set -euo pipefail
workflow=NativeLCCReference
program=workflow.swift
if [[ "${1:-}" == --legacy ]]; then program=legacy.swift; shift; fi
if [[ "${1:-}" == --lens ]]; then workflow=NativeLensReference; shift; fi
test "$#" -ge 2 || { echo "Expected two EOS R CR3 copies" >&2; exit 2; }
files=()
for file in "$@"; do files+=("$(cd "$(dirname "$file")" && pwd -P)/$(basename "$file")"); done
cd "$(dirname "$0")/../.."
build=".build/arm64-apple-macosx/${CONFIGURATION:-release}"
work=$(mktemp -d "${TMPDIR:-/tmp}/OpenC1-LCC.XXXXXXXX")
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
    -Xlinker -filelist -Xlinker "$work/objects" "Tools/$workflow/$program" -o "$work/check"
"$work/check" "${files[@]}"
