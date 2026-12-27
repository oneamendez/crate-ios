// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CoreGraphics

@main
struct DragChecks {
    // Send ten 10-point deltas through the same gesture and gain functions
    // used by ScreenView. Measure guest pixels before clipping at the edge.
    static func distance(tuning: PadTuning, duration: TimeInterval, held: Bool = false) -> CGFloat {
        var gesture = PadGesture()
        let hold = PadHold(enabled: held)
        precondition(gesture.add(count: 1, at: .zero, time: 0, trackpad: true, hold: hold).isEmpty)
        let start = held ? hold.seconds : 0
        if held { precondition(gesture.fireHold(at: start) == [.down(.zero)]) }
        var total: CGFloat = 0
        for i in 1...10 {
            let point = CGPoint(x: CGFloat(i * 10), y: 0)
            let time = start + duration * Double(i) / 10
            let events = gesture.move(to: point, time: time, tuning: tuning)
            guard events.count == 1, case let .move(delta, speed) = events[0] else {
                preconditionFailure("Expected a single relative move")
            }
            total += delta.x * tuning.gain(speed: speed, dragging: false)
        }
        precondition(gesture.lift(remaining: 0, time: start + duration) == (held ? [.up] : []))
        return total
    }

    static func checkAcceleration() {
        var tuning = PadTuning()
        precondition(!tuning.accelerationEnabled)
        let external = PadTuning.externalDisplay
        precondition(external.gain(speed: 100, dragging: false) == 1.5)
        precondition(external.gain(speed: 2000, dragging: false) == 4.5)
        for sensitivity in [CGFloat(0.5), 1, 1.5, 3] {
            tuning.cursor = sensitivity
            tuning.accelerationEnabled = false
            let base = sensitivity * 1.5
            for speed in [CGFloat(0), 150, 650, 1150, 2000] {
                precondition(tuning.gain(speed: speed, dragging: false) == base)
            }
            let slow = distance(tuning: tuning, duration: 1)
            let fast = distance(tuning: tuning, duration: 0.05)
            precondition(slow == 100 * base && fast == slow)
            precondition(distance(tuning: tuning, duration: 1, held: true) == slow)
            precondition(distance(tuning: tuning, duration: 0.05, held: true) == fast)
            tuning.accelerationEnabled = true
            precondition(tuning.gain(speed: 150, dragging: false) == base)
            precondition(tuning.gain(speed: 650, dragging: false) == 2 * base)
            precondition(tuning.gain(speed: 1150, dragging: false) == 3 * base)
            let acceleratedSlow = distance(tuning: tuning, duration: 1)
            let acceleratedFast = distance(tuning: tuning, duration: 0.05)
            precondition(acceleratedSlow == slow && acceleratedFast == fast * 3)
            if sensitivity == 1 {
                print("100 pt at 100 and 2000 pt/s, acceleration off", slow, fast, "on", acceleratedSlow, acceleratedFast)
            }
            for enabled in [false, true] {
                tuning.accelerationEnabled = enabled
                precondition(tuning.gain(speed: 0, dragging: true) == 3)
                precondition(tuning.gain(speed: 2000, dragging: true) == 3)
            }
        }
    }

