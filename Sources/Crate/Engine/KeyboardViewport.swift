// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CoreGraphics

/// All coordinates are local to the display view. Only the presentation
/// rectangle changes when the keyboard appears, never the guest's output mode.
enum KeyboardViewport {
    // A compact keyboard floats over the desktop. Its position must not
    // change the coordinate space in which the user placed the controls.
    // The full-width accessory can remain docked even with a floating keyboard.
    static func bottomInset(in region: CGRect, keyboard: CGRect?, accessory: CGRect? = nil) -> CGFloat {
        guard !region.isEmpty else { return 0 }
        var edge = region.maxY
        for frame in [keyboard, accessory].compactMap({ $0 }) {
            let overlap = region.intersection(frame)
            guard !overlap.isEmpty, overlap.width >= region.width * 0.9,
                  overlap.maxY >= edge - 1 else { continue }
            edge = min(edge, overlap.minY)
        }
        // Ignore invalid transition frames that would cover the entire view.
        return edge > region.minY ? region.maxY - edge : 0
    }

    static func picture(_ image: CGSize, in region: CGRect, keyboard: CGRect?,
                        accessory: CGRect? = nil) -> CGRect {
        guard image.width > 0, image.height > 0, !region.isEmpty else { return region }
        let inset = bottomInset(in: region, keyboard: keyboard, accessory: accessory)
        let available = region.height - inset
        let scale = min(region.width / image.width, available / image.height)
        let w = image.width * scale, h = image.height * scale
        // Preserve the original centred picture if letterboxing already
        // leaves enough room. Otherwise move it just above the docked keys.
        let y = min(region.midY - h / 2, region.maxY - inset - h)
        return CGRect(x: region.midX - w / 2, y: y, width: w, height: h)
    }
}
