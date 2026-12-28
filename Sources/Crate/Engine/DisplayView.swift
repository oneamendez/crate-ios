// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import SwiftUI
import UIKit

/// The VM's screen, scaled to fit, and the person's touches and keys as the
/// VM's tablet and keyboard. A tap clicks, a drag holds the button down, a long
/// press clicks the right button, and two fingers scroll. A mouse or trackpad
/// is the desktop's own: moving it moves the guest's pointer (iPadOS's hides
/// over the picture, where the guest draws one), its buttons click as
/// themselves, and its wheel or two-finger scroll scrolls what's under it.
/// Typing comes from iOS's keyboard (`showsKeyboard`), with a row of extra keys
/// above it (DisplayKeyBar), or a hardware one, as Linux key codes.
///
/// In local trackpad mode a one-finger swipe moves the pointer, a short
/// tap clicks, two fingers scroll or right-click and three fingers drag.
/// An optional one-finger hold presses the left button at the pointer.
///
/// While an external display shows the screen (ExternalDisplay), this view is
/// a trackpad for the pointer there instead, as a laptop's is: one finger moves
/// it, a tap clicks, two fingers tapped click the right button or dragged
/// scroll, and holding a finger still, then moving it, drags. A mouse moves the
/// pointer across the display as it moves across the view.
struct DisplayView: UIViewRepresentable {
    let bridge: DisplayBridge
    let guestPaste: GuestPaste
    @AppStorage("crate.touch.keyboard.paste") private var pasteEnabled = false
    @Binding var showsKeyboard: Bool
    var localPad: Bool
    @AppStorage(PadHold.enabledKey) private var holdEnabled = false
    @AppStorage(PadHold.delayKey) private var holdDelay = PadHold.defaultDelay
    @AppStorage("crate.touch.speed.drag") private var drag = 2.0
    @AppStorage("crate.touch.threshold") private var threshold = 2.0
    @AppStorage("crate.touch.speed.cursor") private var cursor = 1.0
    @AppStorage(PadTuning.accelerationKey) private var accelerationEnabled = PadTuning.defaultAcceleration
    @AppStorage("crate.touch.speed.scroll") private var scroll = 1.0
    /// Set once the first frame is on screen.
    @Binding var hasPicture: Bool
    /// Where in the view the picture goes, when not all of it is open: above
    /// the fold, with iPhone Duo half open like a laptop.
    var openRegion: CGRect?
    /// Where the half below the fold starts, folded like that: the key bar
    /// goes there (ScreenView.keysTop).
    var keysTop: CGFloat?
    @Binding var controlsInset: CGFloat

    func makeUIView(context: Context) -> ScreenView {
        let view = ScreenView(bridge: bridge)
        view.guestPaste = guestPaste
        view.onKeyboardHidden = { showsKeyboard = false }
        let inset = $controlsInset
        view.onControlsInset = { if inset.wrappedValue != $0 { inset.wrappedValue = $0 } }
        let hasPicture = $hasPicture
        // No screen is the VM stopping, which MachineScreen shows in place
        // of this view, or starting again after its guest restarted: black
        // until the new boot draws.
        bridge.connect(.app) { [weak view] image in
            guard let image else {
                view?.guestPaste?.cancelPaste()
                view?.clear()
                return
            }
            view?.show(image)
            if !hasPicture.wrappedValue { hasPicture.wrappedValue = true }
        }
        view.setMode(external: bridge.isShownExternally, local: localPad)
        bridge.onExternalChange = { [weak view] shown in
            guard let view else { return }
            view.setMode(external: shown, local: view.localPad)
        }
        return view
    }

    func updateUIView(_ view: ScreenView, context: Context) {
        view.setMode(external: bridge.isShownExternally, local: localPad)
        view.hold = PadHold(enabled: holdEnabled, delayMS: holdDelay)
        view.tuning = PadTuning(drag: CGFloat(drag), threshold: CGFloat(threshold),
                                cursor: CGFloat(cursor), scroll: CGFloat(scroll),
                                accelerationEnabled: accelerationEnabled)
        view.openRegion = openRegion
        view.showsPaste = pasteEnabled
        view.keysTop = keysTop
        if showsKeyboard, !view.isFirstResponder {
            view.becomeFirstResponder()
        } else if !showsKeyboard {
            if view.isFirstResponder { _ = view.resignFirstResponder() }
            view.takeHardwareKeys()
        }
    }

    static func dismantleUIView(_ view: ScreenView, coordinator: ()) {
        view.guestPaste?.cancelPaste()
        view.guestPaste = nil
        view.endTouchInput()
        view.onControlsInset = nil
        view.bridge.disconnect(.app)
    }

    final class ScreenView: UIView, UIKeyInput, UIGestureRecognizerDelegate, UIPointerInteractionDelegate {
        let bridge: DisplayBridge
        weak var guestPaste: GuestPaste?
        var showsPaste = false {
            didSet {
                guard oldValue != showsPaste else { return }
                accessoryBar.showsPaste = showsPaste
                foldBar.showsPaste = showsPaste
            }
        }
        var onKeyboardHidden: (() -> Void)?
        var onControlsInset: ((CGFloat) -> Void)?
        private var lastControlsInset: CGFloat = 0

