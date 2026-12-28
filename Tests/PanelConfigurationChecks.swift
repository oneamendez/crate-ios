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
                for slot in visible.indices {
                    let rendered = layout.displayed(compact: false, foldSlot: slot)
                    if visible.contains(.fold) {
                        precondition(rendered[slot] == .fold)
                        precondition(rendered.filter { $0 != .fold } == visible.filter { $0 != .fold })
                    } else {
                        precondition(rendered == visible)
                    }
                    precondition(layout.visible == visible)
                }
                for item in layout.hidden { layout.toggle(item) }
                precondition(layout.visible == order)
                cases += 1
            }
        }
        test([], rest: defaults)
        precondition(cases == 3840)
        // Compare the actual rendered arrow, including nonstandard order,
        // to the same point in the other three presentation states.
        var positions = 0
        let fractions = [0.0, 0.005, 0.12, 0.4, 0.5, 0.76, 0.995, 1.0]
        for area in [CGRect(x: 8, y: 29, width: 1200, height: 900),
                     CGRect(x: 5, y: 5, width: 1382, height: 958),
                     CGRect(x: 5, y: 5, width: 1382, height: 460),
                     CGRect(x: 1, y: 3, width: 150, height: 285),
                     CGRect(x: 3, y: 7, width: 220, height: 350),
                     CGRect(x: 8, y: 6, width: 241.5, height: 222.5),
                     CGRect(x: 1, y: 6, width: 80, height: 100)] {
            for count in 2...5 {
                for index in 0..<count {
                    var config = PanelConfiguration()
                    for item in defaults.dropLast().dropFirst(count - 1) { config.toggle(item) }
                    config.move(from: IndexSet(integer: 4), to: index)
                    precondition(config.visible.firstIndex(of: .fold) == index && config.visible.count == count)
                    for size in [36.0, 44.0, 64.0] {
                        for x in fractions {
                            for y in fractions {
                                check(config, in: area, size: size, x: x, y: y)
                                positions += 1
                            }
                        }
                    }
                }
            }
        }
        print("Panel editor checks passed: \(cases) orders and visibility masks, \(positions) fold/orientation sequences")
    }

    private static func check(_ config: PanelConfiguration, in area: CGRect, size: Double, x: Double, y: Double) {
        let items = config.visible
        let preferred = items.firstIndex(of: .fold)!
        var anchor: CGPoint?
        for (vertical, compact) in [(false, true), (false, false), (true, false),
                                    (true, true), (false, true)] {
            let layout = PadBarLayout(area: area, vertical: vertical, compact: compact,
                                      x: x, y: y, delta: .zero, buttons: items.count,
                                      size: size, foldIndex: preferred)
            let rendered = config.displayed(compact: compact, foldSlot: layout.foldSlot)
            let index = rendered.firstIndex(of: .fold)!
            let length = layout.vertical ? layout.frame.height : layout.frame.width
            precondition(abs(length - layout.side * CGFloat(rendered.count)) < 0.001)
            precondition(area.insetBy(dx: -0.01, dy: -0.01).contains(layout.frame))
            let shift = CGFloat(index) * layout.side
            let point = CGPoint(x: layout.frame.minX + layout.side / 2 + (layout.vertical ? 0 : shift),
                                y: layout.frame.minY + layout.side / 2 + (layout.vertical ? shift : 0))
            if let anchor {
                precondition(abs(point.x - anchor.x) < 0.001 && abs(point.y - anchor.y) < 0.001)
            } else {
                anchor = point
            }
            if !compact {
                let distance = layout.vertical ? point.y - area.minY : point.x - area.minX
                let span = layout.vertical ? area.height : area.width
                if distance >= (CGFloat(preferred) + 0.5) * layout.side &&
                    span - distance >= (CGFloat(items.count - preferred) - 0.5) * layout.side {
                    precondition(index == preferred)
                }
            }
        }
    }
}
