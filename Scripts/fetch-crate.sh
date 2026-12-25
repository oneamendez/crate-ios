#!/bin/bash
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

# Build the pinned engine plus the performance patches. Never patch a
# developer checkout. --check only verifies the series and works on Linux.
set -euo pipefail
VERSION=v0.2.0
REV=cca0da32f559fbfa5adecc09635279d920f5db5a
REPO="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$REPO/Frameworks"
PATCHES=("$REPO"/Scripts/patches/crate/{jit,io,memory,scanout,scheduling,api}.patch)
BUILD="$VERSION-$REV-$(cat "${PATCHES[@]}" | shasum -a 256 | cut -c1-12)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if [[ -n ${CRATE_ZIP:-} && ${1:-} != --check ]]; then
    # Allow a locally built compatible XCFramework with an explicit digest.
    cp "$CRATE_ZIP" "$WORK/Crate.xcframework.zip"
    echo "${CRATE_SHA256:?Set CRATE_SHA256 for CRATE_ZIP}  $WORK/Crate.xcframework.zip" | shasum -a 256 --check --quiet
    if [[ ${VERIFY_ATTESTATION:-} == 1 ]]; then
        gh attestation verify "$WORK/Crate.xcframework.zip" --repo oneamendez/crate \
            --signer-workflow oneamendez/crate/.github/workflows/release.yml >/dev/null
    fi
    ditto -x -k "$WORK/Crate.xcframework.zip" "$WORK/out"
    BUILD="local-$CRATE_SHA256"
else
    if [[ ${1:-} != --check && ${TEST_ENGINE:-0} != 1 && -d "$DEST/Crate.xcframework" &&
          "$(cat "$DEST/Crate.version" 2>/dev/null)" == "$BUILD" ]]; then
        echo "crate $BUILD already in Frameworks/"
        exit 0
    fi
    git init -q "$WORK/src"
    cd "$WORK/src"
    git fetch --quiet --depth 1 https://github.com/oneamendez/crate "$REV"
    git checkout --quiet --detach "$REV"
    git apply --whitespace=error "${PATCHES[@]}"
    if [[ ${1:-} == --check ]]; then
        echo "Engine patches apply to $REV"
        exit 0
    fi
    export PATH="$PATH:$HOME/.cargo/bin"
    rustup target add aarch64-apple-ios aarch64-apple-ios-sim aarch64-apple-darwin
    if [[ ${TEST_ENGINE:-0} == 1 ]]; then
        cargo test --locked -p crate-jit -p crate-core -p crate-devices -p crate-host -p crate-virt -p crate-ffi -p crate-run
    fi
    tools/xcframework.sh "$WORK/out/Crate.xcframework" >/dev/null
fi

for slice in ios-arm64 ios-arm64-simulator macos-arm64; do
    header="$WORK/out/Crate.xcframework/$slice/Headers/CrateEngine/crate.h"
    grep -q crate_machine_set_worker_qos "$header" && grep -q crate_gl_frame "$header" || {
        echo "Missing performance APIs in $slice. Build the pinned patched engine." >&2
        exit 1
    }
done
mkdir -p "$DEST"
rsync -a --delete "$WORK/out/Crate.xcframework/" "$DEST/Crate.xcframework/"
echo "$BUILD" > "$DEST/Crate.version"
echo "crate $BUILD in Frameworks/"
