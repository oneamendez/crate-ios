// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CoreGraphics

@main
struct ScrollChecks {
    static func main() {
        let standard = PadTuning()
        var scroll = PadScroll()
        let up = PadScroll.Step(dx: 0, dy: -1)
        let down = PadScroll.Step(dx: 0, dy: 1)

        // No polling for small movements. A slow sweep retains fractions.
        scroll.add(CGPoint(x: 2, y: 8), tuning: standard, at: 1)
        precondition(scroll.take(at: 1) == nil && scroll.delay(at: 1) == nil)
        scroll.add(CGPoint(x: 30, y: 12), tuning: standard, at: 1.2)
        precondition(scroll.take(at: 1.2) == up)
        precondition(scroll.delay(at: 1.2) == nil)
        scroll.add(CGPoint(x: 100, y: 0), tuning: standard, at: 1.3)
        precondition(scroll.take(at: 1.3) == nil)

        // An ambiguous start can settle on horizontal. Remain there until lift.
        scroll.cancel()
        scroll.add(CGPoint(x: -7, y: 7), tuning: standard, at: 2)
        scroll.add(CGPoint(x: -13, y: 0), tuning: standard, at: 2.01)
        precondition(scroll.take(at: 2.01) == PadScroll.Step(dx: 1, dy: 0))
        scroll.add(CGPoint(x: 20, y: 80), tuning: standard, at: 2.04)
        precondition(scroll.take(at: 2.04) == PadScroll.Step(dx: -1, dy: 0))

        // One notch at a time even for a large coalesced touch sample.
        scroll.cancel()
        scroll.add(CGPoint(x: 2, y: -500), tuning: standard, at: 3)
        precondition(scroll.take(at: 3) == down)
        precondition(scroll.take(at: 3) == nil)
        precondition(scroll.take(at: 3.01) == nil)
        precondition((scroll.delay(at: 3.01) ?? 0) > 0)
        precondition(scroll.take(at: 3.02) == down)
        precondition(scroll.take(at: 3.04) == down)
        precondition(scroll.delay(at: 3.04) == nil)

        // Reversing immediately clears the old queue and fractional movement.
        scroll.add(CGPoint(x: 0, y: 55), tuning: standard, at: 4)
        precondition(scroll.take(at: 4) == up)
        scroll.add(CGPoint(x: 0, y: -9), tuning: standard, at: 4.001)
        precondition(scroll.delay(at: 4.001) == nil)
        scroll.add(CGPoint(x: 0, y: -11), tuning: standard, at: 4.005)
        precondition(scroll.take(at: 4.005) == nil)
        precondition(scroll.take(at: 4.02) == down)

        scroll.cancel()
        let fast = PadTuning(scroll: 2)
        scroll.add(CGPoint(x: 0, y: 10), tuning: fast, at: 5)
        precondition(scroll.take(at: 5) == up)
        scroll.add(CGPoint(x: 0, y: 35), tuning: fast, at: 5.005)
        scroll.cancel()
        precondition(scroll.take(at: 5.03) == nil && scroll.delay(at: 5.03) == nil)

        // The app stalled. Never replay a queue of wheel events on resume.
        scroll.add(CGPoint(x: 0, y: 60), tuning: standard, at: 6)
        precondition(scroll.take(at: 6) == up)
        precondition(scroll.take(at: 6.2) == nil)
        precondition(scroll.delay(at: 6.2) == nil)
        print("Touch scroll checks OK")
    }
}
