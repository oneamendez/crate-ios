// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CoreGraphics

@main
struct PanelChecks {
    static func main() {
        let area = CGRect(x: 8, y: 29, width: 1200, height: 900)
        func panel(_ vertical: Bool, _ compact: Bool, _ x: Double, _ y: Double,
                   _ delta: CGSize = .zero, in bounds: CGRect? = nil,
                   pinned: (vertical: Bool, index: Int)? = nil) -> PadBarLayout {
            PadBarLayout(area: bounds ?? area, vertical: vertical, compact: compact, x: x, y: y, delta: delta, pinned: pinned)
        }
        let top = panel(true, false, 1, 0)
        precondition(top.vertical && top.foldSlot == 0 && top.side == 44)
        precondition(top.frame == CGRect(x: 1164, y: 29, width: 44, height: 220))
        let bottom = panel(true, false, 1, 1)
        precondition(bottom.foldSlot == 4 && bottom.frame.maxY == area.maxY)
        let left = panel(false, false, 0, 0)
        let right = panel(false, false, 1, 0)
        precondition(left.foldSlot == 0 && left.frame.minX == area.minX && left.frame.width == 220)
        precondition(right.foldSlot == 4 && right.frame.maxX == area.maxX)

        // A collapsed arrow near the lower left used to move four cells
        // right after expanding horizontally and folding it again.
        let x = 0.005
        let y = 0.88
        let arrow = panel(false, true, x, y)
        precondition(arrow.chevron == "chevron.right")
        let horizontal = panel(false, false, x, y)
        precondition(horizontal.frame.origin == arrow.frame.origin && horizontal.chevron == "chevron.left")
        let column = panel(true, false, x, y)
        precondition(column.frame.minX == arrow.frame.minX && abs(column.frame.maxY - arrow.frame.maxY) < 0.001)
        precondition(column.chevron == "chevron.down")
        let button = panel(true, true, x, y)
        precondition(button.frame == arrow.frame && button.chevron == "chevron.up")
        let restored = panel(false, true, x, y)
        precondition(restored.frame == arrow.frame && restored.chevron == arrow.chevron)

        let short = CGRect(x: 8, y: 20, width: 680, height: 185)
        precondition(!panel(true, false, 0, 1, in: short).vertical)
        let narrow = CGRect(x: 8, y: 20, width: 168, height: 340)
        precondition(panel(false, false, 0, 1, in: narrow).vertical)
        let tiny = CGRect(x: 3, y: 6, width: 80, height: 100)
        precondition(panel(true, false, 0, 1, in: tiny).side > 0)
        let empty = panel(false, false, 0.25, 0.75, in: .zero)
        let untouched = empty.fractions(by: CGSize(width: 8, height: 60))
        precondition(untouched.x == 0.25 && untouched.y == 0.75)

        // Drag through the centre in both directions. The bar follows the
        // finger, then restores exactly where it was released.
        for bounds in [area, short, narrow, tiny] {
            for vertical in [true, false] {
                for compact in [true, false] {
                    for start in [0.0, 0.5, 1.0] {
                        let initial = panel(vertical, compact, start, start, in: bounds)
                        for distance in stride(from: -1400, through: 1400, by: 13) {
                            let delta = CGSize(width: CGFloat(distance), height: CGFloat(distance))
                            let preview = panel(vertical, compact, start, start, delta, in: bounds)
                            precondition(initial.foldSlot == preview.foldSlot)
                            let expectedX = min(bounds.maxX - initial.frame.width,
                                                max(bounds.minX, initial.frame.minX + delta.width))
                            let expectedY = min(bounds.maxY - initial.frame.height,
                                                max(bounds.minY, initial.frame.minY + delta.height))
                            precondition(abs(expectedX - preview.frame.minX) < 0.001)
                            precondition(abs(expectedY - preview.frame.minY) < 0.001)
                            let saved = preview.fractions(by: delta)
                            let restored = panel(vertical, compact, saved.x, saved.y, in: bounds,
                                                 pinned: compact ? nil : (preview.vertical, preview.foldSlot))
                            if !compact { precondition(restored.foldSlot == preview.foldSlot) }
                            precondition(abs(preview.frame.minX - restored.frame.minX) < 0.001)
                            precondition(abs(preview.frame.minY - restored.frame.minY) < 0.001)
                        }
                    }
                }
            }
        }
        print("Pad bar layout checks passed")
    }
}
