// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import UIKit

/// The JIT badge's spinner and name in the system's loading box (a rounded
/// square in the middle, as iOS shows a wait), over everything, while the
/// debugger authorizes
/// crate's code region (JITSession.authorizing). The debugger pauses crate
/// for a second or two then, screen included: this says why nothing moves,
/// and takes the taps and scrolls made meanwhile, which iOS hands over as
/// crate resumes, so they don't land on what was under the finger.
///
/// It's in a window of its own above the app's (JITClaimOverlayHost), so it
/// covers whatever is showing: the tabs, a VM's screen, a sheet.
struct JITClaimOverlay: View {
    @Environment(JITSession.self) private var jit
    @ScaledMetric(relativeTo: .title2) private var side = 128
    @ScaledMetric(relativeTo: .title2) private var dotSize = 14

    var body: some View {
        ZStack {
            Color.black.opacity(0.25)
                .ignoresSafeArea()
            VStack(spacing: 14) {
                Group {
                    if case .done(let succeeded) = jit.authorizing {
                        Circle()
                            .fill(succeeded ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
                            .frame(width: dotSize, height: dotSize)
                    } else {
                        ProgressView()
                            .controlSize(.large)
                    }
                }
                // The spinner's height, so the label doesn't move as it goes.
                .frame(height: 36)
                Text("JIT")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            .frame(minWidth: side, minHeight: side)
            .padding(8)
            .boxBackground()
        }
        // Every touch, so nothing reaches the app underneath.
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isModal)
    }
}

extension JITClaimOverlay {
    private var label: String {
        switch jit.authorizing {
        case .done(succeeded: true): "JIT is on"
        case .done(succeeded: false): "JIT is off"
        default: "Turning JIT on"
        }
    }
}

private extension View {
    /// The loading box: a material rounded square, as the system's.
    func boxBackground() -> some View {
        background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: .black.opacity(0.15), radius: 20, y: 4)
    }
}

/// Puts JITClaimOverlay in a window above the app's, shown only while there's
/// something to show: hidden, a window takes no touches.
struct JITClaimOverlayHost: UIViewRepresentable {
    let jit: JITSession

    func makeUIView(context: Context) -> HostView {
        HostView(jit: jit)
    }

    func updateUIView(_ view: HostView, context: Context) {}

    final class HostView: UIView {
        private let jit: JITSession
        private var overlay: UIWindow?
        /// Bumped each time it shows, so a fade that ends after it showed
        /// again doesn't hide it.
        private var showings = 0

        init(jit: JITSession) {
            self.jit = jit
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard overlay == nil, let scene = window?.windowScene else { return }
            let overlay = OverlayWindow(windowScene: scene)
            overlay.windowLevel = .alert + 1
            overlay.backgroundColor = .clear
            let host = OverlayController(rootView: AnyView(JITClaimOverlay().environment(jit)))
            host.below = window
            host.view.backgroundColor = .clear
            overlay.rootViewController = host
            overlay.isHidden = true
            self.overlay = overlay
            follow()
        }

        /// Shows or hides the window as `jit.authorizing` changes.
        private func follow() {
            let authorizing = withObservationTracking {
                jit.authorizing
            } onChange: { [weak self] in
                Task { @MainActor in self?.follow() }
            }
            let showing = authorizing != nil
            guard let overlay, let content = overlay.rootViewController else { return }
            // The screen below may have changed meanwhile (a VM starting
            // full screen once JIT is on), and the status bar is this
            // window's while it shows.
            content.setNeedsStatusBarAppearanceUpdate()
            if showing, overlay.isHidden || content.view.alpha < 1 {
                let appearing = overlay.isHidden
                // Also back from a fade that hadn't finished: that fade's end
                // then leaves it.
                showings += 1
                content.view.alpha = 1
                // Shown at once, not faded in: the pause may come before a
                // fade would finish.
                overlay.isHidden = false
                if appearing {
                    // A keyboard is above every window of the app's, this
                    // one too: down, so typing during the pause goes nowhere.
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    UIAccessibility.post(notification: .screenChanged, argument: content.view)
                }
            } else if !showing, !overlay.isHidden {
                UIAccessibility.post(notification: .screenChanged, argument: nil)
                let showing = showings
                UIView.animate(withDuration: 0.2) {
                    overlay.rootViewController?.view.alpha = 0
                } completion: { [weak self] _ in
                    guard let self, self.showings == showing, self.jit.authorizing == nil else { return }
                    overlay.isHidden = true
                }
            }
        }
    }

    /// Never key: the app's own window keeps the keyboard focus and a
    /// hardware keyboard's keys, even if a tap lands here.
    final class OverlayWindow: UIWindow {
        override var canBecomeKey: Bool { false }
    }

    /// The overlay's controller: the status bar stays as the app's screen
    /// below has it (hidden over a VM in full screen), not as this window's.
    final class OverlayController: UIHostingController<AnyView> {
        weak var below: UIWindow?

        private var shown: UIViewController? {
            var controller = below?.rootViewController
            while let presented = controller?.presentedViewController { controller = presented }
            return controller
        }

        override var prefersStatusBarHidden: Bool { shown?.prefersStatusBarHidden ?? false }
        override var preferredStatusBarStyle: UIStatusBarStyle { shown?.preferredStatusBarStyle ?? .default }
    }
}
