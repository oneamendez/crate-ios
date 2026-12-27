// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import CoreGraphics

@main
struct PanelConfigurationChecks {
    static func main() {
        let defaults: [PanelItem] = [.touch, .keyboard, .paste, .more, .fold]
        var edited = PanelConfiguration()
        precondition(edited.visible == defaults)
        edited.move(from: IndexSet(integer: 0), to: 5)
        precondition(edited.visible == [.keyboard, .paste, .more, .fold, .touch])
        edited.move(from: IndexSet(integer: 4), to: 0)
        precondition(edited.visible == defaults)
        edited.move(from: IndexSet([1, 3]), to: 0)
        precondition(edited.visible == [.keyboard, .more, .touch, .paste, .fold])
        edited.toggle(.paste)
        precondition(edited.visible == [.keyboard, .more, .touch, .fold])
        precondition(edited.displayed(compact: true) == [.fold])
        edited.toggle(.fold)
        precondition(edited.displayed(compact: true) == [.keyboard, .more, .touch])
        precondition(PanelConfiguration(edited.encoded) == edited)
        let bad = PanelConfiguration("missing,-paste,-paste,touch,")
        precondition(bad.order == [.paste, .touch, .keyboard, .more, .fold])
        precondition(bad.hidden == [.paste])
        precondition(PanelConfiguration("").visible == defaults)
        var cases = 0
        func test(_ order: [PanelItem], rest: [PanelItem]) {
            if !rest.isEmpty {
                for item in rest { test(order + [item], rest: rest.filter { $0 != item }) }
                return
            }
            for mask in 0..<32 {
                var layout = PanelConfiguration(order.map(\.rawValue).joined(separator: ","))
                for i in order.indices where (mask & (1 << i)) != 0 { layout.toggle(order[i]) }
                precondition(PanelConfiguration(layout.encoded) == layout)
                let enabled = order.indices.filter { (mask & (1 << $0)) == 0 }.map { order[$0] }
                let visible: [PanelItem] = enabled == [.fold] ? [] : enabled
                precondition(layout.visible == visible)
                precondition(layout.displayed(compact: false) == visible)
                precondition(layout.displayed(compact: true) == (visible.contains(.fold) ? [.fold] : visible))
                for item in layout.hidden { layout.toggle(item) }
                precondition(layout.visible == order)
                cases += 1
            }
        }
        test([], rest: defaults)
        precondition(cases == 3840)
        for area in [CGRect(x: 8, y: 29, width: 1200, height: 900),
                     CGRect(x: 1, y: 3, width: 150, height: 285),
                     CGRect(x: 1, y: 6, width: 80, height: 100)] {
            for vertical in [true, false] {
                for count in 1...5 {
                    for size in [36.0, 44.0, 64.0] {
                        for fraction in [0.0, 0.4, 0.5, 0.57, 1.0] {
                            func layout(_ x: Double, _ y: Double, compact: Bool) -> PadBarLayout {
                                PadBarLayout(area: area, vertical: vertical, compact: compact,
                                             x: x, y: y, delta: .zero, buttons: count, size: size)
                            }
                            let panel = layout(fraction, fraction, compact: false)
                            let length = panel.vertical ? panel.frame.height : panel.frame.width
                            precondition(abs(length - panel.side * CGFloat(count)) < 0.001)
                            precondition(area.insetBy(dx: -0.01, dy: -0.01).contains(panel.frame))
                            for i in 0..<count {
                                let point = panel.togglingFold(at: i, expanding: false)
                                let folded = layout(point.x, point.y, compact: true)
                                let expectedX = panel.frame.minX + (panel.vertical ? 0 : CGFloat(i) * panel.side)
                                let expectedY = panel.frame.minY + (panel.vertical ? CGFloat(i) * panel.side : 0)
                                precondition(abs(folded.frame.minX - expectedX) < 0.001)
                                precondition(abs(folded.frame.minY - expectedY) < 0.001)
                                let back = folded.togglingFold(at: i, expanding: true)
                                let expanded = layout(back.x, back.y, compact: false)
                                precondition(abs(expanded.frame.minX - panel.frame.minX) < 0.001)
                                precondition(abs(expanded.frame.minY - panel.frame.minY) < 0.001)
                            }
                        }
                    }
                }
            }
        }
        print("Panel editor checks passed: 3840 order and visibility combinations, folding at every index and both axes")
    }
}