        // SwiftUI can report the moving top of an undocked keyboard as a
        // safe-area edge. Publish only settled, bottom-attached obstructions.
        private func updateControlsInset() {
            guard !bounds.isEmpty, keyboardSettled || keyboardOnScreen == nil else { return }
            let inset = KeyboardViewport.bottomInset(in: bounds, keyboard: keyboardRect, accessory: accessoryRect)
            guard lastControlsInset != inset else { return }
            lastControlsInset = inset
            DispatchQueue.main.async { [weak self] in
                guard let self, self.lastControlsInset == inset else { return }
                self.onControlsInset?(inset)
            }
        }
        private var imageSize = CGSize.zero
        private var scrollCarry = CGPoint.zero
        private var padScroll = PadScroll()
        private var scrollWake: Task<Void, Never>?
        /// The buttons the guest last heard were down, which the pointer
        /// keeps as it moves: a wheel turned mid-drag doesn't let go.
        private var pressed: UInt32 = 0
        /// Where the mouse last hovered over the view.
        private var mouse: CGPoint?
        /// What only a mouse or trackpad drives, never a touch.
        private var pointerOnly: [UIGestureRecognizer] = []
        /// What a mouse's primary button drives as a finger does, but its
        /// others don't: they click as themselves (rightClicked).
        private var primaryOnly: [UIGestureRecognizer] = []
        /// Hides iPadOS's pointer over the picture.
        private lazy var pointerInteraction = UIPointerInteraction(delegate: self)
        /// The VM's screen, placed at screenRect.
        private let picture = CALayer()
        /// Retain the screen coordinates so split-view resizing and window
        /// moves can convert them again without waiting for another key event.
        private var keyboardOnScreen: CGRect?
        private var keyboardSettled = false
        private var keyboardRect: CGRect? {
            guard let frame = keyboardOnScreen, let screen = window?.windowScene?.screen else { return nil }
            return convert(frame, from: screen.coordinateSpace)
        }
        private var accessoryRect: CGRect? {
            guard keyboardSettled, keyboardOnScreen != nil, keysTop == nil, isFirstResponder,
                  let screen = window?.windowScene?.screen,
                  let other = accessoryBar.window, other.windowScene?.screen === screen,
                  !accessoryBar.isHidden, !accessoryBar.bounds.isEmpty else { return nil }
            let frame = accessoryBar.convert(accessoryBar.bounds, to: screen.coordinateSpace)
            return convert(frame, from: screen.coordinateSpace)
        }
        /// First responder while the on-screen keyboard is down, for a
        /// hardware keyboard's keys (takeHardwareKeys).
        private let keyCatcher = KeyCatcher()
        private(set) var localPad = false
        private var externalPad = false
        func setMode(external: Bool, local: Bool) {
            guard external != externalPad || local != localPad else { return }
            endTouchInput()
            // Cancel UIKit's old touch sequence before changing coordinate spaces.
            for gesture in fingerGestures {
                gesture.isEnabled = false
                gesture.isEnabled = true
            }
            localPad = local
            externalPad = external
            twoFingerTap.isEnabled = external
            mouse = nil
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            placePicture()
            CATransaction.commit()
        }

        fileprivate var usesPadGestures: Bool { localPad && !externalPad }
        private var isTrackpad: Bool { externalPad || localPad }
        /// What a finger drives, so a change of mode can stop what's going on.
        private var fingerGestures: [UIGestureRecognizer] = []
        /// Where a finger held for a drag last was, on the trackpad.
        private var dragFrom = CGPoint.zero
        /// The trackpad's right click; only on while this is one.
        private let twoFingerTap = UITapGestureRecognizer()
        var tuning = PadTuning()
        var hold = PadHold() {
            didSet {
                if oldValue != hold && !contacts.isEmpty { endTouchInput() }
            }
        }
        private var holdWake: Task<Void, Never>?
        private var padGesture = PadGesture()
        private var contacts = Set<UITouch>()
        private var draining = false
        /// What shows on the view while it's a trackpad.
        private let surface = TrackpadSurface()
        /// See DisplayView.openRegion. The picture moves as the iPhone folds,
        /// and the desktop takes the shape of where it now goes.
        var openRegion: CGRect? {
            didSet {
                guard openRegion != oldValue else { return }
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.3)
                placePicture()
                CATransaction.commit()
                fit()
            }
        }

