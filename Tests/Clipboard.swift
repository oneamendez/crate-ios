// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

@main
struct CheckClipboard {
    static func main() throws {
        try checkSettings()
        try checkBoot()
        checkFrames()
    }

    static func checkSettings() throws {
        var vm = Machine.sampleDebian
        vm.distributionID = "ubuntu"
        vm.version = "26.04 LTS"
        vm.desktop = "GNOME"
        let legacy = try JSONEncoder().encode(vm)
        precondition(!String(decoding: legacy, as: UTF8.self).contains("sharedClipboard"))
        var loaded = try JSONDecoder().decode(Machine.self, from: legacy)
        precondition(loaded.supportsClipboard && !loaded.usesClipboard)
        loaded.sharedClipboard = true
        let saved = try JSONEncoder().encode(loaded)
        let restored = try JSONDecoder().decode(Machine.self, from: saved)
        precondition(restored.usesClipboard)
        loaded.desktop = "Xfce"
        precondition(!loaded.usesClipboard)
        loaded.desktop = "GNOME"
        loaded.version = "24.04 LTS"
        precondition(!loaded.usesClipboard)
        print("Clipboard opt-in and legacy settings verified.")
    }

    static func checkBoot() throws {
        let archive = URL(fileURLWithPath: CommandLine.arguments[1])
        let payload = try Data(contentsOf: archive)
        let original = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let stock = Data(repeating: 0xab, count: 2 * 1024 * 1024 + 7)
        try stock.write(to: original)
        defer { try? FileManager.default.removeItem(at: original) }
        for _ in 0..<2 {
            let prepared = try ClipboardBoot.prepare(original: original, archive: archive)
            defer { try? FileManager.default.removeItem(at: prepared) }
            let result = try Data(contentsOf: prepared)
            let unchanged = try Data(contentsOf: original)
            precondition(unchanged == stock && result == payload + stock)
        }
        for invalid in [nil, original] {
            do {
                _ = try ClipboardBoot.prepare(original: original, archive: invalid)
                preconditionFailure("Accepted an invalid boot fragment")
            } catch is CocoaError {}
        }
        print("Clipboard archive and original initrd verified.")
    }

    static func checkFrames() {
        var inbox = ClipboardInbox()
        func feed(_ chunk: Data) {
            chunk.withUnsafeBytes { bytes in
                _ = inbox.append(bytes.bindMemory(to: UInt8.self))
            }
        }
        feed(Data("noise\nCC1 READY\n".utf8))
        precondition(inbox.take().0)
        let limit = ClipboardInbox.limit
        let sample = "Привет\n🍎 🐧\t\r\n"
        for value in [sample, String(repeating: "x", count: limit)] {
            let frame = ClipboardInbox.encode(value)!
            for start in stride(from: 0, to: frame.count, by: 31) {
                feed(frame.subdata(in: start..<min(frame.count, start + 31)))
            }
            precondition(inbox.take().1 == value)
        }
        precondition(ClipboardInbox.encode(String(repeating: "a", count: limit + 1)) == nil)
        feed(Data("CC1 TEXT /w==\nCC1 TEXT AA==\n".utf8))
        precondition(inbox.take().1 == nil)
        feed(Data(repeating: 65, count: 2 * limit))
        feed(Data("\n".utf8))
        feed(ClipboardInbox.encode("first")!)
        feed(ClipboardInbox.encode("last")!)
        precondition(inbox.take().1 == "last")
        precondition(inbox.take().1 == nil)
        print("Clipboard framing, bounds, recovery and coalescing passed.")
    }
}
