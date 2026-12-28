// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.


/// Retain only availability and a presentation token, never the clipboard.
struct PanelPasteState {
    private(set) var revision: UInt = 0
    private var display: ObjectIdentifier?
    var available: Bool { display != nil }

    mutating func detach() {
        revision &+= 1
        display = nil
    }

    mutating func refresh(display: ObjectIdentifier, active: Bool, hasText: @autoclosure () -> Bool) {
        // Repeated presentation callbacks for the same owner must not
        // replace a working control. Clipboard changes explicitly detach.
        let next = active && hasText() ? display : nil
        guard next != self.display else { return }
        revision &+= 1
        self.display = next
    }

    func accepts(_ revision: UInt, display: ObjectIdentifier) -> Bool {
        self.revision == revision && self.display == display
    }
}
