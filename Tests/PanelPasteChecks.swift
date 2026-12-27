// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.


@main
struct PanelPasteChecks {
    final class Display {}

    static func main() {
        let first = Display(), second = Display()
        let old = ObjectIdentifier(first), new = ObjectIdentifier(second)
        var slot = PanelPasteState()
        precondition(!slot.available)
        func forbidden() -> Bool { fatalError("Queried metadata while inactive") }
        slot.refresh(display: old, active: false, hasText: forbidden())

        // A lock with an outstanding item-provider callback. Scene activation,
        // protected-data availability and clipboard metadata can settle apart.
        slot.refresh(display: old, active: true, hasText: true)
        let beforeLock = slot.revision
        slot.detach()
        slot.refresh(display: old, active: false, hasText: forbidden())
        slot.refresh(display: old, active: true, hasText: false)
        precondition(!slot.available)
        slot.refresh(display: old, active: true, hasText: true)
        precondition(slot.available && !slot.accepts(beforeLock, display: old))
        precondition(slot.accepts(slot.revision, display: old))
        let beforeDrag = slot.revision
        slot.detach()
        slot.refresh(display: old, active: false, hasText: forbidden())
        slot.refresh(display: old, active: true, hasText: true)
        precondition(!slot.accepts(beforeDrag, display: old))

        for _ in 0..<4 {
            // Empty and image-only data both report no string representation.
            for hasString in [false, false, true] {
                slot.refresh(display: old, active: true, hasText: hasString)
                precondition(slot.available == hasString)
                precondition(slot.accepts(slot.revision, display: old) == hasString)
            }
            let past = slot.revision
            slot.refresh(display: old, active: false, hasText: forbidden())
            precondition(!slot.available && !slot.accepts(past, display: old))
            slot.refresh(display: old, active: true, hasText: true)
            precondition(!slot.accepts(past, display: old) && slot.available)
            let pending = slot.revision
            slot.detach() // collapse, or guest reboot with the same bridge
            slot.refresh(display: old, active: true, hasText: true)
            precondition(!slot.accepts(pending, display: old))
            let beforeReplacement = slot.revision
            slot.refresh(display: new, active: true, hasText: true)
            precondition(!slot.accepts(beforeReplacement, display: old))
            precondition(!slot.accepts(slot.revision, display: old))
            precondition(slot.accepts(slot.revision, display: new))
            slot.refresh(display: new, active: true, hasText: false)
            precondition(!slot.available)
        }
        // The keyboard may reattach to exactly the same owner after hiding,
        // toggling its paste key, or switching between the two key rows.
        for _ in 0..<20 {
            slot.refresh(display: old, active: true, hasText: true)
            let pending = slot.revision
            slot.detach()
            precondition(!slot.accepts(pending, display: old))
            slot.refresh(display: old, active: true, hasText: true)
            precondition(!slot.accepts(pending, display: old))
            precondition(slot.accepts(slot.revision, display: old))
            precondition(!slot.accepts(slot.revision, display: new))
        }
        // Attaching the row, becoming first responder and finishing the
        // keyboard animation may all report the same ready clipboard.
        let displayed = slot.revision
        for _ in 0..<20 {
            slot.refresh(display: old, active: true, hasText: true)
            precondition(slot.accepts(displayed, display: old))
        }
        slot.detach() // replacing text must also invalidate the old request
        slot.refresh(display: old, active: true, hasText: true)
        precondition(!slot.accepts(displayed, display: old))
        slot.refresh(display: old, active: false, hasText: forbidden())
        precondition(!slot.available)
        withExtendedLifetime((first, second)) {}
        print("Panel paste state checks passed")
    }
}
