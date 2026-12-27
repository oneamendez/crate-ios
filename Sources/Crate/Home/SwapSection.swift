// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

struct SwapSection: View {
    @Binding var plan: SwapPlan
    let memoryGB: Int

    var body: some View {
        Section {
            Picker("Swap", selection: $plan.mode) {
                Text("Off").tag(SwapMode.off)
                Text("Auto").tag(SwapMode.auto)
                Text("Manual").tag(SwapMode.custom)
            }
            .pickerStyle(.segmented)
            if plan.mode == .auto {
                let mib = plan.sizeMiB(memoryMiB: memoryGB * 1024)
                LabeledContent("Temporary disk", value: "Up to \(mib) MiB")
            } else if plan.mode == .custom {
                Stepper("Disk size: \(plan.sizeGiB) GiB", value: $plan.sizeGiB, in: 1...8)
                Toggle("Compress in memory", isOn: $plan.compression)
            }
        } header: {
            Text("Linux Swap")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if plan.mode == .off {
                    Text("The VM keeps its own swap settings. Choose Auto if apps close when you open more tabs.")
                } else {
                    if plan.mode == .auto {
                        Text("Auto uses half the VM’s starting memory, between 1 and 3 GiB, subject to available storage.")
                    }
                    if plan.mode == .auto || plan.compression {
                        Text("When memory runs low, Linux can compress less-used pages in up to 10% of guest RAM before writing to disk. This applies to all swap devices if the kernel supports zswap.")
                    } else {
                        Text("Linux can move less-used pages to disk. This is slower than RAM. Compression is disabled for all guest swap devices.")
                    }
                    Text("The disk grows as Linux writes to it. At startup, crate checks for 2 GiB of space beyond the disk size. If there isn’t enough room, the VM starts without the extra disk.")
                    Text("The temporary disk is removed when the VM stops.")
                }
                Text("Changes apply the next time the VM starts.")
            }
        }
    }
}
