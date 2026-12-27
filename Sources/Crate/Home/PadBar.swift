// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import UIKit

/// Keep the final slot of an expanded drag so the other buttons stay under
/// the user's finger at release, even after dragging away from an edge.
struct PanelAnchor: DynamicProperty {
    @AppStorage("crate.touch.x") private(set) var x = 0.5
    @AppStorage("crate.touch.y") private(set) var y = 0.0
    @AppStorage("crate.touch.panel.dragSlot") private var slot = -1
    @AppStorage("crate.touch.panel.dragVertical") private var upright = false

    var pinned: (vertical: Bool, index: Int)? {
        slot >= 0 ? (upright, slot) : nil
    }

    func drop(_ layout: PadBarLayout, by translation: CGSize, compact: Bool) {
        let point = layout.fractions(by: translation)
        x = point.x
        y = point.y
        upright = layout.vertical
        slot = compact ? -1 : layout.foldSlot
    }

    func forgetSlot() { slot = -1 }

    func reset() {
        forgetSlot()
        x = 0.5
        y = 0
    }
}

@MainActor
struct PadBar: View {
    @Binding var keyboard: Bool
    @Binding var pad: Bool
    let bridge: DisplayBridge
    let paste: GuestPaste
    let editPanel: () -> Void
    @AppStorage(PanelConfiguration.key) private var saved = PanelConfiguration.standard
    @AppStorage("crate.touch.panel.size") private var size = PanelConfiguration.defaultSize
    @AppStorage("crate.touch.panel.glass") private var glass = false
    @AppStorage("crate.touch.opacity") private var opacity = 0.4
    @AppStorage("crate.touch.compact") private var compact = false
    @AppStorage("crate.touch.vertical") private var vertical = false
    private var anchor = PanelAnchor()
    @GestureState private var delta: CGSize? = nil
    @State private var lastDrop = -Double.infinity

