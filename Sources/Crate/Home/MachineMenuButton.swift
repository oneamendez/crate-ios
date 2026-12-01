// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

/// The one control on a VM's screen in full screen: a round button in a
/// corner of `area` whose menu has what the bar has. A drag moves it to
/// another corner, out of the way of what the guest's desktop has there; the
/// corner it's left in is kept for every VM.
struct MachineMenuButton<Items: View>: View {
    /// Where it goes: the safe area, or the part of it above the fold.
    let area: CGRect
    @ViewBuilder let items: () -> Items

    @AppStorage(SettingsKey.menuCorner) private var corner = MenuCorner.bottomTrailing
    /// How far the finger has moved it. Back to nothing when the drag ends,
    /// or when the system cancels it (Control Center, a call), so it never
    /// stays stuck off its corner.
    @GestureState(resetTransaction: Transaction(animation: .snappy)) private var offset = CGSize.zero
    private var isDragging: Bool { offset != .zero }

    /// The button's size, and how far it keeps from the area's edges.
    private static var size: CGFloat { 44 }
    private static var margin: CGFloat { 12 }

    var body: some View {
        Menu {
            items()
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: Self.size, height: Self.size)
                .background {
                    Circle().fill(.black.opacity(0.35))
                }
                .glassCircle()
                .opacity(isDragging ? 1 : 0.75)
                .contentShape(Circle())
        }
        .accessibilityLabel("VM Menu")
        .highPriorityGesture(move)
        .position(place(corner))
        .offset(offset)
    }

    /// The centre of the button in `corner`.
    private func place(_ corner: MenuCorner) -> CGPoint {
        let inset = Self.margin + Self.size / 2
        return CGPoint(x: corner.isLeading ? area.minX + inset : area.maxX - inset,
                       y: corner.isTop ? area.minY + inset : area.maxY - inset)
    }

    /// Follows the finger, then settles in the corner nearest where a flick
    /// would have taken it: the corner and the offset's reset animate
    /// together, from under the finger to there.
    private var move: some Gesture {
        DragGesture(minimumDistance: 8)
            .updating($offset) { value, offset, _ in offset = value.translation }
            .onEnded { value in
                let from = place(corner)
                let to = CGPoint(x: from.x + value.predictedEndTranslation.width,
                                 y: from.y + value.predictedEndTranslation.height)
                let next = MenuCorner(isTop: to.y < area.midY, isLeading: to.x < area.midX)
                withAnimation(.snappy) { corner = next }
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

/// Where MachineMenuButton sits, kept in SettingsKey.menuCorner.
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
