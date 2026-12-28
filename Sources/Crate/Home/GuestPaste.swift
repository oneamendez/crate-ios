// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Observation
import UIKit

/// A single, cancellable typing job per VM screen, shared by both paste controls.
@MainActor
@Observable
final class GuestPaste {
    private(set) var typing: Task<Void, Never>?
    var notice = ""

    func cancelPaste() {
        guard typing != nil else { return }
        typing?.cancel()
        typing = nil
        notice = "Typing stopped"
    }

    /// Never generate Enter or Tab, even from a terminal command copied with a final newline.
    /// Non-ASCII uses the GTK / IBus Unicode sequence (space commits the character).
    func typeLine(_ input: String, on bridge: DisplayBridge) {
        guard typing == nil, UIApplication.shared.applicationState == .active else { return }
        guard let line = PasteLine.validated(input) else {
            notice = "Paste one line at a time, up to 4 KiB. Press Enter separately."
            return
        }
        notice = "Typing…"
        typing = Task { @MainActor [self] in
            do {
                try await Task.sleep(nanoseconds: 300_000_000)
                for scalar in line.unicodeScalars {
                    try Task.checkCancellation()
                    if scalar.isASCII {
                        try await typeKey(Character(String(scalar)), on: bridge)
                    } else {
                        shortcut(22, shift: true, on: bridge)
                        try await Task.sleep(nanoseconds: 32_000_000)
                        for digit in String(scalar.value, radix: 16) { try await typeKey(digit, on: bridge) }
                        try await typeKey(" ", on: bridge)
                    }
                }
                try Task.checkCancellation()
                notice = ""
                typing = nil
            } catch { return }
        }
    }

    private func typeKey(_ character: Character, on bridge: DisplayBridge) async throws {
        try Task.checkCancellation()
        guard let stroke = LinuxKeys.stroke(for: character) else { return }
        if stroke.shift { bridge.key(42, down: true) }
        bridge.key(stroke.code, down: true)
        bridge.key(stroke.code, down: false)
        if stroke.shift { bridge.key(42, down: false) }
        try await Task.sleep(nanoseconds: 22_000_000)
    }

    func shortcut(_ code: UInt16, shift: Bool = false, on bridge: DisplayBridge) {
        bridge.key(29, down: true)
        if shift { bridge.key(42, down: true) }
        bridge.key(code, down: true)
        bridge.key(code, down: false)
        if shift { bridge.key(42, down: false) }
        bridge.key(29, down: false)
    }
}
