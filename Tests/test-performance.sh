#!/bin/bash
# SPDX-License-Identifier: MPL-2.0
set -euo pipefail
cd "$(dirname "$0")/.."
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
swiftc -O Sources/Crate/Model/GuestMemory.swift Sources/Crate/Engine/RuntimeBudget.swift \
    Tests/RuntimeBudgetTests.swift -o "$stage/budget"
"$stage/budget"
swiftc -O Sources/Crate/Engine/DisplayFrames.swift Tests/DisplayFramesTests.swift -o "$stage/frames"
"$stage/frames"
