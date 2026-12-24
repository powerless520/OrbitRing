#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p .build/benchmarks
sources=()
for file in Sources/OrbitRing/*.swift; do
    if [[ $file != Sources/OrbitRing/Application.swift ]]; then sources+=("$file"); fi
done
xcrun --sdk macosx swiftc -swift-version 5 -parse-as-library -O -whole-module-optimization \
    -target "$(uname -m)-apple-macosx14.0" -module-name OrbitRing \
    "${sources[@]}" Scripts/Benchmarks/macOS.swift -o .build/benchmarks/Baseline
if [[ ${1:-} != --build-only ]]; then .build/benchmarks/Baseline; fi
