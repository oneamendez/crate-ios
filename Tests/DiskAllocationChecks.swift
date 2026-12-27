// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// On APFS, run swiftc Sources/Crate/Engine/DiskAllocation.swift Tests/DiskAllocationChecks.swift -o /tmp/check-disk && /tmp/check-disk
import Foundation

@main
struct DiskAllocationChecks {
    static func main() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }
        let url = dir.appendingPathComponent("disk.img")
        let link = dir.appendingPathComponent("link")
        precondition(DiskAllocation(at: dir) == nil && DiskAllocation(at: url) == nil)
        try Data().write(to: url)
        precondition(DiskAllocation(at: url) == nil)
        try fm.createSymbolicLink(at: link, withDestinationURL: url)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        let chunk = Data(repeating: 91, count: 1 << 20)
        try handle.write(contentsOf: chunk)
        try handle.truncate(atOffset: 16 << 30)
        try handle.synchronize()
        let first = DiskAllocation(at: url)!
        precondition(first.capacity == 16 << 30)
        precondition(first.allocated >= Int64(chunk.count) && first.allocated < 8 << 20)
        precondition(DiskAllocation(at: link) == nil)
        try handle.seek(toOffset: 1 << 30)
        try handle.write(contentsOf: chunk)
        try handle.synchronize()
        let second = DiskAllocation(at: url)!
        precondition(second.capacity == first.capacity && second.allocated > first.allocated)
        print("APFS disk image: \(first.label) to \(second.label)")
    }
}
