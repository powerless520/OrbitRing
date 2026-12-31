#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist .build
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
base="Vekori-$version-macOS-universal"
if [[ ${ORBITRING_BUILD_RUST:-1} == 0 ]]; then base="Vekori-$version-macOS-native-universal"; fi
stage=$(mktemp -d "$PWD/.build/package.XXXXXX")
ORBIT_OUTPUT="$stage" ./build.sh --universal
archs=$(xcrun lipo -archs "$stage/Vekori.app/Contents/MacOS/Vekori")
[[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]] || exit 1
ln -s /Applications "$stage/Applications"
cp LICENSE "$stage/LICENSE.txt"
cmp "$stage/LICENSE.txt" "$stage/Vekori.app/Contents/Resources/LICENSE.txt"
hdiutil create -quiet -ov -volname Vekori -fs HFS+ -format UDZO -srcfolder "$stage" "dist/$base.dmg"
hdiutil verify "dist/$base.dmg" >/dev/null
cd dist
shasum -a 256 "$base.dmg" > "$base.dmg.sha256"
shasum -a 256 -c "$base.dmg.sha256"
echo "Created $PWD/$base.dmg"
