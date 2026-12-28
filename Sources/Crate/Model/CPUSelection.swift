// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Use the same hardware limit in the picker and at boot. The set of
/// active CPUs can change while the VM is running.
struct CPUSelection {
    static let device = CPUSelection(processorCount: ProcessInfo.processInfo.processorCount)
    let limit: Int

    init(processorCount: Int) {
        // crate-virt 0.2.0, layout::MAX_CPUS, checked by crate_config_set_cpus.
        limit = max(1, min(32, processorCount))
    }

    func count(_ requested: Int) -> Int {
        max(1, min(limit, requested))
    }
}

extension Machine {
    /// Both card layouts show what the next boot will use. Actions on
    /// the card still receive the original machine with its saved choice.
    var cardConfiguration: Machine {
        var card = self
        card.cpuCount = virtualCPUCount
        return card
    }

    /// The count this device can offer on the next boot. Keep a saved
    /// preference intact when reading it on a device with fewer processors.
    var virtualCPUCount: Int {
        get { CPUSelection.device.count(cpuCount) }
        set { cpuCount = CPUSelection.device.count(newValue) }
    }
}
