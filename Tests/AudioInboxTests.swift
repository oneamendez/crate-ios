// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// swiftc Sources/Crate/Engine/AudioInbox.swift Tests/AudioInboxTests.swift -o /tmp/crate-inbox && /tmp/crate-inbox
import Foundation

@main
enum AudioInboxTests {
    static func main() {
        let inbox = AudioInbox()
        func read(_ frames: Int) -> [Int16] {
            var values = [Int16](repeating: 123, count: frames * 2)
            values.withUnsafeMutableBytes { inbox.read(into: $0.baseAddress!, bytes: $0.count) }
            return values
        }

        // An idle desktop may still send silence. Keep the audio session off.
        precondition(inbox.isIdle && !inbox.hasAudio)
        precondition(!inbox.push([0, 0], frames: 1))
        precondition(!inbox.push([0, 0], frames: Int.max))
        precondition(!inbox.hasAudio)
        // Each packet is copied before the callback returns. Wake only once.
        var pair: [Int16] = [.min, .max]
        precondition(inbox.push(pair, frames: 1))
        pair[0] = 1
        precondition(!inbox.push([0, 0, 88, -99], frames: 2))
        precondition(!inbox.isIdle && inbox.hasAudio)
        precondition(read(2) == [.min, .max, 0, 0])
        precondition(read(2) == [88, -99, 0, 0])
        precondition(read(1) == [0, 0])

        // 21 packets of 5 ms fill the 100 ms queue and drop the oldest one.
        inbox.clear()
        for i in 1...21 {
            let packet = [Int16](repeating: Int16(i), count: 480)
            precondition(inbox.push(packet, frames: 240) == (i == 1))
        }
        for i in 2...21 {
            precondition(read(240) == [Int16](repeating: Int16(i), count: 480))
        }
        precondition(read(1) == [0, 0])

        // A route or VM switch discards pending samples. An interrupted clip
        // cannot immediately start playing on the phone's speaker.
        inbox.clear()
        precondition(inbox.push([7, -7], frames: 1))
        inbox.clear(waitForSilence: true)
        precondition(!inbox.push([9, -9], frames: 1))
        precondition(read(1) == [0, 0])
        inbox.clear()
        precondition(inbox.push([6, -6], frames: 1))
        precondition(read(1) == [6, -6])
        print("AudioInbox: PASS")
    }
}