        init(bridge: DisplayBridge) {
            self.bridge = bridge
            super.init(frame: .zero)
            backgroundColor = .black
            picture.magnificationFilter = .linear
            layer.addSublayer(picture)
            surface.isHidden = true
            addSubview(surface)
            isMultipleTouchEnabled = true
            keyCatcher.owner = self
            addSubview(keyCatcher)

            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
            let drag = UIPanGestureRecognizer(target: self, action: #selector(dragged))
            drag.maximumNumberOfTouches = 1
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(held))
            let scroll = UIPanGestureRecognizer(target: self, action: #selector(scrolled))
            scroll.minimumNumberOfTouches = 2
            scroll.maximumNumberOfTouches = 2
            tap.require(toFail: hold)

            // A mouse's or trackpad's scrolling comes as scroll events, which a
            // pan takes only when asked; allowing it no touches keeps it off
            // the fingers' gestures. Wheel clicks and a trackpad's glide are
            // told apart only by which pan iPadOS hands them to.
            let wheel = UIPanGestureRecognizer(target: self, action: #selector(wheeled))
            wheel.allowedScrollTypesMask = .discrete
            let glide = UIPanGestureRecognizer(target: self, action: #selector(glided))
            glide.allowedScrollTypesMask = .continuous
            for pan in [wheel, glide] {
                pan.allowedTouchTypes = []
                pan.maximumNumberOfTouches = 0
            }
            let hover = UIHoverGestureRecognizer(target: self, action: #selector(hovered))
            // A mouse's click comes as a touch, its buttons in the event.
            // buttonMaskRequired is checked only for a mouse, so a finger's tap
            // would do for these too, but tap takes it first.
            let rightClick = UITapGestureRecognizer(target: self, action: #selector(rightClicked))
            rightClick.buttonMaskRequired = .secondary
            let middleClick = UITapGestureRecognizer(target: self, action: #selector(middleClicked))
            middleClick.buttonMaskRequired = .button(3)
            rightClick.require(toFail: tap)
            middleClick.require(toFail: tap)
            pointerOnly = [wheel, glide, hover]
            primaryOnly = [drag, hold]
            fingerGestures = [tap, drag, hold, scroll]
            twoFingerTap.addTarget(self, action: #selector(twoFingerTapped))
            twoFingerTap.numberOfTouchesRequired = 2
            twoFingerTap.isEnabled = false

            for recognizer in [tap, drag, hold, scroll, wheel, glide, hover, rightClick, middleClick, twoFingerTap] {
                recognizer.delegate = self
                addGestureRecognizer(recognizer)
            }
            addInteraction(pointerInteraction)

            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(endTouchInput),
                               name: UIApplication.willResignActiveNotification, object: nil)
            center.addObserver(self, selector: #selector(endTouchInput),
                               name: UIScene.willDeactivateNotification, object: nil)
            center.addObserver(self, selector: #selector(keyboardWillChange),
                               name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
            center.addObserver(self, selector: #selector(keyboardDidChange),
                               name: UIResponder.keyboardDidChangeFrameNotification, object: nil)
            center.addObserver(self, selector: #selector(keyboardDidChange),
                               name: UIResponder.keyboardDidShowNotification, object: nil)
            center.addObserver(self, selector: #selector(keyboardWillHide),
                               name: UIResponder.keyboardWillHideNotification, object: nil)
            center.addObserver(self, selector: #selector(keyboardDidHide),
                               name: UIResponder.keyboardDidHideNotification, object: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        func clear() {
            endTouchInput()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture.contents = nil
            CATransaction.commit()
        }

        func show(_ image: CGImage) {
            let size = CGSize(width: image.width, height: image.height)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture.contents = image
            if size != imageSize {
                imageSize = size
                placePicture()
            }
            CATransaction.commit()
        }

        /// The picture to screenRect, and iPadOS's pointer told where it now
        /// hides (pointerInteraction(_:regionFor:defaultRegion:)).
        private func placePicture() {
            picture.frame = screenRect
            picture.isHidden = externalPad
            surface.isHidden = !externalPad
            surface.frame = surfaceRect
            pointerInteraction.invalidate()
        }

        /// The trackpad's surface: the open region (all of the view, or above
        /// the fold), less what the keyboard covers, inside the safe area.
        private var surfaceRect: CGRect {
            var region = (openRegion.map { $0.intersection(bounds) } ?? bounds)
                .inset(by: safeAreaInsets)
            let inset = KeyboardViewport.bottomInset(in: region, keyboard: keyboardRect, accessory: accessoryRect)
            region.size.height -= inset
            return region.insetBy(dx: 12, dy: 12)
        }

        /// The guest's desktop takes the view's shape (DisplayBridge.fit), but
        /// not while the keyboard shows: it covers the screen, and a size made
        /// around it would stay after it goes. Folding refits whatever the
        /// keyboard: it stays below the fold.
        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            placePicture()
            CATransaction.commit()
            placeFoldBar()
            updateControlsInset()
            if keyboardOnScreen == nil { fit() }
        }

        /// The guest's desktop takes the shape of where the picture goes: the
        /// view, or above the fold, which is its own shape and not remembered.
        private func fit() {
            if let openRegion {
                bridge.fit(openRegion.intersection(bounds).size, window: nil)
            } else {
                bridge.fit(bounds.size, window: window?.bounds.size ?? bounds.size)
            }
        }

        /// Measure the extra keys only after UIKit has finished moving them.
        /// On the way up their current position still belongs to the old frame.
        @objc private func keyboardWillChange(_ note: Notification) {
            updateKeyboard(note, settled: false)
        }

        @objc private func keyboardDidChange(_ note: Notification) {
            updateKeyboard(note, settled: true)
        }

        private func updateKeyboard(_ note: Notification, settled: Bool) {
            guard let screen = window?.windowScene?.screen,
                  let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
                  isFirstResponder || keyboardOnScreen != nil else { return }
            if let source = note.object as? UIScreen, source !== screen { return }
            keyboardOnScreen = end
            keyboardSettled = settled
            moveClearOfKeyboard(settled ? nil : note)
            if settled { updateControlsInset() }
        }

        @objc private func keyboardWillHide(_ note: Notification) {
            guard keyboardOnScreen != nil else { return }
            if let source = note.object as? UIScreen, source !== window?.windowScene?.screen { return }
            keyboardOnScreen = nil
            keyboardSettled = false
            moveClearOfKeyboard(note)
        }

        /// The size it's laid out at now, in case the iPhone turned meanwhile.
        @objc private func keyboardDidHide(_ note: Notification) {
            if let source = note.object as? UIScreen, source !== window?.windowScene?.screen { return }
            keyboardOnScreen = nil
            keyboardSettled = false
            moveClearOfKeyboard(nil)
            updateControlsInset()
            fit()
        }

        private func moveClearOfKeyboard(_ note: Notification?) {
            CATransaction.begin()
            if let duration = note?.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double,
               duration > 0 {
                CATransaction.setAnimationDuration(duration)
            } else {
                CATransaction.setDisableActions(true)
            }
            placePicture()
            CATransaction.commit()
        }

        // MARK: Touch as the tablet

        /// Only scale the layer. DisplayBridge.fit continues to see the full view.
        private var screenRect: CGRect {
            let region = openRegion.map { $0.intersection(bounds) } ?? bounds
            guard !region.isEmpty else { return bounds }
            return KeyboardViewport.picture(imageSize, in: region, keyboard: keyboardRect, accessory: accessoryRect)
        }

        private func point(_ recognizer: UIGestureRecognizer, buttons: UInt32) {
            // Back from something else that took the keys, such as a sheet.
            takeHardwareKeys()
            move(to: recognizer.location(in: self), buttons: buttons)
        }

        /// The guest's pointer to `location`, with `buttons` down, or those
        /// already down. It doesn't take the keys, as point does: a mouse
        /// passing over the picture, or scrolling it, isn't a click on it.
        private func move(to location: CGPoint, buttons: UInt32? = nil) {
            if let buttons { pressed = buttons }
            let area = pointerArea
            guard !area.isEmpty else { return }
            bridge.pointer(x: (location.x - area.minX) / area.width,
                           y: (location.y - area.minY) / area.height, buttons: pressed)
        }

        /// What a place in the view is taken across: the picture, or on a
        /// trackpad, where there's none, all of the view, so a mouse reaches
        /// every corner of the external display's screen.
        private var pointerArea: CGRect {
            if externalPad { return bounds }
            if let visible = picture.presentation()?.frame, !visible.isEmpty { return visible }
            return picture.frame
        }

        // MARK: Touch as a trackpad

        /// `buttons` down where the pointer is.
        private func press(_ buttons: UInt32) {
            pressed = buttons
            let at = bridge.pointerPosition
            bridge.pointer(x: at.x, y: at.y, buttons: buttons)
        }

        private func clickAtPointer(_ buttons: UInt32) {
            takeHardwareKeys()
            press(0)
            press(buttons)
            press(0)
        }

        /// Convert view points into guest pixels. Only local trackpad gestures
        /// use the user's pointer speed and acceleration settings.
        private func nudge(by moved: CGPoint, speed: CGFloat, dragging: Bool = false) {
            let screen = imageSize.width > 0 ? imageSize : CGSize(width: 1920, height: 1080)
            let motion = usesPadGestures ? tuning : PadTuning.externalDisplay
            let gain = motion.gain(speed: speed, dragging: dragging)
            let at = bridge.pointerPosition
            bridge.pointer(x: at.x + moved.x * gain / screen.width,
                           y: at.y + moved.y * gain / screen.height, buttons: pressed)
        }

        // A single owner for local trackpad touches. The system mouse, stylus and
        // scroll-wheel recognizers continue to handle their own input types.
        private var centroid: CGPoint {
            guard !contacts.isEmpty else { return .zero }
            var sum = CGPoint.zero
            for contact in contacts {
                let p = contact.location(in: self)
                sum.x += p.x
                sum.y += p.y
            }
            return CGPoint(x: sum.x / CGFloat(contacts.count), y: sum.y / CGFloat(contacts.count))
        }

        private func applyPad(_ actions: [PadGesture.Action]) {
            for action in actions {
                switch action {
                case let .click(button, point):
                    if !isTrackpad { move(to: point, buttons: 0) }
                    clickAtPointer(button)
                case let .move(delta, speed):
                    nudge(by: delta, speed: speed, dragging: contacts.count == 3)
                case let .scroll(delta, first, origin):
                    if first {
                        cancelPadScroll()
                        if !isTrackpad { move(to: origin, buttons: 0) }
                    }
                    padScroll.add(delta, tuning: tuning, at: CACurrentMediaTime())
                    deliverPadScroll()
                case let .down(origin):
                    if isTrackpad { press(1) }
                    else { move(to: origin, buttons: 1) }
                case let .absolute(point):
                    move(to: point, buttons: 1)
                case .up:
                    press(0)
                }
            }
        }

        /// Send one tick immediately if due. Schedule a single wake only
        /// when an entire additional notch is waiting. No idle timer.
        private func deliverPadScroll() {
            let now = CACurrentMediaTime()
            if let step = padScroll.take(at: now) {
                bridge.scroll(dx: step.dx, dy: step.dy)
            }
            guard let delay = padScroll.delay(at: now) else {
                scrollWake?.cancel()
                scrollWake = nil
                return
            }
            guard scrollWake == nil else { return }
            scrollWake = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.scrollWake = nil
                self.deliverPadScroll()
            }
        }

        private func cancelPadScroll() {
            scrollWake?.cancel()
            scrollWake = nil
            padScroll.cancel()
        }

        private func cancelHoldWake() {
            holdWake?.cancel()
            holdWake = nil
        }

        // A still finger generates no move events. Wake once at the deadline;
        // never restart the delay for small changes in the touch centroid.
        private func scheduleHold() {
            cancelHoldWake()
            guard let deadline = padGesture.holdDeadline else { return }
            holdWake = Task { @MainActor [weak self] in
                let remaining = deadline - ProcessInfo.processInfo.systemUptime
                if remaining > 0 {
                    do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
                }
                guard let self, !Task.isCancelled,
                      self.padGesture.holdDeadline == deadline,
                      self.contacts.count == 1, !self.draining else { return }
                self.holdWake = nil
                let actions = self.padGesture.fireHold(at: deadline)
                self.applyPad(actions)
            }
        }

        @objc func endTouchInput() {
            cancelHoldWake()
            cancelPadScroll()
            let actions = padGesture.cancel()
            contacts.removeAll()
            draining = false
            applyPad(actions)
            if pressed != 0 { press(0) }
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard usesPadGestures else { return }
            let incoming = touches.filter { $0.type == .direct && !($0.view?.isDescendant(of: foldBar) ?? false) }
            guard !incoming.isEmpty else { return }
            contacts.formUnion(incoming)
            if contacts.count != 2 { cancelPadScroll() }
            guard !draining else { return }
            takeHardwareKeys()
            let point = centroid
            let actions = padGesture.add(count: contacts.count, at: point,
                                         time: event?.timestamp ?? ProcessInfo.processInfo.systemUptime,
                                         trackpad: isTrackpad, hold: hold)
            scheduleHold()
            applyPad(actions)
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard !draining, !contacts.isDisjoint(with: touches) else { return }
            let point = centroid
            let actions = padGesture.move(to: point, time: event?.timestamp ?? ProcessInfo.processInfo.systemUptime, tuning: tuning)
            if holdWake != nil && padGesture.holdDeadline == nil { cancelHoldWake() }
            applyPad(actions)
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard !contacts.isDisjoint(with: touches) else { return }
            cancelHoldWake()
            cancelPadScroll()
            contacts.subtract(touches)
            if draining {
                if contacts.isEmpty { draining = false }
                return
            }
            let actions = padGesture.lift(remaining: contacts.count,
                                          time: event?.timestamp ?? ProcessInfo.processInfo.systemUptime)
            applyPad(actions)
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard !contacts.isDisjoint(with: touches) else { return }
            cancelHoldWake()
            cancelPadScroll()
            contacts.subtract(touches)
            draining = !contacts.isEmpty
            let actions = padGesture.cancel()
            applyPad(actions)
        }

        @objc private func twoFingerTapped(_ recognizer: UITapGestureRecognizer) {
            clickAtPointer(2)
        }

        private func click(_ recognizer: UIGestureRecognizer, buttons: UInt32) {
            point(recognizer, buttons: 0)
            point(recognizer, buttons: buttons)
            point(recognizer, buttons: 0)
        }

        /// On a trackpad, where the pointer is, which is where a mouse
        /// clicking is too: it moved the pointer there on its way.
        @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
            if isTrackpad {
                clickAtPointer(1)
            } else {
                click(recognizer, buttons: 1)
            }
        }

        /// On a trackpad, the pointer moves with the finger, no button down.
        @objc private func dragged(_ recognizer: UIPanGestureRecognizer) {
            // Stopped by a change of mode: whatever was down lets go, where
            // the pointer is.
            if recognizer.state == .cancelled {
                if pressed != 0 { press(0) }
                return
            }
            if isTrackpad {
                if recognizer.state == .began { takeHardwareKeys() }
                let moved = recognizer.translation(in: self)
                recognizer.setTranslation(.zero, in: self)
                let velocity = recognizer.velocity(in: self)
                nudge(by: moved, speed: hypot(velocity.x, velocity.y))
                return
            }
            // A mouse dragging sends no hovers: its place is where it drags,
            // so a wheel turned mid-drag scrolls there, button still down.
            mouse = recognizer.location(in: self)
            switch recognizer.state {
            case .began, .changed: point(recognizer, buttons: 1)
            default: point(recognizer, buttons: 0)
            }
        }

        /// On a trackpad, a finger held still holds the button down, with a
        /// tap of the Taptic Engine to say so, and moving it drags; lifting it
        /// lets go. Otherwise it's the right button, clicked.
        @objc private func held(_ recognizer: UILongPressGestureRecognizer) {
            if isTrackpad {
                let location = recognizer.location(in: self)
                switch recognizer.state {
                case .began:
                    takeHardwareKeys()
                    dragFrom = location
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    press(1)
                case .changed:
                    nudge(by: CGPoint(x: location.x - dragFrom.x, y: location.y - dragFrom.y), speed: 0)
                    dragFrom = location
                default:
                    press(0)
                }
                return
            }
            guard recognizer.state == .began else { return }
            click(recognizer, buttons: 2)
        }

        /// On a trackpad, what's under the pointer scrolls; otherwise what's
        /// under the fingers.
        @objc private func scrolled(_ recognizer: UIPanGestureRecognizer) {
            if recognizer.state == .began {
                scrollCarry = .zero
                if !isTrackpad { point(recognizer, buttons: 0) }
            }
            scrollByDistance(recognizer)
        }

        /// A trackpad's two-finger scroll, or a Magic Mouse's, as two fingers
        /// on the screen.
        @objc private func glided(_ recognizer: UIPanGestureRecognizer) {
            if recognizer.state == .began {
                scrollCarry = .zero
                moveToMouse(recognizer)
            }
            scrollByDistance(recognizer)
        }

        /// A mouse's wheel: a notch a click, the content following the wheel as
        /// in iPadOS's own scroll views. Apple doesn't say how far a click
        /// moves the pan, so it's the scroll events that move it that count,
        /// taken to be one a click, not the distance.
        @objc private func wheeled(_ recognizer: UIPanGestureRecognizer) {
            if recognizer.state == .began { moveToMouse(recognizer) }
            let moved = recognizer.translation(in: self)
            recognizer.setTranslation(.zero, in: self)
            let notch = { (distance: CGFloat) -> Int32 in distance < 0 ? 1 : distance > 0 ? -1 : 0 }
            let dx = notch(moved.x), dy = notch(moved.y)
            if dx != 0 || dy != 0 { bridge.scroll(dx: dx, dy: dy) }
        }

        /// The guest's pointer to the mouse, so its wheel or trackpad scrolls
        /// what's under it, though a finger may have moved the pointer since.
        /// That's where it last hovered: a scroll pan's own location runs on
        /// ahead with the scrolling. Only before any hover is it all there is.
        private func moveToMouse(_ scroll: UIPanGestureRecognizer) {
            move(to: mouse ?? scroll.location(in: self))
        }

        /// The mouse moving with no button down, when iPadOS sends no touches.
        /// Its going (leaving the view, say) isn't a move: the pointer stays
        /// where it last was, not where the end puts it, the view's corner.
        @objc private func hovered(_ recognizer: UIHoverGestureRecognizer) {
            switch recognizer.state {
            case .began, .changed:
                let location = recognizer.location(in: self)
                mouse = location
                move(to: location)
            default: break
            }
        }

        /// A mouse's right button, or a trackpad's two-finger click.
        @objc private func rightClicked(_ recognizer: UITapGestureRecognizer) {
            click(recognizer, buttons: 2)
        }

        @objc private func middleClicked(_ recognizer: UITapGestureRecognizer) {
            click(recognizer, buttons: 4)
        }

        /// Bypass the original recognizers only for local trackpad touches.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            (!usesPadGestures || touch.type != .direct) && !(touch.view?.isDescendant(of: foldBar) ?? false)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive event: UIEvent) -> Bool {
            !primaryOnly.contains(recognizer) || event.buttonMask.isSubset(of: .primary)
        }

        /// The mouse moving or scrolling goes along with whatever else is
        /// going on, such as a drag the wheel turns in.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            pointerOnly.contains(recognizer) || pointerOnly.contains(other)
        }

        /// A wheel notch per 20 points, the content following the fingers.
        private func scrollByDistance(_ recognizer: UIPanGestureRecognizer) {
            let moved = recognizer.translation(in: self)
            recognizer.setTranslation(.zero, in: self)
            scrollBy(moved)
        }

        private func scrollBy(_ moved: CGPoint) {
            scrollCarry.x += moved.x
            scrollCarry.y += moved.y
            let notch: CGFloat = 20
            let dx = Int32(-scrollCarry.x / notch), dy = Int32(-scrollCarry.y / notch)
            if dx != 0 || dy != 0 {
                bridge.scroll(dx: dx, dy: dy)
                scrollCarry.x += CGFloat(dx) * notch
                scrollCarry.y += CGFloat(dy) * notch
            }
        }

        // MARK: iPadOS's pointer

        /// Hidden over the picture, where the guest draws its own, so there's
        /// one; over the bars beside it, as anywhere else.
        func pointerInteraction(_ interaction: UIPointerInteraction, regionFor request: UIPointerRegionRequest,
                                defaultRegion: UIPointerRegion) -> UIPointerRegion? {
            let rect = pointerArea
            return rect.contains(request.location) ? UIPointerRegion(rect: rect) : nil
        }

        func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
            .hidden()
        }

        // MARK: Keys as the keyboard

        override var editingInteractionConfiguration: UIEditingInteractionConfiguration {
            usesPadGestures ? .none : super.editingInteractionConfiguration
        }
        override var canBecomeFirstResponder: Bool { true }

        /// Only a first responder gets a hardware keyboard's presses, and this
        /// view as one brings up the on-screen keyboard too. So while that's
        /// down, keyCatcher is first responder instead.
        func takeHardwareKeys() {
            guard window != nil, !isFirstResponder, !keyCatcher.isFirstResponder else { return }
            keyCatcher.becomeFirstResponder()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                endTouchInput()
                keyboardOnScreen = nil
                keyboardSettled = false
            }
            takeHardwareKeys()
        }

        /// Esc, Ctrl, Super, Tab, arrows and the rest, above the keyboard.
        private lazy var accessoryBar = makeKeyBar()
        /// The same, below the fold: iPhone Duo folded like a laptop gives the
        /// keyboard the whole half below the fold, the keys at its foot, and
        /// an input accessory goes above the keyboard, so above the fold, on
        /// the VM's screen. This one is the view's own, at the top of the
        /// keyboard's half, there while the keyboard is. Two bars, as the
        /// input system lets go of an accessory in its own time.
        private lazy var foldBar = makeKeyBar()
        private var keyBar: DisplayKeyBar { keysTop == nil ? accessoryBar : foldBar }

        private func makeKeyBar() -> DisplayKeyBar {
            let bar = DisplayKeyBar()
            bar.onKey = { [weak self] code, down in self?.bridge.key(code, down: down) }
            bar.pasteWindow = { [weak self, weak bar] in
                guard let self, self.isFirstResponder, self.keyBar === bar else { return nil }
                return self.window
            }
            bar.onPaste = { [weak self] text in
                guard let self, self.showsPaste, self.isFirstResponder,
                      self.window != nil, self.imageSize != .zero else { return }
                self.guestPaste?.typeLine(text, on: self.bridge)
            }
            bar.onDismiss = { [weak self] in _ = self?.resignFirstResponder() }
            return bar
        }

        /// See DisplayView.keysTop.
        var keysTop: CGFloat? {
            didSet {
                guard keysTop != oldValue else { return }
                if (keysTop == nil) != (oldValue == nil) {
                    // Whatever the other bar holds lets go as it goes.
                    (keysTop == nil ? foldBar : accessoryBar).releaseAll()
                    if isFirstResponder { reloadInputViews() }
                }
                placeFoldBar()
            }
        }

        override var inputAccessoryView: UIView? { keysTop == nil ? accessoryBar : nil }

        /// foldBar where the half below the fold starts, while the keyboard
        /// is up and the iPhone is folded like a laptop; away otherwise.
        private func placeFoldBar() {
            guard let keysTop, isFirstResponder else {
                if foldBar.superview != nil { foldBar.removeFromSuperview() }
                return
            }
            if foldBar.superview !== self { addSubview(foldBar) }
            foldBar.frame = CGRect(x: bounds.minX, y: keysTop + 6, width: bounds.width, height: DisplayKeyBar.height)
        }

        @discardableResult
        override func becomeFirstResponder() -> Bool {
            let became = super.becomeFirstResponder()
            placeFoldBar()
            return became
        }

        override func resignFirstResponder() -> Bool {
            accessoryBar.releaseAll()
            foldBar.releaseAll()
            let resigned = super.resignFirstResponder()
            if resigned {
                keyboardOnScreen = nil
                keyboardSettled = false
                updateControlsInset()
                setNeedsLayout()
                onKeyboardHidden?()
            }
            placeFoldBar()
            return resigned
        }

        var hasText: Bool { true }

        func insertText(_ text: String) {
            withLatchedModifiers {
                for character in text {
                    guard let stroke = LinuxKeys.stroke(for: character) else { continue }
                    if stroke.shift { bridge.key(LinuxKeys.leftShift, down: true) }
                    bridge.key(stroke.code, down: true)
                    bridge.key(stroke.code, down: false)
                    if stroke.shift { bridge.key(LinuxKeys.leftShift, down: false) }
                }
            }
        }

        func deleteBackward() {
            withLatchedModifiers {
                bridge.key(14, down: true)
                bridge.key(14, down: false)
            }
        }

        /// The key bar's latched Ctrl and Super, held around a keystroke from
        /// the on-screen keyboard.
        private func withLatchedModifiers(_ keystroke: () -> Void) {
            let modifiers = keyBar.takeModifiers()
            for code in modifiers { bridge.key(code, down: true) }
            keystroke()
            for code in modifiers.reversed() { bridge.key(code, down: false) }
        }

        /// The key bar's latched Ctrl and Super, held while a hardware key is.
        private var latchedForPress: [UInt16] = []

        // What a terminal wants from the on-screen keyboard: nothing changed.
        var autocorrectionType: UITextAutocorrectionType = .no
        var autocapitalizationType: UITextAutocapitalizationType = .none
        var spellCheckingType: UITextSpellCheckingType = .no
        var smartQuotesType: UITextSmartQuotesType = .no
        var smartDashesType: UITextSmartDashesType = .no
        var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
        var keyboardType: UIKeyboardType = .asciiCapable

        /// A hardware keyboard: each key down and up as itself, modifiers
        /// included, which iOS's text input would lose.
        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            if !forward(presses, down: true) { super.pressesBegan(presses, with: event) }
        }

        override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            if !forward(presses, down: false) { super.pressesEnded(presses, with: event) }
        }

