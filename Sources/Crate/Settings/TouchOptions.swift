// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI

struct TouchOptions: View {
    @AppStorage("crate.touch.panel.enabled") private var panelEnabled = false
    @AppStorage("crate.localTrackpad") private var localPad = false
    @AppStorage(PadHold.enabledKey) private var holdEnabled = false
    @AppStorage(PadHold.delayKey) private var holdDelay = PadHold.defaultDelay
    @AppStorage("crate.touch.speed.drag") private var drag = 2.0
    @AppStorage("crate.touch.threshold") private var threshold = 2.0
    @AppStorage("crate.touch.speed.cursor") private var cursor = 1.0
    @AppStorage(PadTuning.accelerationKey) private var accelerationEnabled = PadTuning.defaultAcceleration
    @AppStorage("crate.touch.speed.scroll") private var scroll = 1.0
    @AppStorage("crate.touch.vertical") private var vertical = false
    @AppStorage("crate.touch.opacity") private var opacity = 0.4

    @AppStorage(PanelConfiguration.key) private var panelOrder = PanelConfiguration.standard
    @AppStorage("crate.touch.panel.size") private var panelSize = PanelConfiguration.defaultSize
    @AppStorage("crate.touch.panel.glass") private var glass = false
    @AppStorage("crate.touch.compact") private var compact = false
    private var panelAnchor = PanelAnchor()
    @AppStorage("crate.touch.menu.x") private var menuX = -1.0
    @AppStorage("crate.touch.menu.y") private var menuY = -1.0
    @AppStorage(SettingsKey.menuCorner) private var corner = MenuCorner.bottomTrailing
    @AppStorage("crate.touch.keyboard.floating") private var showFloating = false
    @AppStorage("crate.touch.keyboard.paste") private var pasteKey = false
    @AppStorage("crate.touch.keyboard.x") private var buttonX = KeyboardButtonLayout.defaultX
    @AppStorage("crate.touch.keyboard.y") private var buttonY = KeyboardButtonLayout.defaultY
    @AppStorage("crate.touch.keyboard.size") private var buttonSize = KeyboardButtonLayout.defaultSize
    @AppStorage("crate.touch.keyboard.opacity") private var buttonOpacity = KeyboardButtonLayout.defaultOpacity

    var body: some View {
        Form {
            Section {
                Toggle("Trackpad Mode", isOn: $localPad)
                Toggle("Floating Panel", isOn: $panelEnabled)
                NavigationLink { PanelSettings() } label: {
                    Label("Panel Settings", systemImage: "slider.horizontal.3")
                }
                Button("Move the “…” Button to the Bottom Right", action: resetMenu)
            } footer: {
                Text("Drag the Crate menu button “…” anywhere on the screen, independently of the panel.")
            }

            keyboardSection
            holdSection

            Section {
                speed("Drag Speed", value: $drag, maximum: 4)
                VStack(alignment: .leading) {
                    LabeledContent("Drag Threshold", value: "\(Int(threshold)) pt")
                    Slider(value: $threshold, in: 1...8, step: 1)
                        .accessibilityLabel("Drag Threshold")
                        .accessibilityValue("\(Int(threshold)) pt")
                }
            } header: {
                Label("Three-Finger Drag", systemImage: "hand.draw")
            } footer: {
                Text("In trackpad mode, drag with three fingers to select text or move a window. Lower the threshold to start dragging with less finger movement.")
            }

            Section {
                speed("Pointer Speed", value: $cursor, maximum: 3)
                Toggle("Pointer Acceleration", isOn: $accelerationEnabled)
                    .accessibilityIdentifier(PadTuning.accelerationKey)
                speed("Two-Finger Scrolling", value: $scroll, maximum: 3)
            } header: {
                Label("Motion", systemImage: "cursorarrow")
            } footer: {
                Text("In local trackpad mode, turn on acceleration to move the pointer farther with faster swipes. Leave it off for consistent travel at any speed. Scrolling and three-finger drag have separate settings.")
            }

            Button("Reset Touch Controls") {
                localPad = false
                panelEnabled = false
                holdEnabled = false
                holdDelay = PadHold.defaultDelay
                drag = 2
                threshold = 2
                cursor = 1
                accelerationEnabled = PadTuning.defaultAcceleration
                scroll = 1
                panelOrder = PanelConfiguration.standard
                panelSize = PanelConfiguration.defaultSize
                panelAnchor.reset()
                compact = false
                glass = false
                resetMenu()
                opacity = 0.4
                vertical = false
                showFloating = false
                pasteKey = false
                buttonSize = KeyboardButtonLayout.defaultSize
                buttonOpacity = KeyboardButtonLayout.defaultOpacity
                resetButtonPosition()
            }
        }
        .navigationTitle("Touch Controls")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func resetMenu() {
        corner = .bottomTrailing
        menuX = -1
        menuY = -1
    }

    private func resetButtonPosition() {
        buttonX = KeyboardButtonLayout.defaultX
        buttonY = KeyboardButtonLayout.defaultY
    }

    private var holdSection: some View {
        Section {
            Toggle("Hold Left Button", isOn: $holdEnabled)
            if holdEnabled {
                VStack(alignment: .leading) {
                    let value = "\(Int(holdDelay)) ms"
                    LabeledContent("Hold Delay", value: value)
                    Slider(value: $holdDelay, in: PadHold.delays, step: PadHold.step)
                        .accessibilityLabel("Hold Delay")
                        .accessibilityValue(value)
                }
            }
        } header: {
            Label("One Finger", systemImage: "hand.tap")
        } footer: {
            Text("In local trackpad mode, hold one finger still to press the left mouse button at the pointer. Move to drag and lift to release.")
        }
    }

    private var keyboardSection: some View {
        Section {
            Toggle("Show Paste from iPad Above Keyboard", isOn: $pasteKey)
            Toggle("Floating Keyboard Button", isOn: $showFloating)
            if showFloating {
                VStack(alignment: .leading) {
                    LabeledContent("Button Size", value: "\(Int(buttonSize)) pt")
                    Slider(value: $buttonSize, in: KeyboardButtonLayout.sizes, step: 4)
                        .accessibilityLabel("Keyboard Button Size")
                        .accessibilityValue("\(Int(buttonSize)) pt")
                }
                VStack(alignment: .leading) {
                    let amount = (1 - buttonOpacity).formatted(.percent.precision(.fractionLength(0)))
                    LabeledContent("Button Transparency", value: amount)
                    Slider(value: Binding(get: { 1 - buttonOpacity }, set: { buttonOpacity = 1 - $0 }),
                           in: 0...0.75, step: 0.05)
                        .accessibilityLabel("Keyboard Button Transparency")
                        .accessibilityValue(amount)
                }
                Button("Reset Button Position", action: resetButtonPosition)
            }
        } header: {
            Label("Keyboard", systemImage: "keyboard")
        } footer: {
            Text("Drag the floating button to move it. You can show or hide the keyboard button on the panel separately.")
        }
    }

    private func speed(_ name: String, value: Binding<Double>, maximum: Double) -> some View {
        let amount = value.wrappedValue.formatted(.number.precision(.fractionLength(1))) + "×"
        return VStack(alignment: .leading) {
            LabeledContent(name, value: amount)
            Slider(value: value, in: 0.5...maximum, step: 0.1)
                .accessibilityLabel(name)
                .accessibilityValue(amount)
        }
    }
}
