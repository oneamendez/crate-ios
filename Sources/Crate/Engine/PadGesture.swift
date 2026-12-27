// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CoreGraphics

/// A direct-touch sequence, from the first finger down to the last one up.
/// Input positions are centroids in view points, independent of the guest resolution.
struct PadTuning {
    var drag: CGFloat = 2
    var threshold: CGFloat = 2
    var cursor: CGFloat = 1
    var scroll: CGFloat = 1

    func gain(speed: CGFloat, dragging: Bool) -> CGFloat {
        if dragging { return 1.5 * min(4, max(0.5, drag)) }
        let acceleration = 1 + min(max((speed - 150) / 500, 0), 2)
        return 1.5 * min(3, max(0.5, cursor)) * acceleration
    }
}

struct PadGesture {
    enum Action: Equatable {
        case click(UInt32, CGPoint)
        case move(CGPoint, CGFloat)
        case scroll(CGPoint, start: Bool, origin: CGPoint)
        case down(CGPoint)
        case absolute(CGPoint)
        case up
    }

    private var fingers = 0
    private var start: TimeInterval = 0
    private var lastTime: TimeInterval = 0
    private var anchor = CGPoint.zero
    private var last = CGPoint.zero
    private var moving = false
    private var holding = false
    private var finishing = false
    private var tapAllowed = false
    private var relative = true
    private static let tapLimit = 0.35

    mutating func add(count: Int, at point: CGPoint, time: TimeInterval,
                      trackpad: Bool) -> [Action] {
        guard !finishing else { tapAllowed = false; return [] }
        // A third finger brushing the surface during a scroll must not grab a window.
        if holding || (moving && fingers == 2) || count > 3 || count <= fingers {
            finishing = true
            tapAllowed = false
            return release()
        }
        if fingers == 0 {
            start = time
            relative = trackpad
            tapAllowed = true
        }
        // Never translate the jump in centroid when another finger lands.
        fingers = count
        anchor = point
        last = point
        lastTime = time
        moving = false
        if count == 3 { tapAllowed = false }
        return []
    }

    mutating func move(to point: CGPoint, time: TimeInterval, tuning: PadTuning = PadTuning()) -> [Action] {
        guard !finishing, fingers > 0 else { return [] }
        let first = !moving
        if first {
            let slop: CGFloat = fingers == 3 ? max(1, min(8, tuning.threshold)) : 6
            guard hypot(point.x - anchor.x, point.y - anchor.y) >= slop else { return [] }
            moving = true
            tapAllowed = false
        }
        let change = CGPoint(x: point.x - last.x, y: point.y - last.y)
        let dt = max(1.0 / 240, time - lastTime)
        lastTime = time
        last = point
        guard change != .zero else { return [] }
        switch fingers {
        case 1 where relative:
            return [.move(change, hypot(change.x, change.y) / CGFloat(dt))]
        case 1:
            // A stationary long press in direct mode should not turn into a drag.
            if first && time - start >= Self.tapLimit { finishing = true; return [] }
            holding = true
            return first ? [.down(anchor), .absolute(point)] : [.absolute(point)]
        case 2:
            return [.scroll(change, start: first, origin: anchor)]
        case 3:
            holding = true
            // Constant gain keeps fine text selection predictable. The trackpad
            // presses at the existing cursor and never warps it to the fingers.
            let factor = max(0.5, min(4, tuning.drag))
            let destination = CGPoint(x: anchor.x + (point.x - anchor.x) * factor,
                                      y: anchor.y + (point.y - anchor.y) * factor)
            let step: Action = relative ? .move(change, 0) : .absolute(destination)
            return first ? [.down(anchor), step] : [step]
        default:
            return []
        }
    }

    mutating func lift(remaining: Int, time: TimeInterval) -> [Action] {
        var result: [Action] = []
        if !finishing {
            finishing = true
            result = release()
        }
        // After the first lift, consume the rest of the sequence. No switch
        // from dragging to scrolling, and no left click on the final lift.
        if remaining == 0 {
            if tapAllowed && time - start < Self.tapLimit && (fingers == 1 || fingers == 2) {
                result.append(.click(fingers == 1 ? 1 : 2, anchor))
            }
            self = PadGesture()
        }
        return result
    }

    mutating func cancel() -> [Action] {
        let result = release()
        self = PadGesture()
        return result
    }

    private mutating func release() -> [Action] {
        guard holding else { return [] }
        holding = false
        return [.up]
    }
}

/// Finger movement produces whole Linux wheel notches. Keep the physical
/// mouse and system trackpad on their own path. The caller supplies a
/// monotonic clock, so a delayed callback never needs to catch up in a burst.
struct PadScroll {
    struct Step: Equatable {
        let dx: Int32
        let dy: Int32
    }

    private enum Axis { case horizontal, vertical }
    private var axis: Axis?
    private var initial = CGPoint.zero
    private var points: CGFloat = 0
    private var lastMotion: TimeInterval = 0
    private var nextStep: TimeInterval = 0
    private static let notch: CGFloat = 20
    private static let interval: TimeInterval = 1.0 / 60
    private static let stale: TimeInterval = 0.08

    mutating func add(_ movement: CGPoint, tuning: PadTuning, at time: TimeInterval) {
        var delta = movement
        if axis == nil {
            initial.x += delta.x
            initial.y += delta.y
            let x = abs(initial.x), y = abs(initial.y)
            // PadGesture already applies the two-finger slop. Wait a little
            // longer if the initial direction is too close to a diagonal.
            guard max(x, y) >= 12 || max(x, y) > min(x, y) * 1.3 else { return }
            axis = x > y ? .horizontal : .vertical
            delta = initial
        }
        let distance = axis == .horizontal ? delta.x : delta.y
        guard distance != 0 else { return }
        if points * distance < 0 {
            // Discard both the fractional carry and queued ticks on reversal.
            points = 0
        } else if time - lastMotion > Self.stale {
            // Keep the fraction for slow intentional scrolling.
            points = points.truncatingRemainder(dividingBy: Self.notch)
        }
        lastMotion = time
        let updated = points + distance * min(3, max(0.5, tuning.scroll))
        // At most three ticks including the immediate one.
        let cap = Self.notch * 3
        points = max(-cap, min(cap, updated))
    }

    mutating func take(at time: TimeInterval) -> Step? {
        if time - lastMotion > Self.stale {
            points = points.truncatingRemainder(dividingBy: Self.notch)
        }
        guard abs(points) >= Self.notch, time >= nextStep else { return nil }
        let amount: Int32 = points > 0 ? -1 : 1
        points += CGFloat(amount) * Self.notch
        nextStep = time + Self.interval
        return axis == .horizontal ? Step(dx: amount, dy: 0) : Step(dx: 0, dy: amount)
    }

    func delay(at time: TimeInterval) -> TimeInterval? {
        guard abs(points) >= Self.notch else { return nil }
        return max(0, nextStep - time)
    }

    mutating func cancel() { self = PadScroll() }
}
