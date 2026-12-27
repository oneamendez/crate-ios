// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Combine
import SwiftUI
import UIKit

@MainActor
struct PanelPasteButton: View {
    let side: CGFloat
    let display: ObjectIdentifier
    let deliver: (String) -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.isEnabled) private var enabled
    @State private var slot = PanelPasteState()
    @State private var cycle: UInt = 0

    private var ready: Bool {
        enabled && phase == .active && UIApplication.shared.applicationState == .active
            && UIApplication.shared.isProtectedDataAvailable
    }

    private static let lifecycle = Publishers.MergeMany([
        UIApplication.willResignActiveNotification,
        UIApplication.protectedDataWillBecomeUnavailableNotification,
        UIApplication.protectedDataDidBecomeAvailableNotification,
        UIApplication.didBecomeActiveNotification,
        UIPasteboard.changedNotification
    ].map { NotificationCenter.default.publisher(for: $0) })
    .receive(on: RunLoop.main)

    var body: some View {
        let revision = slot.revision
        let width = min(side, max(36, side * 0.9))
        let height = min(side, max(34, side * 0.82))
        ZStack {
            // Fixed underlay, independent of the lifetime of the system button.
            // Never put an overlay, gesture or transparent proxy over UIPasteControl.
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: min(17, side * 0.41), weight: .medium))
                .foregroundStyle(.white.opacity(0.78))
                .frame(width: width * 0.9, height: height * 0.9)
                .background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 9))
                .allowsHitTesting(false)
                .accessibilityLabel("Paste from iPad")
                .accessibilityValue("No text available")
                .accessibilityAddTraits(.isButton)
                .accessibilityHidden(slot.available)
                .disabled(true)

            if slot.available {
                NativePanelPaste { text in
                    guard ready, slot.accepts(revision, display: display) else { return }
                    deliver(text)
                }
                .id(revision)
                .frame(width: width, height: height)
            }
        }
        .frame(width: side, height: side)
        .onChange(of: phase) { _, _ in rearm() }
        .onChange(of: display) { _, _ in rearm() }
        .onChange(of: enabled) { _, _ in rearm() }
        .onReceive(Self.lifecycle) { _ in rearm() }
        .task(id: cycle) { await restore(cycle) }
        .onDisappear { slot.detach() }
    }

    private func rearm() {
        slot.detach()
        cycle &+= 1
    }

    private func restore(_ expected: UInt) async {
        // Activation and protected-data notifications can arrive in either
        // order. Wait for the scene to settle, retry once if metadata is late.
        for delay in [140, 540] {
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            guard !Task.isCancelled, cycle == expected else { return }
            slot.refresh(display: display, active: ready, hasText: UIPasteboard.general.hasStrings)
            if slot.available { return }
        }
    }
}

@MainActor
private struct NativePanelPaste: UIViewRepresentable {
    let deliver: (String) -> Void

    // UIKit's target is weak. SwiftUI keeps this coordinator alive for
    // exactly the lifetime of this revision of the system control.
    func makeCoordinator() -> Recipient { Recipient() }

    func makeUIView(context: Context) -> UIPasteControl {
        let config = UIPasteControl.Configuration()
        config.displayMode = .iconOnly
        config.baseBackgroundColor = UIColor(red: 0.06, green: 0.36, blue: 0.78, alpha: 1)
        config.baseForegroundColor = .white
        config.cornerStyle = .medium
        let control = UIPasteControl(configuration: config)
        control.accessibilityLabel = "Paste from iPad"
        context.coordinator.control = control
        control.target = context.coordinator
        return control
    }

    func updateUIView(_ control: UIPasteControl, context: Context) {
        control.accessibilityLabel = "Paste from iPad"
        context.coordinator.deliver = deliver
        if control.target == nil { control.target = context.coordinator }
    }

    static func dismantleUIView(_ control: UIPasteControl, coordinator: Recipient) {
        control.target = nil
        coordinator.control = nil
        coordinator.deliver = nil
    }

    @MainActor
    final class Recipient: NSObject, UIPasteConfigurationSupporting {
        var pasteConfiguration: UIPasteConfiguration? = UIPasteConfiguration(forAccepting: NSString.self)
        weak var control: UIPasteControl?
        var deliver: ((String) -> Void)?
        private var request: UInt = 0

        private var active: Bool {
            control?.window?.windowScene?.activationState == .foregroundActive
                && UIApplication.shared.applicationState == .active
                && UIApplication.shared.isProtectedDataAvailable
        }

        func paste(itemProviders: [NSItemProvider]) {
            guard active, let item = itemProviders.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return }
            request &+= 1
            let current = request
            item.loadObject(ofClass: NSString.self) { [weak self] value, _ in
                guard let text = value as? String else { return }
                Task { @MainActor in
                    guard let self, self.request == current, self.active else { return }
                    self.deliver?(text)
                }
            }
        }
    }
}
