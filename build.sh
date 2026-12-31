#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
case "${ORBITRING_BUILD_RUST:-1}" in
    1) expected=rust ;;
    0) expected=native ;;
    *) echo "ORBITRING_BUILD_RUST must be 1 or 0" >&2; exit 2 ;;
esac
bin="$PWD/.build/Standalone"
mkdir -p "$bin/ModuleCache"
case "${1:-}" in
    --universal) architectures=(arm64 x86_64) ;;
    "") architectures=("$(uname -m)") ;;
    *) echo "Usage: ./build.sh [--universal]" >&2; exit 2 ;;
esac

slices=()
for arch in "${architectures[@]}"; do
    echo "Compiling Vekori ($arch)"
    inputs=(Sources/OrbitRing/*.swift)
    if [[ "$expected" == rust ]]; then
        bash Scripts/rust-macos.sh "$arch"
        inputs+=(-I "$PWD/Core/include" "$PWD/.build/rust/$arch.a")
    fi
    xcrun --sdk macosx swiftc -swift-version 5 -parse-as-library -O -whole-module-optimization \
        -target "$arch-apple-macosx14.0" -module-cache-path "$bin/ModuleCache" \
        -module-name OrbitRing "${inputs[@]}" -o "$bin/Vekori-$arch"
    slices+=("$bin/Vekori-$arch")
done
xcrun lipo -create "${slices[@]}" -output "$bin/Vekori"
app="${ORBIT_OUTPUT:-$PWD}/Vekori.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/OrbitRing.icns Resources/OrbitRingMark.png \
    Resources/OrbitRingTemplate{,@2x}.png "$app/Contents/Resources/"
cp LICENSE "$app/Contents/Resources/LICENSE.txt"
mkdir -p "$app/Contents/Resources/Scenes"
cp Windows/Examples/Scenes/*.json "$app/Contents/Resources/Scenes/"
install -m 755 "$bin/Vekori" "$app/Contents/MacOS/Vekori"
if [[ "$expected" == rust ]]; then
    # Strip local archive paths from the debug map before signing.
    xcrun strip -S "$app/Contents/MacOS/Vekori"
fi
codesign --force --sign - --identifier com.cyrusidea.OrbitRing "$app"
codesign --verify --strict --all-architectures "$app"
xcrun lipo -archs "$app/Contents/MacOS/Vekori"
exe="$app/Contents/MacOS/Vekori"
test "$(env -u ORBITRING_ENGINE "$exe" --print-engine)" = "$expected"
test "$(ORBITRING_ENGINE=native "$exe" --print-engine)" = native
echo "Verified default engine: $expected, native override: native"
echo "Built $app"
