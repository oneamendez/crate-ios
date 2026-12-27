// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CoreGraphics

/// All coordinates are local to the display view. Only the presentation
/// rectangle changes when the keyboard appears, never the guest's output mode.
enum KeyboardViewport {
    static func picture(_ image: CGSize, in region: CGRect, keyboard: CGRect?,
                        accessory: CGRect? = nil) -> CGRect {
        guard image.width > 0, image.height > 0, !region.isEmpty else { return region }
        func fit(_ rect: CGRect) -> CGRect {
            guard !rect.isEmpty else { return .zero }
            let scale = min(rect.width / image.width, rect.height / image.height)
            let w = image.width * scale, h = image.height * scale
            return CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
        }

        // The end frame on some keyboards already includes the accessory.
        // Union avoids counting the same strip twice.
        var blocked = CGRect.null
        for frame in [keyboard, accessory].compactMap({ $0 }) {
            let overlap = region.intersection(frame)
            if !overlap.isEmpty { blocked = blocked.union(overlap) }
        }
        let full = fit(region)
        guard !blocked.isNull, full.intersects(blocked) else { return full }

        var result = fit(CGRect(x: region.minX, y: region.minY, width: region.width,
                                height: blocked.minY - region.minY))
        // A floating iPad keyboard can sit near the top. Prefer above it on
        // equal fits, otherwise use the largest clear space alongside or below.
        if blocked.width < region.width * 0.9 || result.isEmpty {
            let alternatives = [
                CGRect(x: region.minX, y: region.minY, width: blocked.minX - region.minX, height: region.height),
                CGRect(x: blocked.maxX, y: region.minY, width: region.maxX - blocked.maxX, height: region.height),
                CGRect(x: region.minX, y: blocked.maxY, width: region.width, height: region.maxY - blocked.maxY)
            ]
            for area in alternatives {
                let option = fit(area)
                if option.width > result.width { result = option }
            }
        }
        return result.isEmpty ? full : result
    }
}
