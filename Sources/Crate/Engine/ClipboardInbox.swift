// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// ASCII lines survive tty framing. Discard overlong lines through the next
/// newline and coalesce changes while the app is inactive.
struct ClipboardInbox {
    static let limit = 256 * 1024
    private static let prefix = Data("CC1 TEXT ".utf8)
    private static let maximum = prefix.count + ((limit + 2) / 3) * 4
    private var line = Data()
    private var discarding = false
    private var ready = false
    private var text: String?

    static func encode(_ text: String) -> Data? {
        guard !text.isEmpty, text.utf8.count <= limit, !text.utf8.contains(0) else { return nil }
        return prefix + Data(text.utf8).base64EncodedData() + Data([10])
    }

    mutating func append(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        let pending = ready || text != nil
        for byte in bytes {
            if byte == 10 {
                if !discarding { accept() }
                line.removeAll(keepingCapacity: true)
                discarding = false
            } else if line.count < Self.maximum {
                line.append(byte)
            } else {
                discarding = true
            }
        }
        return !pending && (ready || text != nil)
    }

    private mutating func accept() {
        if line == Data("CC1 READY".utf8) {
            ready = true
            text = nil
        } else if line.starts(with: Self.prefix),
                  let bytes = Data(base64Encoded: line.dropFirst(Self.prefix.count)),
                  !bytes.isEmpty, bytes.count <= Self.limit, !bytes.contains(0),
                  let value = String(data: bytes, encoding: .utf8) {
            text = value
        }
    }

    mutating func take() -> (Bool, String?) {
        defer { ready = false; text = nil }
        return (ready, text)
    }
}
