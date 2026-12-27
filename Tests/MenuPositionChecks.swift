// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CoreGraphics

@main
struct MenuPositionChecks {
    static func main() {
        let area = CGRect(x: 18, y: 30, width: 1200, height: 900)
        func layout(_ bounds: CGRect, _ x: Double, _ y: Double) -> MenuPosition {
            MenuPosition(area: bounds, x: x, y: y, leading: false, top: false)
        }
        func close(_ a: CGPoint, _ b: CGPoint) {
            precondition(abs(a.x - b.x) < 0.0001 && abs(a.y - b.y) < 0.0001)
        }
        for leading in [false, true] {
            for top in [false, true] {
                let old = MenuPosition(area: area, x: -1, y: -1, leading: leading, top: top)
                close(old.center(), CGPoint(x: leading ? 52 : 1184, y: top ? 64 : 896))
            }
        }
        let original = layout(area, -1, -1)
        close(layout(area, .nan, 0).center(), original.center())
        let drag = CGSize(width: -371.25, height: -182.75)
        let preview = original.center(by: drag)
        close(preview, CGPoint(x: 812.75, y: 713.25))
        close(original.center(), CGPoint(x: 1184, y: 896)) // cancellation
        let saved = original.fractions(by: drag)
        close(layout(area, saved.x, saved.y).center(), preview)
        let rotated = CGRect(x: 8, y: 45, width: 900, height: 1200)
        let portrait = layout(rotated, saved.x, saved.y)
        close(portrait.center(), CGPoint(x: 30 + CGFloat(saved.x) * 856,
                                         y: 67 + CGFloat(saved.y) * 1156))
        close(portrait.center(by: CGSize(width: -2000, height: 2000)), CGPoint(x: 30, y: 1223))
        let tiny = layout(CGRect(x: 3, y: 6, width: 30, height: 18), 0.6, 0.3)
        precondition(tiny.side == 18)
        let shift = CGSize(width: -40, height: 55)
        close(tiny.center(by: shift), CGPoint(x: 12, y: 15))
        precondition(tiny.fractions(by: shift).y == 0.3)
        for empty in [CGRect.zero, .null, .infinite] {
            let hidden = layout(empty, 0.2, 0.8)
            precondition(hidden.side == 0)
            close(hidden.center(by: shift), .zero)
        }
        print("Free menu checks passed: legacy corners, exact drop, cancellation, rotation and tiny windows")
    }
}
