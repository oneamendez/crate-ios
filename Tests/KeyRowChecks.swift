// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CoreGraphics

@main
struct KeyRowChecks {
    static func main() {
        let arrows = KeyRowLayout.arrows
        precondition(arrows.map { $0.code } == [105, 106, 103, 108])
        precondition(arrows.map { $0.label } == ["Left", "Right", "Up", "Down"])
        precondition(arrows.map { $0.icon } == ["arrow.left", "arrow.right", "arrow.up", "arrow.down"])
        for width in [CGFloat(0), 240, 320, 375, 390, 500, 700, 834, 1024, 1194, 1392] {
            for phone in [true, false] {
                for required in 8...10 {
                    let row = KeyRowLayout(width: width, phone: phone, required: required, symbols: 4, functions: 10)
                    let used = CGFloat(required + row.symbolCount) * (row.keyWidth + row.gap)
                        + CGFloat(row.functionCount) * (row.functionWidth + row.gap) + row.gap
                    precondition(abs(used - width) < 0.001 && row.keyWidth >= 0)
                    if width >= 320 { precondition(row.keyWidth >= 24) }
                    if width >= 1024 { precondition(row.functionCount == 10 && row.symbolCount == 4) }
                }
            }
        }
        precondition(PasteLine.validated("  hello, привет!\r\n") == "  hello, привет!")
        for bad in ["", "\r\n", "a\tb", "a\nb", "a\u{2028}b", "a\u{0}b", String(repeating: "я", count: 2049)] {
            precondition(PasteLine.validated(bad) == nil)
        }
        precondition(PasteLine.validated(String(repeating: "я", count: 2048)) != nil)
        print("Key row and paste checks passed")
    }
}
