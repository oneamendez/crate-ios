// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

struct FloatingKeyboardButton: View {
    @Binding var keyboard: Bool
    @AppStorage("crate.touch.keyboard.floating") private var visible = false
    @AppStorage("crate.touch.keyboard.x") private var x = KeyboardButtonLayout.defaultX
    @AppStorage("crate.touch.keyboard.y") private var y = KeyboardButtonLayout.defaultY
    @AppStorage("crate.touch.keyboard.size") private var size = KeyboardButtonLayout.defaultSize
    @AppStorage("crate.touch.keyboard.opacity") private var opacity = KeyboardButtonLayout.defaultOpacity
    @GestureState private var offset: CGSize? = nil

    var body: some View {
        if visible {
            GeometryReader { proxy in
                let insets = proxy.safeAreaInsets
                let area = CGRect(x: insets.leading, y: insets.top,
                                  width: max(0, proxy.size.width - insets.leading - insets.trailing),
                                  height: max(0, proxy.size.height - insets.top - insets.bottom))
                let layout = KeyboardButtonLayout(area: area, size: size)
                if layout.hitSize > 0 {
                    Image(systemName: keyboard ? "keyboard.chevron.compact.down" : "keyboard")
                        .font(.system(size: layout.diameter * 0.43, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: layout.diameter, height: layout.diameter)
                        .background(.black.opacity(0.65), in: Circle())
                        .overlay { Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1) }
                        .opacity(offset == nil ? min(1, max(0.25, opacity)) : 1)
                        .frame(width: layout.hitSize, height: layout.hitSize)
                        .contentShape(Circle())
                        .gesture(gesture(layout))
                        .accessibilityLabel(keyboard ? "Hide Keyboard" : "Show Keyboard")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { keyboard.toggle() }
                        .position(layout.center(x: x, y: y, by: offset ?? .zero))
                }
            }
        }
    }

    // One gesture wins. A drag returning to its origin never fires a tap,
    // and cancellation clears only the temporary translation.
    private func gesture(_ layout: KeyboardButtonLayout) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .updating($offset) { value, state, _ in state = value.translation }
            .onEnded { value in
                let next = layout.fractions(x: x, y: y, by: value.translation)
                x = next.x
                y = next.y
            }
            .exclusively(before: TapGesture().onEnded { keyboard.toggle() })
    }
}
