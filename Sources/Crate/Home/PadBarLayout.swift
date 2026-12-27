// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CoreGraphics

/// The saved point belongs to the fold button, independent of the bar's axis
/// and length. Only dragging or an explicit reset changes that point.
struct PadBarLayout {
    let frame: CGRect
    let vertical: Bool
    let foldSlot: Int
    let side: CGFloat
    let chevron: String

    private let horizontalAxis: Axis
    private let verticalAxis: Axis

    init(area: CGRect, vertical: Bool, compact: Bool, x: Double, y: Double, delta: CGSize,
         buttons: Int = 5, size: Double = 44, foldIndex: Int? = nil,
         pinned: (vertical: Bool, index: Int)? = nil) {
        let bounds = area.isEmpty || area.isInfinite ? CGRect.zero : area
        let count = max(1, buttons)
        let preferred = CGFloat(size.isFinite ? min(64, max(36, size)) : 44)
        let short = min(bounds.width, bounds.height)
        let long = max(bounds.width, bounds.height)
        let eitherAxisFits = short >= preferred * CGFloat(count)
        let upright = eitherAxisFits || bounds.width == bounds.height ? vertical : bounds.height > bounds.width
        // Reserve one cell of total slack in tight windows. Even when the
        // anchor splits that slack between two edges, all controls still fit
        // in whole slots. Use the same cell size in both orientations.
        let span = eitherAxisFits ? short : long
        let unit = min(preferred, short, span / CGFloat(count == 1 ? 1 : count + 1))
        let axis = upright ? bounds.height : bounds.width
        let fraction = Self.normalized(upright ? y : x)
        let requested = pinned.flatMap { $0.vertical == upright ? $0.index : nil } ?? foldIndex ?? (count - 1)
        let slot = Self.slot(preferred: requested, count: count, span: axis, unit: unit, fraction: fraction)
        let length = compact ? unit : unit * CGFloat(count)
        let inset = compact ? 0 : CGFloat(slot) * unit
        let h = Axis(span: bounds.width, side: unit, extent: upright ? unit : length,
                     inset: upright ? 0 : inset, saved: x)
        let v = Axis(span: bounds.height, side: unit, extent: upright ? length : unit,
                     inset: upright ? inset : 0, saved: y)
        horizontalAxis = h
        verticalAxis = v
        self.vertical = upright
        side = unit
        foldSlot = slot
        let forward = compact == (slot < count / 2)
        chevron = upright ? (forward ? "chevron.down" : "chevron.up")
                           : (forward ? "chevron.right" : "chevron.left")
        frame = CGRect(x: bounds.minX + h.offset(by: delta.width),
                       y: bounds.minY + v.offset(by: delta.height),
                       width: h.extent, height: v.extent)
    }

    private static func normalized(_ value: Double) -> Double {
        value.isFinite ? min(1, max(0, value)) : 0.5
    }

    private static func slot(preferred: Int, count: Int, span: CGFloat, unit: CGFloat,
                             fraction: Double) -> Int {
        guard count > 1, unit > 0 else { return 0 }
        let travel = max(0, span - unit)
        let before = CGFloat(fraction) * travel
        let after = travel - before
        let last = count - 1
        // Tolerate subpixel roundoff when a saved fraction lands on a boundary.
        let lower = max(0, last - Int(after / unit + 1e-8))
        let upper = min(last, Int(before / unit + 1e-8))
        // An end button remains at an end whenever possible. A user-selected
        // middle slot only changes if it would push controls off screen.
        if preferred == last && upper < last && lower == 0 { return 0 }
        if preferred == 0 && lower > 0 && upper == last { return last }
        return max(lower, min(upper, preferred))
    }

    // Always use the total gesture translation. The preview delta is not accumulated.
    func fractions(by translation: CGSize) -> (x: Double, y: Double) {
        (horizontalAxis.fraction(by: translation.width), verticalAxis.fraction(by: translation.height))
    }

    private struct Axis {
        let travel: CGFloat
        let extent: CGFloat
        let room: CGFloat
        let inset: CGFloat
        let saved: Double

        init(span: CGFloat, side: CGFloat, extent: CGFloat, inset: CGFloat, saved: Double) {
            travel = max(0, span - side)
            room = max(0, span - extent)
            self.extent = extent
            self.inset = inset
            self.saved = PadBarLayout.normalized(saved)
        }

        func offset(by translation: CGFloat) -> CGFloat {
            let start = CGFloat(saved) * travel - inset
            return min(room, max(0, start + translation))
        }

        func fraction(by translation: CGFloat) -> Double {
            guard travel > 0, translation != 0 else { return saved }
            return PadBarLayout.normalized(Double((offset(by: translation) + inset) / travel))
        }
    }
}
