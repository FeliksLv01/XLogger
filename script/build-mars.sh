#!/bin/bash
set -euo pipefail

# Build from a checkout of FeliksLv01/mars, without modifying either checkout.
source_dir=$(cd "${1:?Usage: script/build-mars.sh /path/to/mars}" && pwd)
root=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$root/.build"
work=$(mktemp -d "$root/.build/mars.XXXXXX")

build_framework() {
    local sdk=$1 archs=$2 minimum=$3
    local build="$work/$sdk"
    local system=Darwin
    if [[ "$sdk" != macosx ]]; then
        system=iOS
    fi

    cmake -S "$source_dir/mars" -B "$build" \
        -DCMAKE_POLICY_VERSION_MINIMUM=3.6 -DCMAKE_BUILD_TYPE=Release \
        -DMARS_XLOG_ONLY=ON -DCMAKE_SYSTEM_NAME="$system" \
        -DCMAKE_OSX_SYSROOT="$sdk" -DCMAKE_OSX_ARCHITECTURES="$archs" \
        -DCMAKE_OSX_DEPLOYMENT_TARGET="$minimum" \
        -DCMAKE_C_FLAGS=-fapplication-extension -DCMAKE_CXX_FLAGS=-fapplication-extension
    cmake --build "$build" --parallel "${JOBS:-8}"
    xcrun libtool -static -no_warning_for_no_symbols -o "$build/mars.a" \
        "$build/comm/libcomm.a" "$build/boost/libmars-boost.a" \
        "$build/xlog/libxlog.a" "$build/zstd/libzstd.a"

    PYTHONPATH="$source_dir/mars" python3 -B - "$build" "$source_dir" <<'PY'
import sys
from mars_utils import XLOG_COPY_HEADER_FILES, make_static_framework

build, source = sys.argv[1:]
make_static_framework(build + "/mars.a", build + "/mars.framework", XLOG_COPY_HEADER_FILES, source)
PY
}

build_framework macosx 'arm64;x86_64' 12.0
build_framework iphoneos arm64 15.0
build_framework iphonesimulator arm64 15.0

# macOS app targets validate a versioned framework even for a static archive.
mac_framework="$work/macosx/mars.framework"
mkdir -p "$mac_framework/Versions/A/Resources"
mv "$mac_framework/Headers" "$mac_framework/mars" "$mac_framework/Versions/A/"
cp "$root/script/mars-macos.plist" "$mac_framework/Versions/A/Resources/Info.plist"
ln -s A "$mac_framework/Versions/Current"
for entry in mars Headers Resources; do
    ln -s "Versions/Current/$entry" "$mac_framework/$entry"
done

xcodebuild -create-xcframework \
    -framework "$work/iphoneos/mars.framework" \
    -framework "$work/iphonesimulator/mars.framework" \
    -framework "$work/macosx/mars.framework" \
    -output "$work/mars.xcframework"
