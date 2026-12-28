#!/bin/bash
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

xcrun swiftc -swift-version 5 Sources/Crate/Engine/PadGesture.swift Tests/DragChecks.swift -o "$work/DragChecks"
"$work/DragChecks"
xcrun swiftc -swift-version 5 Sources/Crate/Engine/PadGesture.swift Tests/ScrollChecks.swift -o "$work/ScrollChecks"
"$work/ScrollChecks"
xcrun swiftc -swift-version 5 Sources/Crate/Engine/KeyboardViewport.swift Tests/KeyboardChecks.swift -o "$work/KeyboardChecks"
"$work/KeyboardChecks"
xcrun swiftc -swift-version 5 Sources/Crate/Home/PadBarLayout.swift Tests/PanelChecks.swift -o "$work/PanelChecks"
"$work/PanelChecks"
xcrun swiftc -swift-version 5 Sources/Crate/Home/PadBarLayout.swift Sources/Crate/Home/PanelConfiguration.swift Tests/PanelConfigurationChecks.swift -o "$work/PanelConfigurationChecks"
"$work/PanelConfigurationChecks"
xcrun swiftc -swift-version 5 Sources/Crate/Home/MenuPosition.swift Tests/MenuPositionChecks.swift -o "$work/MenuPositionChecks"
"$work/MenuPositionChecks"
xcrun swiftc -swift-version 5 Sources/Crate/Home/KeyboardButtonLayout.swift Tests/ButtonChecks.swift -o "$work/ButtonChecks"
"$work/ButtonChecks"
xcrun swiftc -swift-version 5 Sources/Crate/Engine/KeyRowLayout.swift Sources/Crate/Engine/PasteLine.swift Tests/KeyRowChecks.swift -o "$work/KeyRowChecks"
"$work/KeyRowChecks"
xcrun swiftc -swift-version 5 Sources/Crate/Home/PanelPasteState.swift Tests/PanelPasteChecks.swift -o "$work/PanelPasteChecks"
"$work/PanelPasteChecks"
