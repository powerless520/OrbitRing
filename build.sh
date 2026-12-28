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

slices=()
for arch in "${architectures[@]}"; do
    echo "Compiling OrbitRing ($arch)"
    inputs=(Sources/OrbitRing/*.swift)
    if [[ ${ORBITRING_BUILD_RUST:-0} == 1 ]]; then
        bash Scripts/rust-macos.sh "$arch"
        inputs+=(-I "$PWD/Core/include" "$PWD/.build/rust/$arch.a")
    fi
    xcrun --sdk macosx swiftc -swift-version 5 -parse-as-library -O -whole-module-optimization \
        -target "$arch-apple-macosx14.0" -module-cache-path "$bin/ModuleCache" \
        -module-name OrbitRing "${inputs[@]}" -o "$bin/OrbitRing-$arch"
    slices+=("$bin/OrbitRing-$arch")
done
xcrun lipo -create "${slices[@]}" -output "$bin/OrbitRing"
app="${ORBIT_OUTPUT:-$PWD}/OrbitRing.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/OrbitRing.icns Resources/OrbitRingMark.png \
    Resources/OrbitRingTemplate{,@2x}.png "$app/Contents/Resources/"
cp LICENSE "$app/Contents/Resources/LICENSE.txt"
mkdir -p "$app/Contents/Resources/Scenes"
cp Windows/Examples/Scenes/*.json "$app/Contents/Resources/Scenes/"
install -m 755 "$bin/OrbitRing" "$app/Contents/MacOS/OrbitRing"
codesign --force --sign - --identifier com.cyrusidea.OrbitRing "$app"
codesign --verify --strict --all-architectures "$app"
xcrun lipo -archs "$app/Contents/MacOS/OrbitRing"
echo "Built $app"
