// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

// swiftc Sources/Crate/Install/SeedDisk.swift Tests/UbuntuOwnerChecks.swift -o /tmp/owner-check && /tmp/owner-check
@main
struct UbuntuOwnerChecks {
    static func main() {
        for ubuntu in [false, true] {
            let seed = SeedDisk(user: "owner", password: UUID().uuidString, hostname: "guest",
                                timeZone: "UTC", vendorData: nil, isUbuntu: ubuntu)
            let data = seed.userData
            let lines = data.components(separatedBy: "\n")
            precondition(lines.contains("  - name: owner"))
            precondition(lines.contains("    sudo: ALL=(ALL) ALL"))
            precondition(lines.contains("    lock_passwd: false"))
            let groups = lines.filter { $0.contains("groups:") }
            precondition(groups == (ubuntu ? ["    groups: [sudo]"] : []))
        }
        print("Ubuntu owner checks passed")
    }
}