        override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            if !forward(presses, down: false) { super.pressesCancelled(presses, with: event) }
        }

        private func forward(_ presses: Set<UIPress>, down: Bool) -> Bool {
            var handled = false
            for press in presses {
                guard let key = press.key, let code = LinuxKeys.code(for: key.keyCode) else { continue }
                let isModifier = LinuxKeys.modifiers.contains(code)
                if down, !isModifier {
                    latchedForPress = keyBar.takeModifiers()
                    for modifier in latchedForPress { bridge.key(modifier, down: true) }
                }
                bridge.key(code, down: down)
                if !down, !isModifier {
                    for modifier in latchedForPress.reversed() { bridge.key(modifier, down: false) }
                    latchedForPress = []
                }
                handled = true
            }
            return handled
        }
    }

    /// A first responder that isn't text input, so it brings up no keyboard,
    /// and hands its presses to ScreenView. It's left out of ScreenView's
    /// responder chain, or UIKit would show ScreenView's key bar for it.
    final class KeyCatcher: UIView {
        weak var owner: ScreenView?

        override var editingInteractionConfiguration: UIEditingInteractionConfiguration {
            owner?.usesPadGestures == true ? .none : super.editingInteractionConfiguration
        }
        override var canBecomeFirstResponder: Bool { true }
        override var next: UIResponder? { owner?.next }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            owner?.pressesBegan(presses, with: event)
        }

        override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            owner?.pressesEnded(presses, with: event)
        }

        override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            owner?.pressesCancelled(presses, with: event)
        }
    }

    /// The trackpad, drawn: a panel saying the desktop is on the external
    /// display and how to point at it. Touches pass through to ScreenView,
    /// whose gestures it is. The how-to goes when there's too little room.
    final class TrackpadSurface: UIView {
        private let icon = UIImageView(image: UIImage(systemName: "display"))
        private let title = UILabel()
        private let hint = UILabel()
        private let stack: UIStackView

        override init(frame: CGRect) {
            stack = UIStackView(arrangedSubviews: [icon, title, hint])
            super.init(frame: frame)
            isUserInteractionEnabled = false
            overrideUserInterfaceStyle = .dark
            backgroundColor = UIColor(white: 1, alpha: 0.06)
            layer.cornerRadius = 22
            layer.cornerCurve = .continuous
            layer.borderWidth = 1
            layer.borderColor = UIColor(white: 1, alpha: 0.12).cgColor

            icon.tintColor = .tertiaryLabel
            icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .title1)
            icon.contentMode = .scaleAspectFit
            title.text = "Trackpad"
            title.font = .preferredFont(forTextStyle: .headline)
            title.textColor = .secondaryLabel
            hint.text = "The desktop is on the external display.\n"
                + "One finger moves the pointer, and a tap clicks.\n"
                + "Two fingers tap to right-click, or move to scroll.\n"
                + "Hold a finger still, then move it, to drag."
            hint.font = .preferredFont(forTextStyle: .footnote)
            hint.textColor = .tertiaryLabel
            hint.numberOfLines = 0
            hint.textAlignment = .center
            for label in [title, hint] { label.adjustsFontForContentSizeCategory = true }

            stack.axis = .vertical
            stack.alignment = .center
            stack.spacing = 8
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
            NSLayoutConstraint.activate([
                stack.centerXAnchor.constraint(equalTo: centerXAnchor),
                stack.centerYAnchor.constraint(equalTo: centerYAnchor),
                stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -32),
                stack.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            hint.isHidden = bounds.height < 200
            icon.isHidden = bounds.height < 110
            title.isHidden = bounds.height < 40
            super.layoutSubviews()
        }
    }
}
