// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

@main
struct SwapChecks {
    static func check(_ condition: Bool, line: UInt = #line) {
        precondition(condition, "Swap test failed at line \(line)")
    }

    static func mustFail(_ body: () throws -> Void, line: UInt = #line) {
        do { try body(); preconditionFailure("Expected error at line \(line)") }
        catch {}
    }

    static func main() throws {
        let auto = SwapPlan(mode: .auto, compression: false)
        let custom = SwapPlan(mode: .custom, sizeGiB: 8, compression: false)
        let off = SwapPlan()
        check(off.mode == .off)
        var vm = Machine.sampleDebian
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        let oldData = try encoder.encode(vm)
        check(!String(decoding: oldData, as: UTF8.self).contains("\"swap\""))
        let old = try decoder.decode(Machine.self, from: oldData)
        check(old.swap == nil && !old.supportsSwap)
        vm.cmdline = "console=ttyAMA0 root=/dev/vda rw"
        for id in ["ubuntu-gnome", "debian-kde", "debian-xfce", "arch-kde", "arch-xfce"] {
            vm.imageID = id
            check(vm.supportsSwap)
        }
        vm.swap = custom
        try check(decoder.decode(Machine.self, from: encoder.encode(vm)).swap == custom)
        check(old.swap == nil)
        vm.imageID = "unknown"
        check(!vm.supportsSwap)
        vm.imageID = "ubuntu-gnome"
        for extra in [" --", " zswap.enabled=0", " systemd.swap-extra=/dev/vdb"] {
            vm.cmdline = "console=ttyAMA0 root=/dev/vda rw" + extra
            check(!vm.supportsSwap)
        }
        for size in 1...8 {
            let manual = SwapPlan(mode: .custom, sizeGiB: size)
            try check(manual.sizeMiB(memoryMiB: 2048, freeBytes: Int64(size + 2) << 30) == size * 1024)
            mustFail { _ = try manual.sizeMiB(memoryMiB: 2048, freeBytes: (Int64(size + 2) << 30) - 1) }
        }
        check(off.sizeMiB(memoryMiB: 6144) == 0)
        check(auto.sizeMiB(memoryMiB: 1024) == 1024)
        check(auto.sizeMiB(memoryMiB: 3072) == 1536)
        check(auto.sizeMiB(memoryMiB: 4096) == 2048)
        check(auto.sizeMiB(memoryMiB: 4496) == 2304)
        check(auto.sizeMiB(memoryMiB: 6144) == 3072)
        check(auto.sizeMiB(memoryMiB: Int.max) == 3072)
        check(custom.sizeMiB(memoryMiB: 2048) == 8192)
        try check(auto.sizeMiB(memoryMiB: 6144, freeBytes: 3600 << 20) == 1536)
        try check(auto.sizeMiB(memoryMiB: 6144, freeBytes: 3 << 30) == 1024)
        mustFail { _ = try auto.sizeMiB(memoryMiB: 6144, freeBytes: (3 << 30) - 1) }
        mustFail { _ = try custom.sizeMiB(memoryMiB: 6144, freeBytes: 9 << 30) }

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let kernel = root.appendingPathComponent("vmlinuz")
        let disk = root.appendingPathComponent("disk.img")
        let sentinel = Data("unrelated guest disk".utf8)
        try sentinel.write(to: disk, options: .withoutOverwriting)
        var image = Data(count: 64)
        image[16] = 1
        image.replaceSubrange(56..<60, with: [0x41, 0x52, 0x4d, 0x64])
        for flags: UInt8 in [0, 3] {
            image[24] = flags
            try image.write(to: kernel)
            mustFail { _ = try auto.prepare(in: root, memoryMiB: 2048) }
        }
        for (flags, page) in [(2, 4096), (4, 16384), (6, 65536)] {
            image[24] = UInt8(flags)
            try image.write(to: kernel)
            try check(SwapPlan.kernelPage(kernel) == page)
            func createAndDrop() throws -> String {
                let disk = try auto.prepare(in: root, memoryMiB: 2048)!
                let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: disk.path))
                defer { try? handle.close() }
                let bytes = try handle.read(upToCount: page)!
                check(bytes.count == page && bytes.suffix(10).elementsEqual("SWAPSPACE2".utf8))
                let last = UInt32((1 << 30) / page - 1).littleEndian
                check(bytes[1028..<1032].elementsEqual(withUnsafeBytes(of: last) { Data($0) }))
                return disk.path
            }
            // Failure before start releases the lease when no runner retains it.
            let abandoned = try createAndDrop()
            check(!fm.fileExists(atPath: abandoned))
        }
        #if canImport(zlib)
        let gzip = Data(base64Encoded: "H4sIAAAAAAACA2NgQAWMUJqJAT9wDPJNAdEA91/NQ0AAAAA=")!
        try gzip.write(to: kernel)
        try check(SwapPlan.kernelPage(kernel) == 4096)
        #endif
        image[24] = 2
        try image.write(to: kernel)
        func exerciseDisk() throws -> (URL, Data) {
            guard let swap = try auto.prepare(in: root, memoryMiB: 2048) else { fatalError("no swap") }
            let file = URL(fileURLWithPath: swap.path)
            let attributes = try fm.attributesOfItem(atPath: swap.path)
            check((attributes[.size] as? NSNumber)?.int64Value == (Int64(1) << 30))
            check((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
            #if canImport(Darwin)
            try check(file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
            #endif
            let handle = try FileHandle(forReadingFrom: file)
            let header = try handle.read(upToCount: 4096)!
            try handle.close()
            check(header.count == 4096 && header.suffix(10).elementsEqual("SWAPSPACE2".utf8))
            check(header[1024..<1036].elementsEqual([1, 0, 0, 0, 255, 255, 3, 0, 0, 0, 0, 0]))
            check(header[1052..<1061].elementsEqual("CrateSwap".utf8))
            let prefix = "systemd.swap-extra=UUID="
            let uid = String(swap.arguments.dropFirst(prefix.count).prefix(36))
            let uuid = UUID(uuidString: uid)!
            check(header[1036..<1052].elementsEqual(withUnsafeBytes(of: uuid.uuid) { Data($0) }))
            check(swap.arguments == prefix + uid + ":nofail,x-systemd.device-timeout=5s zswap.enabled=1 zswap.max_pool_percent=10")
            check(swap.sizeMiB == 1024)
            try check(off.prepare(in: root, memoryMiB: 2048) == nil)
            check(fm.fileExists(atPath: swap.path)) // active lease wins over crash cleanup
            if let output = CommandLine.arguments.dropFirst().first {
                try header.write(to: URL(fileURLWithPath: output), options: .withoutOverwriting)
                print(swap.arguments)
            }
            withExtendedLifetime(swap) {}
            return (file, header)
        }
        let (file, header) = try exerciseDisk()
        check(!fm.fileExists(atPath: file.path))

        // Simulate a crash, preserving the file marker. A lookalike file and
        // a symbolic link must survive cleanup, as must the OS disk.
        try header.write(to: file, options: .withoutOverwriting)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        func lookalike() -> URL {
            root.appendingPathComponent(".crate-swap-\(UUID().uuidString.lowercased()).img")
        }
        let other = lookalike(), link = lookalike()
        try sentinel.write(to: other, options: .withoutOverwriting)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: other.path)
        try fm.createSymbolicLink(at: link, withDestinationURL: disk)
        try check(off.prepare(in: root, memoryMiB: 2048) == nil)
        check(!fm.fileExists(atPath: file.path))
        check(fm.fileExists(atPath: link.path))
        try check(Data(contentsOf: other) == sentinel && Data(contentsOf: disk) == sentinel)

        let plain = SwapPlan(mode: .custom, sizeGiB: 1, compression: false)
        func replaceDisk() throws -> URL {
            let next = try plain.prepare(in: root, memoryMiB: 2048)!
            check(next.path != file.path && next.arguments.hasSuffix(" zswap.enabled=0"))
            try fm.removeItem(atPath: next.path)
            let replacement = URL(fileURLWithPath: next.path)
            try sentinel.write(to: replacement, options: .withoutOverwriting)
            withExtendedLifetime(next) {}
            return replacement
        }
        let replacement = try replaceDisk()
        try check(Data(contentsOf: replacement) == sentinel)
        print("Swap checks passed: sizes, reserve, UUID, page format, lifecycle, disk isolation")
    }
}
