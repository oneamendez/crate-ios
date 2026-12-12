// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// At most 100 ms of stereo frames. An overloaded or disconnected route
/// loses old audio instead of letting latency and memory use grow.
final class AudioInbox: @unchecked Sendable {
    private let lock = NSLock()
    private static let capacity = 4_800 * 2
    private var samples: [Int16] = []
    private var audible: DispatchTime?
    private var mutedUntil: DispatchTime?

    init() { samples.reserveCapacity(Self.capacity) }

    var hasAudio: Bool { lock.withLock { audible != nil } }
    var isIdle: Bool { lock.withLock { audible.map { $0 + 1 <= .now() } ?? true } }

    /// True only when the first non-silent samples need a playback queue.
    func push(_ source: UnsafePointer<Int16>, frames: Int) -> Bool {
        guard frames > 0, frames <= Self.capacity / 2, lock.try() else { return false }
        defer { lock.unlock() }
        let incoming = UnsafeBufferPointer(start: source, count: frames * 2)
        let wake = audible == nil
        if incoming.contains(where: { $0 != 0 }) {
            let now = DispatchTime.now()
            if let until = mutedUntil, now < until {
                mutedUntil = now + 0.5
                return false
            }
            mutedUntil = nil
            audible = now
        }
        guard audible != nil else { return false }
        let excess = samples.count + incoming.count - Self.capacity
        if excess > 0 { samples.removeFirst(excess) }
        samples.append(contentsOf: incoming)
        return wake
    }

    func read(into output: UnsafeMutableRawPointer, bytes: Int) {
        lock.withLock {
            let count = min(samples.count, bytes / 2)
            if count > 0 {
                samples.withUnsafeBytes { output.copyMemory(from: $0.baseAddress!, byteCount: count * 2) }
                samples.removeFirst(count)
            }
            memset(output.advanced(by: count * 2), 0, bytes - count * 2)
        }
    }

    /// After headphones disconnect or iOS denies resumption, leave the
    /// current clip muted. Linux can play the next one after a short gap.
    func clear(waitForSilence: Bool = false) {
        lock.withLock {
            samples.removeAll(keepingCapacity: true)
            audible = nil
            mutedUntil = waitForSilence ? .now() + 0.5 : nil
        }
    }
}
