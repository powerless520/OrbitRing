#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/.build/orbit-core"
mkdir -p "$out"
case "${1:-}" in
  --universal) archs=(arm64 x86_64) ;;
  "") archs=("$(uname -m)") ;;
  *) echo "Usage: $0 [--universal]" >&2; exit 2 ;;
esac
libs=()
for arch in "${archs[@]}"; do
  case "$arch" in
    arm64) target=aarch64-apple-darwin ;;
    x86_64) target=x86_64-apple-darwin ;;
    *) echo "Unsupported architecture: $arch" >&2; exit 1 ;;
  esac
  # Link only the numeric translation unit, without adding Rust runtime archives to Swift.
  MACOSX_DEPLOYMENT_TARGET=14.0 rustc --edition=2021 --crate-name orbit_core --crate-type=lib \
    --emit=obj --target "$target" -C opt-level=3 -C codegen-units=1 -C panic=abort \
    Core/src/lib.rs -o "$out/core-$arch.o"
  xcrun libtool -static -o "$out/core-$arch.a" "$out/core-$arch.o"
  libs+=("$out/core-$arch.a")
done
xcrun lipo -create "${libs[@]}" -output "$out/liborbit_core.a"
