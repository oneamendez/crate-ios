// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

// swiftc Sources/Crate/Model/{Machine,Distribution}.swift Tests/DisplayResolutionChecks.swift -o /tmp/display-check && /tmp/display-check
@main
struct DisplayResolutionChecks {
    static func main() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let legacy = try encoder.encode(Machine.sampleDebian)
        precondition(!String(decoding: legacy, as: UTF8.self).contains("lastFrame"))
        var vm = try decoder.decode(Machine.self, from: legacy)
        precondition(vm.lastFrame == nil)
        let configured = vm.display
        vm.lastFrame = .init(width: 1920, height: 1200)
        precondition(vm.lastFrame?.label == "1920 × 1200")
        vm.lastFrame = .init(width: 2000, height: 1200)
        let saved = try encoder.encode([vm, Machine.sampleArch])
        let loaded = try decoder.decode([Machine].self, from: saved)
        precondition(loaded[0].lastFrame?.label == "2000 × 1200")
        precondition(loaded[0].display == configured)
        precondition(loaded[1].lastFrame == nil)
        print("Display resolution checks passed")
    }
}
