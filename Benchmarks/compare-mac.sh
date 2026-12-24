#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
baseline=${1:?Pass an extracted v2.5.3 source directory}
out=.build/compare26
./Benchmarks/build-mac.sh "$baseline" "$out/base"
./Benchmarks/build-mac.sh . "$out/new"
for build in base new new base base new new base base new; do
    result=$("$out/$build/bench")
    [[ "$result" == "trace=64 digest=166605165 checksum=1152260336 "* ]] || { echo "Unexpected decisions: $result" >&2; exit 1; }
    echo "$build $result"
done | tee "$out/mac-benchmark.txt"