    static func main() {
        checkAcceleration()
        var g = PadGesture()
        let p = CGPoint(x: 220, y: 145)
        let q = CGPoint(x: 236, y: 133)
        let d = CGPoint(x: 16, y: -12)
        func add(_ n: Int, _ t: Double = 0, _ at: CGPoint = .zero, pad: Bool = true) -> [PadGesture.Action] {
            g.add(count: n, at: at, time: t, trackpad: pad)
        }
        func end(_ n: Int = 0, _ t: Double = 0.21) -> [PadGesture.Action] {
            g.lift(remaining: n, time: t)
        }

        for relative in [false, true] {
            for n in 1...3 {
                precondition(add(n, 0, p, pad: relative).isEmpty)
                precondition(g.move(to: CGPoint(x: 221, y: 144), time: 0.7).isEmpty)
                precondition(end(0, 1.5).isEmpty)
            }
            precondition(add(1, 0, p, pad: relative).isEmpty)
            precondition(end() == [.click(1, p)])
            precondition(add(1, 0, p, pad: relative).isEmpty)
            precondition(add(2, 0.02, q, pad: relative).isEmpty)
            precondition(end(1).isEmpty)
            precondition(end() == [.click(2, q)])
            precondition(add(2, 0, p, pad: relative).isEmpty)
            precondition(g.move(to: q, time: 0.05) == [.scroll(d, start: true, origin: p)])
            precondition(end(1).isEmpty)
            precondition(end().isEmpty)
        }

        precondition(add(1).isEmpty)
        precondition(g.move(to: d, time: 1) == [.move(d, 20)])
        precondition(end(0, 1.1).isEmpty)
        precondition(add(3, 0, p).isEmpty)
        precondition(end().isEmpty)
        precondition(add(1).isEmpty)
        precondition(add(2, 0.04, q).isEmpty)
        precondition(add(3, 0.06, p).isEmpty)
        precondition(g.move(to: q, time: 0.11) == [.down(p), .move(d, 0)])
        precondition(g.move(to: p, time: 0.13) == [.move(CGPoint(x: -16, y: 12), 0)])
        precondition(end(2) == [.up])
        precondition(g.move(to: q, time: 0.25).isEmpty)
        precondition(end(1, 0.27).isEmpty)
        precondition(end(0, 0.28).isEmpty)
        for n in 0...2 {
            precondition(add(3, 0, p).isEmpty)
            precondition(g.move(to: q, time: 1) == [.down(p), .move(d, 0)])
            precondition(end(n, 1.3) == [.up])
            if n > 0 { precondition(end(0, 1.5).isEmpty) }
            precondition(g.cancel().isEmpty)
        }
        for n in [1,3] {
            precondition(add(n, 0, p, pad: false).isEmpty)
            let destination = n == 1 ? q : CGPoint(x: 252, y: 121)
            precondition(g.move(to: q, time: 0.1) == [.down(p), .absolute(destination)])
            precondition(g.cancel() == [.up])
            precondition(g.cancel().isEmpty)
        }
        precondition(add(3, 0, p).isEmpty)
        precondition(g.move(to: q, time: 0.1) == [.down(p), .move(d, 0)])
        precondition(add(4, 0.11) == [.up])
        precondition(end().isEmpty)
        precondition(add(3, 0, p).isEmpty)
        precondition(g.move(to: q, time: 0.1) == [.down(p), .move(d, 0)])
        precondition(g.cancel() == [.up])
        precondition(add(1).isEmpty)
        precondition(end() == [.click(1, .zero)])
        precondition(add(2, 0, p).isEmpty)
        precondition(g.move(to: q, time: 0.05) == [.scroll(d, start: true, origin: p)])
        precondition(add(3, 0.06, p).isEmpty)
        precondition(g.move(to: q, time: 0.07).isEmpty)
        precondition(end().isEmpty)
        precondition(add(2).isEmpty)
        precondition(end(1, 0.05).isEmpty)
        precondition(add(2, 0.1).isEmpty)
        precondition(end().isEmpty)
        let defaults = PadTuning()
        precondition(defaults.gain(speed: 0, dragging: true) == 3)
        precondition(defaults.gain(speed: 0, dragging: false) == 1.5)
        var precise = PadTuning(drag: 1, threshold: 4, cursor: 1.5, scroll: 1)
        precondition(precise.gain(speed: 1000, dragging: true) == 1.5)
        precondition(precise.gain(speed: 0, dragging: false) == 2.25)
        precondition(add(3).isEmpty)
        let small = CGPoint(x: 2, y: 0)
        precondition(g.move(to: small, time: 0.1, tuning: precise).isEmpty)
        precondition(g.move(to: small, time: 0.2, tuning: defaults) == [.down(.zero), .move(small, 0)])
        precondition(end() == [.up])
        precise.drag = 0.5
        precondition(add(3, 0, p, pad: false).isEmpty)
        precondition(g.move(to: q, time: 0.1, tuning: precise) == [.down(p), .absolute(CGPoint(x: 228, y: 139))])
        precondition(end() == [.up])

        // Advance the gesture clock directly, without scheduling real timers.
        precondition(!PadHold().enabled && PadHold().delayMS == 500)
        let hold = PadHold(enabled: true, delayMS: 500)
        for relative in [false, true] {
            func begin(_ option: PadHold) {
                precondition(g.add(count: 1, at: p, time: 0, trackpad: relative, hold: option).isEmpty)
            }

            begin(PadHold())
            precondition(g.holdDeadline == nil && g.fireHold(at: 1).isEmpty)
            precondition(end(0, 1.1).isEmpty)
            begin(hold)
            precondition(g.holdDeadline == 0.5)
            precondition(g.fireHold(at: 0.49).isEmpty)
            precondition(g.fireHold(at: 0.5) == [.down(p)])
            precondition(g.holdDeadline == nil && g.fireHold(at: 0.6).isEmpty)
            let motion = g.move(to: q, time: 0.75)
            if relative {
                guard motion.count == 1, case let .move(delta, _) = motion[0] else {
                    preconditionFailure("A held finger must move the cursor without pressing again")
                }
                precondition(delta == d)
            } else {
                precondition(motion == [.absolute(q)])
            }
            precondition(end(0, 1) == [.up])
            precondition(g.cancel().isEmpty)

            // With a short delay the button can be released inside the tap window.
            begin(PadHold(enabled: true, delayMS: 200))
            precondition(g.move(to: CGPoint(x: 221, y: 145), time: 0.1).isEmpty)
            precondition(g.fireHold(at: 0.19).isEmpty)
            precondition(g.fireHold(at: 0.21) == [.down(p)])
            precondition(end(0, 0.25) == [.up])

            // A late timer must not lose a hold or add a tap on release.
            begin(PadHold(enabled: true, delayMS: 200))
            precondition(end(0, 0.25) == [.down(p), .up])
            precondition(g.fireHold(at: 0.3).isEmpty)
            begin(hold)
            precondition(end(0, 0.75) == [.down(p), .up])
            precondition(g.fireHold(at: 1).isEmpty)

            begin(hold)
            let delayedStep: PadGesture.Action = relative ? .move(d, 20) : .absolute(q)
            precondition(g.move(to: q, time: 1) == [.down(p), delayedStep])
            precondition(g.fireHold(at: 1.1).isEmpty)
            precondition(end(0, 1.2) == [.up])

            begin(PadHold(enabled: true, delayMS: 1500))
            precondition(g.fireHold(at: 1.49).isEmpty)
            precondition(g.fireHold(at: 1.5) == [.down(p)])
            precondition(g.cancel() == [.up])
            precondition(g.cancel().isEmpty)

            begin(hold)
            precondition(end() == [.click(1, p)])
            precondition(g.fireHold(at: 0.5).isEmpty)
            begin(hold)
            precondition(g.cancel().isEmpty)
            precondition(g.fireHold(at: 0.5).isEmpty)
            begin(hold)
            let drag = g.move(to: CGPoint(x: 226, y: 145), time: 0.1)
            precondition(!drag.isEmpty && g.holdDeadline == nil)
            precondition(g.fireHold(at: 0.5).isEmpty)
            precondition(end(0, 0.6) == (relative ? [] : [.up]))

            // A second finger can start a scroll before the delay, or end a held drag.
            begin(hold)
            precondition(g.add(count: 2, at: p, time: 0.1, trackpad: relative, hold: hold).isEmpty)
            precondition(g.holdDeadline == nil && g.fireHold(at: 0.5).isEmpty)
            precondition(g.move(to: q, time: 0.6) == [.scroll(d, start: true, origin: p)])
            precondition(end(0, 0.7).isEmpty)

            // A three-finger drag can take over before the hold deadline.
            begin(hold)
            precondition(g.add(count: 2, at: p, time: 0.1, trackpad: relative, hold: hold).isEmpty)
            precondition(g.add(count: 3, at: p, time: 0.2, trackpad: relative, hold: hold).isEmpty)
            precondition(g.holdDeadline == nil)
            let destination = CGPoint(x: 252, y: 121)
            let step: PadGesture.Action = relative ? .move(d, 0) : .absolute(destination)
            precondition(g.move(to: q, time: 0.3) == [.down(p), step])
            precondition(g.fireHold(at: 0.5).isEmpty)
            precondition(end(2, 0.6) == [.up])
            precondition(end(0, 0.7).isEmpty)

            begin(hold)
            precondition(g.fireHold(at: 0.5) == [.down(p)])
            precondition(g.add(count: 2, at: q, time: 0.6, trackpad: relative, hold: hold) == [.up])
            precondition(end(1, 0.7).isEmpty)
            precondition(end(0, 0.8).isEmpty)
        }
        print("Acceleration, drag, hold, release, cancellation, scroll and click checks passed")
    }
}
