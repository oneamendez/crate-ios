// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CoreGraphics

struct PadBarLayout {
    let frame: CGRect
    let vertical: Bool
    let first: Bool
    let side: CGFloat

    private let expandedLength: CGFloat
    private let horizontalAxis: Axis
    private let verticalAxis: Axis

    init(area: CGRect, vertical: Bool, compact: Bool, x: Double, y: Double, delta: CGSize,
         buttons: Int = 5, size: Double = 44) {
        let bounds = area.isEmpty || area.isInfinite ? CGRect.zero : area
        let count = CGFloat(max(1, buttons))
        let preferredSide = CGFloat(size.isFinite ? min(64, max(36, size)) : 44)
        let preferredLength = vertical ? bounds.height : bounds.width
        let alternateLength = vertical ? bounds.width : bounds.height
        let flip = preferredLength < preferredSide * count && alternateLength > preferredLength
        let upright = flip ? !vertical : vertical
        let length = upright ? bounds.height : bounds.width
        let breadth = upright ? bounds.width : bounds.height
        // Use the same dimensions in both states, even in a small split window.
        let unit = min(preferredSide, breadth, length / count)
        expandedLength = unit * count
        let bar = compact ? unit : expandedLength
        let h = Axis(span: bounds.width, side: unit, extent: upright ? unit : bar, saved: x)
        let v = Axis(span: bounds.height, side: unit, extent: upright ? bar : unit, saved: y)
        horizontalAxis = h
        verticalAxis = v
        self.vertical = upright
        side = unit
        first = upright ? v.first : h.first
        frame = CGRect(x: bounds.minX + h.offset(by: delta.width),
                       y: bounds.minY + v.offset(by: delta.height),
                       width: h.extent, height: v.extent)
    }

    // Always use the total gesture translation. The preview delta is not accumulated.
    func fractions(by translation: CGSize) -> (x: Double, y: Double) {
        (horizontalAxis.fraction(by: translation.width), verticalAxis.fraction(by: translation.height))
    }

    // When folding, keep the visible button in the very same slot. Unfold
    // around that slot, clamping the whole panel only at the screen edges.
    func togglingFold(at index: Int, expanding: Bool) -> (x: Double, y: Double) {
        let distance = CGFloat(index) * side
        let extra = max(0, expandedLength - side)
        if vertical {
            return (horizontalAxis.saved, verticalAxis.toggled(distance, extra, expanding))
        }
        return (horizontalAxis.toggled(distance, extra, expanding), verticalAxis.saved)
    }

    private struct Axis {
        let travel: CGFloat
        let extent: CGFloat
        let extra: CGFloat
        let saved: Double
        var first: Bool { saved <= 0.5 }

        init(span: CGFloat, side: CGFloat, extent: CGFloat, saved: Double) {
            travel = max(0, span - side)
            self.extent = extent
            extra = extent - side
            self.saved = saved.isFinite ? min(1, max(0, saved)) : 0.5
        }

        // Store the collapse button's position, but move the whole frame. Keep
        // the order fixed throughout the drag, even when crossing the midpoint.
        func offset(by translation: CGFloat) -> CGFloat {
            let room = max(0, travel - extra)
            let anchor = CGFloat(saved) * travel
            let start = min(room, max(0, anchor - (first ? 0 : extra)))
            return min(room, max(0, start + translation))
        }

        func fraction(by translation: CGFloat) -> Double {
            guard travel > extra, translation != 0 else { return saved }
            return fraction(start: offset(by: translation), extra: extra)
        }

        func toggled(_ distance: CGFloat, _ extra: CGFloat, _ expanding: Bool) -> Double {
            guard travel > 0 else { return saved }
            let start = offset(by: 0)
            if !expanding { return Double(min(1, max(0, (start + distance) / travel))) }
            let clamped = min(max(0, travel - extra), max(0, start - distance))
            return fraction(start: clamped, extra: extra)
        }

        private func fraction(start: CGFloat, extra: CGFloat) -> Double {
            let leading = Double(start / travel)
            let trailing = min(1, Double((start + extra) / travel))
            // Retain the current order wherever both ends are valid anchors.
            // If we must flip on release, the opposite end gives the same frame.
            if first { return leading <= 0.5 ? leading : trailing }
            return trailing > 0.5 ? trailing : leading
        }
    }
}
