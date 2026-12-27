// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CoreGraphics

@main
struct DragChecks {
    static func main() {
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
        print("Trackpad drag, hold, release, cancellation, scroll and click checks passed")
    }
}
