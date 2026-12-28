#!/bin/bash
# Build the archive for a swiftc slice, or link it into a separate SwiftPM test build.
set -euo pipefail
cd "$(dirname "$0")/.."
arch=${1:-test}
if [[ "$arch" == test ]]; then arch=$(uname -m); fi
case "$arch" in
    arm64) target=aarch64-apple-darwin ;;
    x86_64) target=x86_64-apple-darwin ;;
    *) echo "Unsupported architecture $arch" >&2; exit 2 ;;
esac
export MACOSX_DEPLOYMENT_TARGET=14.0
cargo rustc --manifest-path Core/Cargo.toml --target-dir Core/target --locked --release \
    -p orbit-ffi --target "$target" --crate-type staticlib
archive="$PWD/Core/target/$target/release/liborbit_ffi.a"
test -s "$archive"
mkdir -p .build/rust
cp "$archive" ".build/rust/$arch.a"
if [[ ${1:-test} == test ]]; then
    ORBITRING_ENGINE=rust ORBITRING_EXPECT_ENGINE=rust swift test --scratch-path .build/swift-rust \
        -Xswiftc -I -Xswiftc "$PWD/Core/include" -Xlinker "$archive"
    ORBITRING_ENGINE=native ORBITRING_EXPECT_ENGINE=native swift test --scratch-path .build/swift-rust \
        --skip-build --filter 'GestureReplayTests|CrossPlatformTests|ProfileArchiveTests|PluginTests|WorkflowDraftTests|WorkspaceTests|SharedSceneTests|SceneRecipeTests|SceneRunTests|ScenePrefillTests|AutomationTests|AutomationSafetyTests|ContextWheelTests|ClipContentTests'
fi
