// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

enum PanelItem: String, CaseIterable, Identifiable {
    case touch, keyboard, paste, more, fold
    var id: String { rawValue }
}

/// Store ordering and visibility in one value. A hidden button keeps its slot
/// in the editor, but takes no space on the actual bar.
struct PanelConfiguration: Equatable {
    static let key = "crate.touch.panel.items"
    static let sizes = 36.0...64.0
    static let defaultSize = 44.0
    static let standard = PanelItem.allCases.map(\.rawValue).joined(separator: ",")
    private(set) var order: [PanelItem] = []
    private(set) var hidden: Set<PanelItem> = []

    init(_ raw: String = standard) {
        for token in raw.split(separator: ",") {
            let hide = token.first == "-"
            let name = String(hide ? token.dropFirst() : token)
            guard let item = PanelItem(rawValue: name), !order.contains(item) else { continue }
            order.append(item)
            if hide { hidden.insert(item) }
        }
        // Ignore obsolete keys and accept new buttons when upgrading.
        for item in PanelItem.allCases where !order.contains(item) { order.append(item) }
    }

    var encoded: String {
        order.map { (hidden.contains($0) ? "-" : "") + $0.rawValue }.joined(separator: ",")
    }

    var visible: [PanelItem] {
        let list = order.filter { !hidden.contains($0) }
        return list == [.fold] ? [] : list
    }

    func displayed(compact: Bool, foldSlot: Int? = nil) -> [PanelItem] {
        var items = visible
        guard let index = items.firstIndex(of: .fold) else { return items }
        if compact { return [.fold] }
        if let slot = foldSlot, items.indices.contains(slot), slot != index {
            items.remove(at: index)
            items.insert(.fold, at: slot)
        }
        return items
    }

    mutating func toggle(_ item: PanelItem) {
        if hidden.remove(item) == nil { hidden.insert(item) }
    }

    mutating func move(from offsets: IndexSet, to target: Int) {
        guard !offsets.isEmpty, (0...order.count).contains(target),
              offsets.allSatisfy({ order.indices.contains($0) }) else { return }
        let items = offsets.map { order[$0] }
        let index = target - offsets.filter { $0 < target }.count
        for offset in offsets.reversed() { order.remove(at: offset) }
        order.insert(contentsOf: items, at: index)
    }
}
