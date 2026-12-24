#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="../../.build/probe/macos"
mkdir -p "$out"
export MACOSX_DEPLOYMENT_TARGET=14.0
for target in aarch64 x86_64; do
    arch=$target
    if [[ $arch == aarch64 ]]; then arch=arm64; fi
    rustc --edition 2021 --crate-type staticlib -O --target "$target-apple-darwin" probe.rs -o "$out/$arch.a"
    xcrun --sdk macosx swiftc -target "$arch-apple-macosx14.0" -import-objc-header probe.h \
        main.swift "$out/$arch.a" -o "$out/probe-$arch"
done
xcrun lipo -create "$out/probe-arm64" "$out/probe-x86_64" -output "$out/probe"
xcrun lipo "$out/probe" -verify_arch arm64 x86_64
"$out/probe"