    var body: some View {
        GeometryReader { proxy in
            let edges = proxy.safeAreaInsets
            let area = CGRect(x: edges.leading + 5, y: edges.top + 5,
                              width: max(0, proxy.size.width - edges.leading - edges.trailing - 10),
                              height: max(0, proxy.size.height - edges.top - edges.bottom - 10))
            let config = PanelConfiguration(saved)
            let items = config.visible
            let folded = compact && items.contains(.fold)
            let layout = PadBarLayout(area: area, vertical: vertical, compact: folded,
                                      x: anchor.x, y: anchor.y, delta: delta ?? .zero,
                                      buttons: items.count, size: size, foldIndex: items.firstIndex(of: .fold),
                                      pinned: anchor.pinned)
            if layout.side > 0 && !items.isEmpty {
                let frame = layout.frame
                ZStack(alignment: .topLeading) {
                    // Cancel presses in native controls while the enclosing surface moves.
                    ZStack {
                        controls(layout, config: config).disabled(delta != nil)
                    }
                    .frame(width: frame.width, height: frame.height)
                    .background {
                        PanelBackdrop(glass: glass, opacity: delta == nil ? opacity : max(0.55, opacity))
                    }
                    .contentShape(Rectangle())
                    .highPriorityGesture(move(layout))
                    .position(x: frame.midX, y: frame.midY)
                    if !paste.notice.isEmpty && delta == nil {
                        feedback(area: area, frame: frame)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                .foregroundStyle(.white)
                .buttonStyle(.plain)
            } else if !paste.notice.isEmpty {
                PasteStatus(paste: paste)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
            }
        }
        .onDisappear { paste.cancelPaste() }
    }

    private func feedback(area: CGRect, frame: CGRect) -> some View {
        let below = area.maxY - frame.maxY
        let above = frame.minY - area.minY
        let beside = max(above, below) < 60
        let right = area.maxX - frame.maxX
        let left = frame.minX - area.minX
        let width = min(300, max(1, beside ? max(left, right) - 6 : area.width))
        let cx = beside
            ? (right >= left ? frame.maxX + width / 2 + 5 : frame.minX - width / 2 - 5)
            : min(area.maxX - width / 2, max(area.minX + width / 2, frame.midX))
        let cy = beside ? frame.midY : (below >= above ? frame.maxY + 30 : frame.minY - 30)
        return PasteStatus(paste: paste, width: width)
            .position(x: cx, y: cy)
    }

    private func move(_ layout: PadBarLayout) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .updating($delta) { value, offset, _ in offset = value.translation }
            .onEnded { value in
                lastDrop = ProcessInfo.processInfo.systemUptime
                anchor.drop(layout, by: value.translation, compact: compact)
            }
    }

    private var acceptsTap: Bool {
        delta == nil && ProcessInfo.processInfo.systemUptime - lastDrop > 0.12
    }

    private func controls(_ layout: PadBarLayout, config: PanelConfiguration) -> some View {
        let stack = layout.vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return stack {
            ForEach(config.displayed(compact: compact, foldSlot: layout.foldSlot)) { item in
                control(item, layout: layout)
                    .frame(width: layout.side, height: layout.side)
            }
        }
        .font(.system(size: layout.side * 0.4, weight: .medium))
    }

    @ViewBuilder
    private func control(_ item: PanelItem, layout: PadBarLayout) -> some View {
        let side = layout.side
        switch item {
        case .touch:
            Button { if acceptsTap { pad.toggle() } } label: {
                Image(systemName: pad ? "hand.draw.fill" : "hand.tap")
                    .foregroundStyle(pad ? Color.cyan : Color.white)
                    .frame(width: side, height: side)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Trackpad Mode")
            .accessibilityValue(pad ? "On" : "Off")
        case .keyboard:
            Button { if acceptsTap { keyboard.toggle() } } label: {
                Image(systemName: keyboard ? "keyboard.chevron.compact.down" : "keyboard")
                    .frame(width: side, height: side)
                    .contentShape(Rectangle())
            }.accessibilityLabel("Keyboard")
        case .paste:
            if paste.typing != nil {
                Button { if acceptsTap { paste.cancelPaste() } } label: {
                    Image(systemName: "stop.circle.fill").foregroundStyle(.orange)
                        .frame(width: side, height: side)
                        .contentShape(Rectangle())
                }.accessibilityLabel("Stop Typing")
            } else {
                PanelPasteButton(side: side, display: ObjectIdentifier(bridge)) { text in
                    if acceptsTap { paste.typeLine(text, on: bridge) }
                }
            }
        case .more:
            more(side)
        case .fold:
            disclosure(layout)
        }
    }

    private func disclosure(_ layout: PadBarLayout) -> some View {
        Button {
            guard acceptsTap else { return }
            compact.toggle()
        } label: {
            Image(systemName: layout.chevron)
                .frame(width: layout.side, height: layout.side)
                .contentShape(Rectangle())
        }.accessibilityLabel(compact ? "Expand Panel" : "Collapse Panel")
    }

    private func more(_ side: CGFloat) -> some View {
        Menu {
            Section("Guest Clipboard") {
                Button("Paste · Ctrl+V") { paste.shortcut(47, on: bridge) }
                Button("Paste in Terminal · Ctrl+Shift+V") { paste.shortcut(47, shift: true, on: bridge) }
                Button("Copy · Ctrl+C") { paste.shortcut(46, on: bridge) }
                Button("Copy in Terminal · Ctrl+Shift+C") { paste.shortcut(46, shift: true, on: bridge) }
            }.disabled(paste.typing != nil)
            Divider()
            Button("Panel Settings", systemImage: "slider.horizontal.3", action: editPanel)
            Toggle("Vertical Panel", isOn: $vertical)
            Button("Move Panel Back to Top") { anchor.reset() }
        } label: {
            Image(systemName: "ellipsis.circle")
                .foregroundStyle(.white)
                .frame(width: side, height: side)
        }.accessibilityLabel("Guest Clipboard and Panel")
    }
}

/// Keyboard paste can be enabled independently of the floating panel.
struct PasteStatus: View {
    let paste: GuestPaste
    var width: CGFloat = 300

    var body: some View {
        Button {
            if paste.typing != nil { paste.cancelPaste() } else { paste.notice = "" }
        } label: {
            HStack(spacing: 5) {
                if paste.typing != nil {
                    Image(systemName: "stop.circle.fill").foregroundStyle(.orange)
                }
                Text(paste.notice).lineLimit(2).minimumScaleFactor(0.75)
            }
            .font(.caption.monospacedDigit())
            .padding(8).frame(maxWidth: width)
            .background(.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 9))
        }
        .accessibilityLabel(paste.typing != nil ? "Stop Typing" : paste.notice)
        .foregroundStyle(.white)
        .buttonStyle(.plain)
    }
}
