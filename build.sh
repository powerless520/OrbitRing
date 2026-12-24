#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
bin="$PWD/.build/Standalone"
mkdir -p "$bin/ModuleCache"
case "${1:-}" in
    --universal) architectures=(arm64 x86_64) ;;
    "") architectures=("$(uname -m)") ;;
    *) echo "Usage: ./build.sh [--universal]" >&2; exit 2 ;;
esac

./Scripts/build-core.sh "$@"
slices=()
for arch in "${architectures[@]}"; do
    echo "Compiling OrbitRing ($arch)"
    xcrun --sdk macosx swiftc -swift-version 5 -parse-as-library -O -whole-module-optimization \
        -target "$arch-apple-macosx14.0" -module-cache-path "$bin/ModuleCache" \
        -I Core/include -L .build/orbit-core -lorbit_core -Xlinker -dead_strip \
        -module-name OrbitRing Sources/OrbitRing/*.swift -o "$bin/OrbitRing-$arch"
    slices+=("$bin/OrbitRing-$arch")
done
xcrun lipo -create "${slices[@]}" -output "$bin/OrbitRing"
app="${ORBIT_OUTPUT:-$PWD}/OrbitRing.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/OrbitRing.icns "$app/Contents/Resources/"
cp LICENSE "$app/Contents/Resources/LICENSE.txt"
install -m 755 "$bin/OrbitRing" "$app/Contents/MacOS/OrbitRing"
codesign --force --sign - --identifier com.cyrusidea.OrbitRing "$app"
codesign --verify --strict --all-architectures "$app"
xcrun lipo -archs "$app/Contents/MacOS/OrbitRing"
echo "Built $app"
