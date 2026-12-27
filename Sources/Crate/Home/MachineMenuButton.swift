// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// A freely movable native menu, shared by every VM.
struct MachineMenuButton<Items: View>: View {
    /// The safe area, or the portion above a display fold.
    let area: CGRect
    @ViewBuilder let items: () -> Items

    @AppStorage(SettingsKey.menuCorner) private var corner = MenuCorner.bottomTrailing
    @AppStorage("crate.touch.menu.x") private var x = -1.0
    @AppStorage("crate.touch.menu.y") private var y = -1.0
    @GestureState private var offset: CGSize? = nil

    var body: some View {
        let layout = MenuPosition(area: area, x: x, y: y, leading: corner.isLeading, top: corner.isTop)
        if layout.side > 0 {
            // Keep the gesture enabled on the parent while cancelling the menu press.
            ZStack {
                Menu {
                    items()
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: min(18, layout.side * 0.41), weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: layout.side, height: layout.side)
                        .background { Circle().fill(.black.opacity(0.35)) }
                        .glassCircle()
                        .opacity(offset == nil ? 0.75 : 1)
                        .contentShape(Circle())
                }
                .accessibilityLabel("VM Menu")
                .disabled(offset != nil)
            }
            .contentShape(Circle())
            .highPriorityGesture(move(layout))
            .position(layout.center(by: offset ?? .zero))
        }
    }

    private func move(_ layout: MenuPosition) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .updating($offset) { value, state, _ in state = value.translation }
            .onEnded { value in
                let drop = layout.fractions(by: value.translation)
                x = drop.x
                y = drop.y
            }
    }
}

private extension View {
    /// Liquid Glass where there is some; a material before iOS 26.
    @ViewBuilder
    func glassCircle() -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.interactive(), in: Circle())
        } else {
            background(.ultraThinMaterial, in: Circle())
        }
    }
}

/// Legacy position used until the first drag or after resetting the saved position.
enum MenuCorner: String {
    case topLeading
    case topTrailing
    case bottomLeading
    case bottomTrailing

    var isTop: Bool { self == .topLeading || self == .topTrailing }
    var isLeading: Bool { self == .topLeading || self == .bottomLeading }

    init(isTop: Bool, isLeading: Bool) {
        switch (isTop, isLeading) {
        case (true, true): self = .topLeading
        case (true, false): self = .topTrailing
        case (false, true): self = .bottomLeading
        case (false, false): self = .bottomTrailing
        }
    }
}
