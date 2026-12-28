// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

// swiftc Sources/Crate/Model/{CPUSelection,Machine,Distribution,CatalogImage}.swift Tests/CPUSelectionChecks.swift -o /tmp/cpu-check && /tmp/cpu-check
@main
struct CPUSelectionChecks {
    static func main() throws {
        let eight = CPUSelection(processorCount: 8)
        precondition(eight.limit == 8)
        for count in 1...8 { precondition(eight.count(count) == count) }
        precondition(eight.count(Int.min) == 1)
        precondition(eight.count(Int.max) == 8)
        precondition(CPUSelection(processorCount: 0).count(8) == 1)
        precondition(CPUSelection(processorCount: 6).count(8) == 6)
        precondition(CPUSelection(processorCount: 64).count(64) == 32)

        let file = CatalogImage.File(url: URL(fileURLWithPath: "/sample"), size: 0, sha256: "")
        let disk = CatalogImage.Disk(size: 0, sha256: "", compression: "xz", parts: [])
        let image = CatalogImage(id: "ubuntu-gnome", name: "Ubuntu", version: "26.04",
                                 desktop: "GNOME", cmdline: "", kernel: file, initrd: file,
                                 disk: disk, vendorData: nil, venus: nil)
        var first = image.machine(memoryGB: 4, diskGB: 16)
        let second = image.machine(memoryGB: 4, diskGB: 16)
        precondition(first.cpuCount == 4 && second.cpuCount == 4)
        first.cpuCount = 8
        let saved = try JSONEncoder().encode([first, second])
        let loaded = try JSONDecoder().decode([Machine].self, from: saved)
        precondition(loaded[0].cpuCount == 8 && loaded[1].cpuCount == 4)
        precondition(loaded[0].virtualCPUCount == min(8, CPUSelection.device.limit))
        precondition(loaded[0].cpuCount == 8)

        // A preference from a larger device must survive viewing the card.
        var imported = loaded[0]
        imported.cpuCount = CPUSelection.device.limit + 1
        let card = imported.cardConfiguration
        precondition(card.cpuCount == CPUSelection.device.limit)
        precondition(imported.cpuCount == CPUSelection.device.limit + 1)
        var expected = imported
        expected.cpuCount = imported.virtualCPUCount
        precondition(card == expected)
        imported.cpuCount = 0
        precondition(imported.cardConfiguration.cpuCount == 1 && imported.cpuCount == 0)

        first.virtualCPUCount = Int.max
        precondition(first.cpuCount == CPUSelection.device.limit)
        first.virtualCPUCount = 0
        precondition(first.cpuCount == 1 && second.cpuCount == 4)
        print("CPU selection checks passed for 1...8, device and engine limits, catalog defaults and persistence")
    }
}
