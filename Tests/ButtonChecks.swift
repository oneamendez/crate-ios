// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CoreGraphics

@main
struct ButtonChecks {
    static func main() {
        let area = CGRect(x: 12, y: 30, width: 1300, height: 900)
        let layout = KeyboardButtonLayout(area: area, size: 52)
        let start = layout.center(x: 0.5, y: 0.5)
        precondition(start == CGPoint(x: area.midX, y: area.midY))
        let move = CGSize(width: 38, height: -53)
        let final = layout.center(x: 0.5, y: 0.5, by: move)
        let saved = layout.fractions(x: 0.5, y: 0.5, by: move)
        precondition(abs(final.x - start.x - 38) < 0.001 && abs(final.y - start.y + 53) < 0.001)
        precondition(final == layout.center(x: saved.x, y: saved.y))
        let clipped = layout.fractions(x: 0.5, y: 0.5, by: CGSize(width: 8000, height: -8000))
        precondition(clipped.x == 1 && clipped.y == 0)
        let corner = layout.center(x: clipped.x, y: clipped.y)
        precondition(corner.x == area.maxX - 36 && corner.y == area.minY + 36)
        let small = KeyboardButtonLayout(area: area, size: 3)
        precondition(small.diameter == 36 && small.hitSize == 44)
        let above = CGRect(x: 0, y: 16, width: 920, height: 315)
        let big = KeyboardButtonLayout(area: above, size: 9999)
        precondition(big.diameter == 88 && big.hitSize == 88)
        let lower = big.center(x: 0, y: 1)
        precondition(lower.y == above.maxY - 54 && lower.x == above.minX + 54)
        let tiny = KeyboardButtonLayout(area: CGRect(x: 0, y: 4, width: 10, height: 10), size: 52)
        precondition(tiny.center(x: saved.x, y: saved.y) == CGPoint(x: 5, y: 9))
        let preserved = tiny.fractions(x: saved.x, y: saved.y, by: move)
        precondition(preserved.x == saved.x && preserved.y == saved.y)
        print("Floating keyboard button checks passed")
    }
}
