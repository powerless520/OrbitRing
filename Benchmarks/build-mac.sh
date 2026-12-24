#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=${1:-.}
out=${2:-.build/bench-current}
mkdir -p "$out" .build/Standalone/ModuleCache
flags=()
if [[ -f "$root/Core/Cargo.toml" ]]; then
  (cd "$root" && ./Scripts/build-core.sh)
  flags=(-I "$root/Core/include" -L "$root/.build/orbit-core" -lorbit_core -Xlinker -dead_strip)
fi
sources=()
for f in "$root"/Sources/OrbitRing/*.swift; do
  [[ ${f##*/} == Application.swift ]] || sources+=("$f")
done
xcrun --sdk macosx swiftc -swift-version 5 -parse-as-library -whole-module-optimization -O \
    -target "$(uname -m)-apple-macosx14.0" -module-cache-path .build/Standalone/ModuleCache \
    -module-name OrbitRing "${sources[@]}" Benchmarks/Mac.swift ${flags[@]+"${flags[@]}"} -o "$out/bench"
