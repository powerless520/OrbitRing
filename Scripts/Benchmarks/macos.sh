#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p .build/benchmarks
if [[ ${1:-} == --option ]]; then
    xcrun --sdk macosx swiftc -swift-version 5 -parse-as-library -O \
        -target "$(uname -m)-apple-macosx14.0" Scripts/Benchmarks/OptionLatency.swift \
        -o .build/benchmarks/OptionLatency
    exec .build/benchmarks/OptionLatency
fi
sources=()
for file in Sources/OrbitRing/*.swift; do
    if [[ $file != Sources/OrbitRing/Application.swift ]]; then sources+=("$file"); fi
done
extra=()
if [[ ${1:-} == --trace || ${1:-} == --report ]]; then
    bash Scripts/rust-macos.sh "$(uname -m)"
    extra=(-I "$PWD/Core/include" "$PWD/.build/rust/$(uname -m).a")
fi
xcrun --sdk macosx swiftc -swift-version 5 -parse-as-library -O -whole-module-optimization \
    -target "$(uname -m)-apple-macosx14.0" -module-name OrbitRing \
    "${sources[@]}" Scripts/Benchmarks/macOS.swift ${extra[@]+"${extra[@]}"} -o .build/benchmarks/Baseline
if [[ ${1:-} == --report ]]; then
    node Scripts/Benchmarks/report-macos.cjs
elif [[ ${1:-} == --trace ]]; then
    for engine in native rust; do
        ORBITRING_ENGINE=$engine .build/benchmarks/Baseline --trace
    done
elif [[ ${1:-} != --build-only ]]; then
    .build/benchmarks/Baseline
fi
