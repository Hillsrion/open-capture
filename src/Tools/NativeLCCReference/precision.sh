#!/bin/bash
# Compare two pairs of detached EOS R CR3s. Keep the references for replay.
# Usage: bash .../precision.sh native NEW_DIR ref1 target1 ref2 target2
#        bash .../precision.sh compare DIR
set -euo pipefail
mode=$1
shift
root=$1
shift
case "$mode" in
    native) test "$#" -eq 4; umask 077; mkdir "$root" ;;
    compare) test "$#" -eq 0; test -d "$root" ;;
    *) exit 2 ;;
esac
root=$(cd "$root" && pwd -P)
if [[ "$mode" == native ]]; then
    for name in refA targetA refB targetB; do
        test -f "$1"
        cp "$1" "$root/$name.CR3"
        shift
    done
    (cd "$root" && shasum -a 256 ./*.CR3 > copies.sha256)
fi
(cd "$root" && shasum -a 256 -c copies.sha256)
cd "$(dirname "$0")/../.."
tool=Tools/NativeLCCReference
build=".build/arm64-apple-macosx/${CONFIGURATION:-release}"
frameworks="$(cd .. && pwd -P)/Capture One.app/Contents/Frameworks"
engine="$frameworks/ImageCore.framework/Versions/A/ImageCore"
work=$(mktemp -d "$root/host.XXXXXX")
if [[ "$mode" == native ]]; then
    clang++ -O2 -Wall -std=c++17 -framework Foundation -Wl,-rpath,"$frameworks" \
        -I Sources/RawSensorBridge/include -L "$(pkg-config --variable=libdir libraw_r)" -lraw_r \
        "$build/RawSensorBridge.build/"{RawSensorBridge,Focus,LCCDust}.c.o "$tool/main.cpp" -o "$work/reference"
    clang++ -O2 -Wall -std=c++17 -framework Foundation -Wl,-rpath,"$frameworks" \
        "$tool/develop.cpp" -o "$work/develop"
else
    grep -E '/(ImageCore|RawSensorBridge)\.build/' "$build/CaptureOneApp.product/Objects.LinkFileList" > "$work/objects"
    swiftc -O -parse-as-library -package-name src -swift-version 5 \
        -I "$build/Modules" -I Sources/CTurboJPEG -I Sources/CLibJXL \
        -Xcc "-I$(pkg-config --variable=includedir libturbojpeg)" -Xcc "-I$(pkg-config --variable=includedir libjxl)" \
        -Xcc "-fmodule-map-file=$build/RawSensorBridge.build/module.modulemap" \
        -L "$(pkg-config --variable=libdir libturbojpeg)" -lturbojpeg \
        -L "$(pkg-config --variable=libdir libjxl)" -ljxl \
        -L "$(pkg-config --variable=libdir libraw_r)" -lraw_r \
        -Xlinker -filelist -Xlinker "$work/objects" "$tool/precision.swift" -o "$work/compare"
    ln -s "$PWD/$build/CaptureOneReconstructed_ImageCore.bundle" "$work/"
fi
export HOME="$work" CFFIXED_USER_HOME="$work" TMPDIR="$work"
cd "$root"
for pair in A B; do
    for flags in 1 3; do
        profile="$root/$pair-$flags.lcc"
        if [[ "$mode" == native ]]; then
            "$work/reference" "$engine" "$root/ref$pair.CR3" "$profile" "$flags"
        fi
        for color in 0 1; do
            for light in 0 25 100; do
                key="$pair-$flags-$color-$light"
                echo "case $key"
                if [[ "$mode" == native ]]; then
                    mkdir "$key"
                    (
                        cd "$key"
                        "$work/develop" "$engine" "$root/target$pair.CR3" "$profile" "$color" "$light" 2>&1 | tee native.log
                        if grep -Ei 'failed|missing destination|assuming sRGB|error' native.log; then exit 3; fi
                        shasum -a 256 guide{20,23}.rgb bitmap.argb > native.sha256
                    )
                else
                    (
                        cd "$key"
                        shasum -a 256 -c native.sha256
                        "$work/compare" "$root/target$pair.CR3" "$profile" "$color" "$light" "$frameworks"
                    )
                fi
            done
        done
    done
    # Neither neutral nor color-only corrections depend on the light grid.
    for color in 0 1; do
        for output in guide20.rgb guide23.rgb bitmap.argb; do
            cmp "$pair-1-$color-0/$output" "$pair-3-$color-0/$output"
        done
    done
done
shasum -a 256 -c copies.sha256
