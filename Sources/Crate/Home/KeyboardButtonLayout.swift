// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CoreGraphics

/// A position is stored as fractions of the space in which the full button
/// fits, so rotating the device or showing the keyboard never overwrites it.
struct KeyboardButtonLayout {
    static let sizes = 36.0...88.0
    static let defaultSize = 52.0
    static let defaultOpacity = 0.8
    static let defaultX = 1.0
    static let defaultY = 0.72

    let diameter: CGFloat
    let hitSize: CGFloat
    private let origin: CGPoint
    private let travel: CGSize

    init(area: CGRect, size: Double) {
        let clamped = min(Self.sizes.upperBound, max(Self.sizes.lowerBound, size))
        let available = max(0, min(area.width, area.height))
        let visible = min(available, CGFloat(clamped))
        let hit = min(available, max(44, visible))
        let edge = min(10, (available - hit) / 2)
        diameter = visible
        hitSize = hit
        origin = CGPoint(x: area.minX + edge + hit / 2, y: area.minY + edge + hit / 2)
        travel = CGSize(width: max(0, area.width - 2 * edge - hit),
                        height: max(0, area.height - 2 * edge - hit))
    }

    private func unit(_ value: CGFloat) -> CGFloat { min(1, max(0, value)) }

    /// Keep a stored coordinate if the window temporarily has no room to move.
    func fractions(x: Double, y: Double, by delta: CGSize) -> (x: Double, y: Double) {
        let dx = travel.width > 0 ? delta.width / travel.width : 0
        let dy = travel.height > 0 ? delta.height / travel.height : 0
        return (Double(unit(unit(CGFloat(x)) + dx)), Double(unit(unit(CGFloat(y)) + dy)))
    }

    func center(x: Double, y: Double, by delta: CGSize = .zero) -> CGPoint {
        let f = fractions(x: x, y: y, by: delta)
        return CGPoint(x: origin.x + CGFloat(f.x) * travel.width,
                       y: origin.y + CGFloat(f.y) * travel.height)
    }
}
