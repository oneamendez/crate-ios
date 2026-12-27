// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CoreGraphics

struct KeyRowLayout {
    static let arrows: [(icon: String, code: UInt16, label: String)] = [
        ("arrow.left", 105, "Left"), ("arrow.right", 106, "Right"),
        ("arrow.up", 103, "Up"), ("arrow.down", 108, "Down")
    ]
    let gap: CGFloat
    let keyWidth: CGFloat
    let pasteWidth: CGFloat
    let functionWidth: CGFloat
    let symbolCount: Int
    let functionCount: Int

    /// Keep arrows, paste and dismiss reachable even in a narrow split view.
    init(width: CGFloat, phone: Bool, required: Int, symbols: Int, functions: Int, hasPaste: Bool = false) {
        let minimum: CGFloat = width < 380 ? 24 : (phone ? 28 : 36)
        let space = max(0, width)
        let pad = min(4, space / CGFloat(2 * (required + 1)))
        // The native icon needs more room than a symbol key. Drop optional
        // symbols first, then share any remaining shortage with the whole row.
        let extra = hasPaste ? max(0, 36 - minimum) : 0
        let slots = max(0, Int((space - pad - extra) / (minimum + pad)) - required)
        let shown = min(symbols, slots)
        let count = min(functions, slots - shown)
        let fixed = required + shown
        gap = pad
        functionWidth = minimum
        functionCount = count
        symbolCount = shown
        let reserved = CGFloat(count) * (minimum + pad) + CGFloat(fixed + 1) * pad
        let usable = max(0, space - reserved)
        let equal = usable / CGFloat(fixed)
        pasteWidth = hasPaste ? min(max(36, equal), equal * 1.5, usable) : 0
        keyWidth = hasPaste ? (usable - pasteWidth) / CGFloat(max(1, fixed - 1)) : equal
    }

    func pasteFrame(right: CGFloat, rowHeight: CGFloat) -> CGRect {
        let height = min(rowHeight, max(32, rowHeight - 8))
        return CGRect(x: right - pasteWidth, y: (rowHeight - height) / 2,
                      width: pasteWidth, height: height)
    }
}
