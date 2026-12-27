// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CoreGraphics

@main
struct KeyboardChecks {
    static func main() {
        let desktop = CGSize(width: 1600, height: 1000)
        let screen = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let keyboard = CGRect(x: 0, y: 500, width: 1200, height: 300)
        let accessory = CGRect(x: 0, y: 456, width: 1200, height: 44)
        let full = KeyboardViewport.picture(desktop, in: screen, keyboard: nil)
        precondition(full == CGRect(x: 0, y: 25, width: 1200, height: 750))
        let shown = KeyboardViewport.picture(desktop, in: screen, keyboard: keyboard)
        precondition(shown == CGRect(x: 200, y: 0, width: 800, height: 500))
        let withBar = KeyboardViewport.picture(desktop, in: screen, keyboard: keyboard, accessory: accessory)
        let included = KeyboardViewport.picture(desktop, in: screen, keyboard: keyboard.union(accessory),
                                                accessory: accessory)
        precondition(withBar == included)
        precondition(abs(withBar.maxY - 456) < 0.001 && abs(withBar.midX - 600) < 0.001)
        precondition(abs(withBar.width / withBar.height - 1.6) < 0.001)
        let restored = KeyboardViewport.picture(desktop, in: screen, keyboard: nil)
        precondition(restored == full)
        let outside = CGRect(x: -600, y: 200, width: 550, height: 280)
        precondition(KeyboardViewport.picture(desktop, in: screen, keyboard: outside) == full)
        let folded = CGRect(x: 0, y: 0, width: 1200, height: 400)
        let foldedImage = KeyboardViewport.picture(desktop, in: folded, keyboard: keyboard, accessory: accessory)
        precondition(foldedImage == KeyboardViewport.picture(desktop, in: folded, keyboard: nil))
        let floating = CGRect(x: 10, y: 15, width: 300, height: 230)
        let side = KeyboardViewport.picture(desktop, in: screen, keyboard: floating)
        precondition(side.width >= 880 && side.minX >= floating.maxX && side.maxX <= screen.maxX)
        let split = CGRect(x: 40, y: 70, width: 650, height: 710)
        let shifted = KeyboardViewport.picture(desktop, in: split, keyboard: keyboard)
        precondition(abs(shifted.midX - split.midX) < 0.001 && shifted.minY >= split.minY)
        precondition(shifted.maxY <= keyboard.minY)
        let portrait = CGRect(x: 0, y: 0, width: 800, height: 1200)
        let lower = CGRect(x: 0, y: 780, width: 800, height: 420)
        let raised = KeyboardViewport.picture(desktop, in: portrait, keyboard: lower)
        precondition(raised.width == 800 && raised.maxY <= lower.minY)
        print("Keyboard viewport checks OK")
    }
}
