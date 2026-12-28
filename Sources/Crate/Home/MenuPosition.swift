// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CoreGraphics

/// The button's centre travels over the area in which its whole circle fits.
/// Only a completed drag writes the fractions, never a resize or rotation.
struct MenuPosition {
    let side: CGFloat
    private let origin: CGPoint
    private let travel: CGSize
    private let start: CGPoint

    init(area: CGRect, x: Double, y: Double, leading: Bool, top: Bool) {
        let bounds = area.isEmpty || area.isInfinite ? CGRect.zero : area
        let diameter = max(0, min(44, bounds.width, bounds.height))
        side = diameter
        origin = CGPoint(x: bounds.minX + diameter / 2, y: bounds.minY + diameter / 2)
        travel = CGSize(width: bounds.width - diameter, height: bounds.height - diameter)

        // Preserve the legacy 12-point inset until the first free drag.
        func fallback(_ room: CGFloat, near: Bool) -> CGFloat {
            let inset = room > 0 ? min(0.5, 12 / room) : 0.5
            return near ? inset : 1 - inset
        }
        if (0.0...1.0).contains(x) && (0.0...1.0).contains(y) {
            start = CGPoint(x: CGFloat(x), y: CGFloat(y))
        } else {
            start = CGPoint(x: fallback(travel.width, near: leading),
                            y: fallback(travel.height, near: top))
        }
    }

    func fractions(by delta: CGSize) -> (x: Double, y: Double) {
        func moved(_ value: CGFloat, _ shift: CGFloat, _ room: CGFloat) -> Double {
            guard room > 0, shift.isFinite else { return Double(value) }
            return Double(min(1, max(0, value + shift / room)))
        }
        return (moved(start.x, delta.width, travel.width),
                moved(start.y, delta.height, travel.height))
    }

    func center(by delta: CGSize = .zero) -> CGPoint {
        let f = fractions(by: delta)
        return CGPoint(x: origin.x + CGFloat(f.x) * travel.width,
                       y: origin.y + CGFloat(f.y) * travel.height)
    }
}
