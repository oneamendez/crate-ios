// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CoreGraphics

/// Relative movement has a constant sensitivity unless acceleration is enabled.
struct PadTuning {
    static let accelerationKey = "crate.touch.cursor.acceleration"
    static let defaultAcceleration = false

    // The external display uses the original speed curve independently of local settings.
    static let externalDisplay = PadTuning(accelerationEnabled: true)

    var drag: CGFloat = 2
    var threshold: CGFloat = 2
    var cursor: CGFloat = 1
    var scroll: CGFloat = 1
    var accelerationEnabled = PadTuning.defaultAcceleration

    func gain(speed: CGFloat, dragging: Bool) -> CGFloat {
        if dragging { return 1.5 * min(4, max(0.5, drag)) }
        let base = 1.5 * min(3, max(0.5, cursor))
        guard accelerationEnabled else { return base }
        return base * (1 + min(max((speed - 150) / 500, 0), 2))
    }
}

/// One-finger primary-button hold. The slider and stored value use milliseconds.
struct PadHold: Equatable {
    static let enabledKey = "crate.touch.hold.enabled"
    static let delayKey = "crate.touch.hold.delayMS"
    static let defaultDelay = 500.0
    static let delays = 200.0...1500.0
    static let step = 50.0

    var enabled = false
    var delayMS = PadHold.defaultDelay

    var seconds: TimeInterval {
        let delay = delayMS.isFinite ? delayMS : Self.defaultDelay
        return min(Self.delays.upperBound, max(Self.delays.lowerBound, delay)) / 1000
    }
}

/// A direct-touch sequence, from the first finger down to the last one up.
/// Input positions are centroids in view points, independent of the guest resolution.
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
    private(set) var holdDeadline: TimeInterval?

    /// Once the primary button is down, a lift releases it without another click.
    /// Mark movement as started so direct mode never sends a second down.
    mutating func fireHold(at time: TimeInterval) -> [Action] {
        guard let deadline = holdDeadline, time >= deadline,
              fingers == 1, !finishing, !moving, !holding else { return [] }
        holdDeadline = nil
        tapAllowed = false
        moving = true
        holding = true
        return [.down(anchor)]
    }

    mutating func add(count: Int, at point: CGPoint, time: TimeInterval,
                      trackpad: Bool, hold: PadHold = PadHold()) -> [Action] {
        holdDeadline = nil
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
            if count == 1 && hold.enabled { holdDeadline = time + hold.seconds }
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
        // The first move after the deadline can arrive ahead of the scheduled wake.
        let beganHold = fireHold(at: time)
        let first = !moving
        if first {
            let slop: CGFloat = fingers == 3 ? max(1, min(8, tuning.threshold)) : 6
            guard hypot(point.x - anchor.x, point.y - anchor.y) >= slop else { return [] }
            holdDeadline = nil
            moving = true
            tapAllowed = false
        }
        let change = CGPoint(x: point.x - last.x, y: point.y - last.y)
        let dt = max(1.0 / 240, time - lastTime)
        lastTime = time
        last = point
        guard change != .zero else { return beganHold }
        switch fingers {
        case 1 where relative:
            let move = Action.move(change, hypot(change.x, change.y) / CGFloat(dt))
            return beganHold.isEmpty ? [move] : beganHold + [move]
        case 1:
            if !beganHold.isEmpty { return beganHold + [.absolute(point)] }
            // Preserve the original direct drag threshold before a hold starts.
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
        // The finger may lift after the deadline but before the timer runs.
        // Honor the event timestamp and release the button exactly once.
        var result = fireHold(at: time)
        holdDeadline = nil
        if !finishing {
            finishing = true
            result += release()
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
