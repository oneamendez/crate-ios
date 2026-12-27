#!/bin/bash
# SPDX-License-Identifier: MPL-2.0
# Run from the repository root on macOS. An optional output path receives
# only the first 4 KiB of a synthetic 1 GiB disk for inspection with blkid.
set -euo pipefail
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
xcrun swiftc -swift-version 5 Sources/Crate/Engine/SwapDisk.swift \
    Sources/Crate/Model/{Machine,Distribution}.swift Tests/SwapChecks.swift \
    -lz -o "$tmp/SwapChecks"
"$tmp/SwapChecks" "$@"
