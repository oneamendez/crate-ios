// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

extension PanelItem {
    var title: String {
        switch self {
        case .touch: "Trackpad Mode"
        case .keyboard: "Keyboard"
        case .paste: "Paste from iPad"
        case .more: "Panel Menu"
        case .fold: "Collapse and Expand"
        }
    }

    var symbol: String {
        switch self {
        case .touch: "hand.draw.fill"
        case .keyboard: "keyboard"
        case .paste: "doc.on.clipboard"
        case .more: "ellipsis.circle"
        case .fold: "chevron.down"
        }
    }
}

/// Keep the material behind all controls, including the native paste button.
struct PanelBackdrop: View {
    let glass: Bool
    let opacity: Double

    var body: some View {
        if #available(iOS 26.0, *), glass {
            Capsule()
                .fill(Color.clear)
                .glassEffect(.regular.tint(Color.black.opacity(opacity)), in: Capsule())
        } else {
            Capsule().fill(.black.opacity(opacity))
        }
    }
}

struct PanelSettings: View {
    @AppStorage(PanelConfiguration.key) private var saved = PanelConfiguration.standard
    @AppStorage("crate.touch.panel.size") private var size = PanelConfiguration.defaultSize
    @AppStorage("crate.touch.panel.glass") private var glass = false
    @AppStorage("crate.touch.vertical") private var vertical = false
    @AppStorage("crate.touch.opacity") private var opacity = 0.4
    @AppStorage("crate.touch.compact") private var compact = false
    private var anchor = PanelAnchor()

    private var config: PanelConfiguration { PanelConfiguration(saved) }

    var body: some View {
        List {
            Section {
                preview
                Picker("Panel Orientation", selection: $vertical) {
                    Text("Horizontal").tag(false)
                    Text("Vertical").tag(true)
                }
                .pickerStyle(.segmented)
            }
            Section {
                ForEach(config.order) { item in
                    row(item)
                }
                .onMove { offsets, target in
                    var next = config
                    next.move(from: offsets, to: target)
                    anchor.forgetSlot()
                    saved = next.encoded
                    compact = false
                }
            } header: {
                Text("Order and Visibility")
            } footer: {
                Text("Drag the handle on the right to move a row. Tap the eye to hide or show a button. At the screen edge, the other buttons expand around the arrow so it stays in place.")
            }
            Section {
                if #available(iOS 26.0, *) {
                    Toggle("Liquid Glass", isOn: $glass)
                }
                VStack(alignment: .leading) {
                    LabeledContent("Button Size", value: "\(Int(size)) pt")
                    Slider(value: $size, in: PanelConfiguration.sizes, step: 2)
                        .accessibilityLabel("Panel Button Size")
                        .accessibilityValue("\(Int(size)) pt")
                }
                VStack(alignment: .leading) {
                    let amount = (1 - opacity).formatted(.percent.precision(.fractionLength(0)))
                    LabeledContent(glass ? "Tint Transparency" : "Background Transparency", value: amount)
                    Slider(value: Binding(get: { 1 - opacity }, set: { opacity = 1 - $0 }),
                           in: 0...0.85, step: 0.05)
                        .accessibilityLabel("Panel Transparency")
                        .accessibilityValue(amount)
                }
            } header: {
                Text("Appearance")
            } footer: {
                Text("Drag any button to move the panel. Its position and settings are saved automatically.")
            }
            Section {
                Button("Move Panel to Top") { anchor.reset(); compact = false }
                Button("Reset Panel Settings") {
                    saved = PanelConfiguration.standard
                    size = PanelConfiguration.defaultSize
                    glass = false
                    opacity = 0.4
                    vertical = false
                    compact = false
                    anchor.reset()
                }
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Panel Settings")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ item: PanelItem) -> some View {
        let hidden = config.hidden.contains(item)
        return HStack(spacing: 12) {
            Image(systemName: item.symbol)
                .frame(width: 26)
                .foregroundStyle(hidden ? Color.secondary : Color.accentColor)
                .accessibilityHidden(true)
            Text(item.title).foregroundStyle(hidden ? Color.secondary : Color.primary)
            Spacer()
            Button {
                var next = config
                next.toggle(item)
                anchor.forgetSlot()
                saved = next.encoded
                compact = false
            } label: {
                Image(systemName: hidden ? "eye.slash" : "eye")
                    .foregroundStyle(hidden ? Color.secondary : Color.accentColor)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel((hidden ? "Show " : "Hide ") + item.title)
        }
    }

    @ViewBuilder
    private var preview: some View {
        let items = config.visible
        if items.isEmpty {
            Label("The panel is hidden. Show at least one button to bring it back.", systemImage: "eye.slash")
                .font(.subheadline)
        } else {
            let stack = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
            let side = CGFloat(size)
            let height = (vertical ? side * CGFloat(items.count) : side) + 32
            ZStack {
                LinearGradient(colors: [Color(red: 0.12, green: 0.09, blue: 0.22),
                    Color(red: 0.46, green: 0.15, blue: 0.47), Color(red: 0.88, green: 0.25, blue: 0.37)],
                    startPoint: .topLeading, endPoint: .bottomTrailing)
                GeometryReader { proxy in
                    let count = CGFloat(vertical ? 1 : items.count)
                    let unit = min(side, max(1, proxy.size.width - 16) / count)
                    let last = (items.firstIndex(of: .fold) ?? 0) >= items.count / 2
                    let arrow = vertical ? (last ? "chevron.down" : "chevron.up")
                                         : (last ? "chevron.right" : "chevron.left")
                    stack {
                        ForEach(items) { item in
                            Image(systemName: item == .fold ? arrow : item.symbol)
                                .font(.system(size: unit * 0.4, weight: .medium))
                                .foregroundStyle(item == .touch ? Color.cyan : Color.white)
                                .frame(width: unit, height: unit)
                        }
                    }
                    .background { PanelBackdrop(glass: glass, opacity: opacity) }
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }
            }
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(items.map(\.title).joined(separator: ", "))
            .listRowInsets(EdgeInsets())
        }
    }
}
