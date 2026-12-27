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
        // A single visible control per slot. Never crossfade or put a second
        // glyph underneath the system paste button.
        ZStack {
            if slot.available {
                NativePanelPaste { text in
                    guard ready, slot.accepts(revision, display: display) else { return }
                    deliver(text)
                }
                .id(revision)
                .frame(width: width, height: height)
                .transition(.identity)
            } else {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: min(17, side * 0.41), weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(width: width, height: height)
                    .allowsHitTesting(false)
                    .accessibilityLabel("Paste from iPad")
                    .accessibilityValue("No text available")
                    .accessibilityAddTraits(.isButton)
                    .disabled(true)
                    .transition(.identity)
            }
        }
        .transaction { $0.animation = nil }
        .frame(width: side, height: side)
        .onChange(of: phase) { _, _ in rearm() }
        .onChange(of: display) { _, _ in rearm() }
        .onChange(of: enabled) { _, _ in rearm() }
        .onReceive(Self.lifecycle) { note in
            switch note.name {
            case UIApplication.willResignActiveNotification, UIApplication.protectedDataWillBecomeUnavailableNotification:
                slot.detach()
            case UIPasteboard.changedNotification:
                slot.detach()
                rearm()
            default:
                rearm()
            }
        }
        .onAppear { rearm() }
        .task(id: cycle) { await restore(cycle) }
        .onDisappear { slot.detach() }
    }

    private func rearm() {
        slot.refresh(display: display, active: ready, hasText: UIPasteboard.general.hasStrings)
        cycle &+= 1
    }

    private func restore(_ expected: UInt) async {
        // Retry only when the clipboard was not ready at presentation.
        guard ready, !slot.available else { return }
        for delay in [140, 540] {
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            guard !Task.isCancelled, cycle == expected, ready, !slot.available else { return }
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
        config.baseBackgroundColor = .clear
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
