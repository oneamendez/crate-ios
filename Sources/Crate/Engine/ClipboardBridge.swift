// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CrateEngine
import UIKit

/// One boot, one private virtio console. Its bytes never reach the serial log.
/// Console callbacks can run on a vCPU. Only the main actor touches UIKit or
/// writes to the machine, which stops before MachineRunner releases the bridge.
final class ClipboardBridge: @unchecked Sendable {
    private let lock = NSLock()
    private var inbox = ClipboardInbox()
    private var index: UInt32 = 0
    @MainActor private var machine: OpaquePointer?
    @MainActor private var timer: Timer?
    @MainActor private var lastChange: Int?
    @MainActor private var connected = false
    @MainActor private var writing = Data()
    @MainActor private var next = Data()

    func configure(_ config: OpaquePointer) -> crate_status {
        var callbacks = crate_console_callbacks(
            size: MemoryLayout<crate_console_callbacks>.size,
            context: Unmanaged.passUnretained(self).toOpaque(),
            output: { context, _, bytes, count in
                guard let context, let bytes else { return }
                let bridge = Unmanaged<ClipboardBridge>.fromOpaque(context).takeUnretainedValue()
                let ready = bridge.lock.withLock {
                    bridge.inbox.append(UnsafeBufferPointer(start: bytes, count: count))
                }
                if ready { DispatchQueue.main.async { bridge.sync() } }
            },
            input_ready: { context, _ in
                guard let context else { return }
                let bridge = Unmanaged<ClipboardBridge>.fromOpaque(context).takeUnretainedValue()
                DispatchQueue.main.async { bridge.flush() }
            })
        return crate_config_add_console(config, CRATE_CONSOLE_VIRTIO, &callbacks, &index)
    }

    @MainActor func start(machine: OpaquePointer) {
        self.machine = machine
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sync() }
        }
        timer.tolerance = 0.08
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        sync()
    }

    @MainActor func stop() {
        timer?.invalidate()
        timer = nil
        machine = nil
        next = Data()
        writing = Data()
        lock.withLock { inbox = ClipboardInbox() }
    }

    @MainActor private func sync() {
        guard machine != nil, UIApplication.shared.applicationState == .active else { return }
        let (ready, incoming) = lock.withLock { inbox.take() }
        if ready {
            connected = true
            lastChange = nil
        }
        guard connected else { return }
        let board = UIPasteboard.general
        let change = board.changeCount
        // A copy in another app while crate was away wins over queued guest text.
        if let incoming, lastChange == nil || change == lastChange {
            board.string = incoming
            lastChange = board.changeCount
        } else if change != lastChange {
            // Ask iOS once per change, including when paste permission is denied.
            lastChange = change
            if board.hasStrings, let text = board.string, let line = ClipboardInbox.encode(text) {
                next = line
            }
        }
        flush()
    }

    @MainActor private func flush() {
        guard let machine, UIApplication.shared.applicationState == .active else { return }
        while !writing.isEmpty || !next.isEmpty {
            if writing.isEmpty {
                writing = next
                next = Data()
            }
            let taken = writing.withUnsafeBytes { bytes in
                crate_console_write(machine, index, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count)
            }
            guard taken > 0 else { return }
            writing.removeFirst(taken)
        }
    }
}
