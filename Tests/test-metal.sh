#!/bin/bash
# SPDX-License-Identifier: MPL-2.0
set -euo pipefail
cd "$(dirname "$0")/.."
export DYLD_FRAMEWORK_PATH="${DYLD_FRAMEWORK_PATH:-/Applications/UTM.app/Contents/Frameworks}"
export CRATE_EGL="${CRATE_EGL:-$DYLD_FRAMEWORK_PATH/EGL.framework/EGL}"
out="$(mktemp -d)"
trap 'for f in "$out"/{probe,producer.o,compositor}; do if [[ -f $f ]]; then unlink "$f"; fi; done; rmdir "$out"' EXIT
clang -fobjc-arc -O2 -Wall -Werror -ISources/Crate/Engine Tests/MetalScanout.m Sources/Crate/Engine/SharedScanout.m -framework Metal -framework Foundation -framework IOSurface -o "$out/probe"
"$out/probe"
clang -fobjc-arc -O2 -Wall -Werror -c Sources/Crate/Engine/SharedScanout.m -o "$out/producer.o"
swiftc -swift-version 5 -import-objc-header Sources/Crate/Engine/SharedScanout.h \
    Sources/Crate/Engine/MetalDisplay.swift \
    Tests/MetalCompositorTests.swift "$out/producer.o" -framework IOSurface -o "$out/compositor"
"$out/compositor"
