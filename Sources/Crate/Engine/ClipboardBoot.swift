// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Linux accepts multiple initramfs archives. Only the enabled boot sees
/// this extra one. The installed kernel, original initrd and seed stay intact.
enum ClipboardBoot {
    static func prepare(original: URL,
                        archive: URL? = Bundle.main.url(forResource: "Clipboard", withExtension: "cpio")) throws -> URL {
        guard let archive else { throw CocoaError(.fileNoSuchFile) }
        let payload = try Data(contentsOf: archive)
        guard payload.starts(with: "070701".utf8), payload.count.isMultiple(of: 512),
              try original.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        else { throw CocoaError(.fileReadCorruptFile) }

        let files = FileManager.default
        let temp = files.temporaryDirectory.appendingPathComponent("clipboard-\(UUID().uuidString).img")
        // Put the uncompressed fragment before Ubuntu's compressed archive.
        // Stream the original to avoid a second initrd-sized heap allocation.
        let input = try FileHandle(forReadingFrom: original)
        defer { try? input.close() }
        try payload.write(to: temp, options: .withoutOverwriting)
        do {
            let file = try FileHandle(forWritingTo: temp)
            _ = try file.seekToEnd()
            while let chunk = try input.read(upToCount: 1024 * 1024), !chunk.isEmpty {
                try file.write(contentsOf: chunk)
            }
            try file.close()
            return temp
        } catch {
            try? files.removeItem(at: temp)
            throw error
        }
    }
}
