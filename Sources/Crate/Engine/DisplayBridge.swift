// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CoreGraphics
import CrateEngine
import Foundation
import UIKit

/// The VM's screen, between crate's GPU thread and the display view, and the
/// view's input on its way back in.
///
/// The GPU can publish a shared surface or a dirty rectangle in host memory.
/// Both viewers retain the same immutable frame until they finish drawing.
/// Stop producing frames when the last viewer leaves or the app backgrounds.
final class DisplayBridge: @unchecked Sendable {
    /// Who's showing the screen.
    enum Viewer: Hashable {
        /// The display view, on the iPhone or iPad itself.
        case app
        /// A connected display, while it shows the VM's screen.
        case external
    }

    /// Protects frame buffers, viewer sinks, display modes, and flush state.
    private let frameLock = NSLock()
    /// Protects the attached machine handle and last pointer position so input
    /// never stalls behind pixel copies on the GPU thread. Never nest with `frameLock`.
    private let inputLock = NSLock()
    private var machine: OpaquePointer?
    /// The machine's one display.
    private let index: UInt32 = 0

    private let frames = DisplayFrames()
    func trimFrames() { frameLock.withLock { frames.trim() } }

    private var frameRate = 60
    private var foreground = true
    private var flushScheduled = false
    /// Each viewer's, handed the screen as it is now, or nil once there's none.
    private var sinks: [Viewer: @MainActor (DisplayPicture?) -> Void] = [:]
    private var wantsActive = false
    /// The VM's own size and a few common ones, offered after the preferred
    /// size.
    private var otherModes: [crate_display_mode] = []
    /// The size that fits the view, once it has one.
    private var fitted: crate_display_mode?
    /// The external display's size, while it shows the screen: offered
    /// instead of the view's, which is kept meanwhile for when it goes.
    private var external: crate_display_mode?
    /// What the guest is offered first.
    private var preferred: crate_display_mode? { external ?? fitted }
    /// What the guest was last offered, so the same offer isn't made twice.
    private var offered: crate_display_mode?
    /// See pointerPosition.
    private var lastPointer = CGPoint(x: 0.5, y: 0.5)

    /// For crate_config_add_display; `self` outlives the machine.
    var callbacks: crate_display_callbacks {
        var callbacks = crate_display_callbacks(
            size: MemoryLayout<crate_display_callbacks>.size,
            context: Unmanaged.passUnretained(self).toOpaque(),
            frame: { context, _, frame in
                guard let context, let frame else { return }
                Unmanaged<DisplayBridge>.fromOpaque(context).takeUnretainedValue().take(frame.pointee)
            },
            gl_frame: { context, _, frame in
                guard let context else { return false }
                let bridge = Unmanaged<DisplayBridge>.fromOpaque(context).takeUnretainedValue()
                return autoreleasepool { bridge.takeGL(frame) }
            })
        if !allowMetal { callbacks.gl_frame = nil }
        return callbacks
    }

    @MainActor func attach(machine: OpaquePointer) {
        // MachineRunner applies the initial budget before starting the vCPUs.
        offeredHz = nil
        inputLock.withLock {
            self.machine = machine
            lastInput = -.infinity
        }
        let active = frameLock.withLock { wantsActive && foreground }
        if active { crate_display_set_active(machine, index, true) }
        offerModes()
    }

    @MainActor
    func setFrameRate(_ rate: Int) {
        frameLock.withLock { frameRate = rate }
        updatePacing()
        offerRefresh()
    }

    private var immediateLocked: Bool {
        DisplayPacing.immediate(hz: frameRate, external: external != nil)
    }

    @MainActor private func updatePacing() {
        guard let displayLink else { return }
        let (hz, direct) = frameLock.withLock {
            (effectiveRateLocked, immediateLocked)
        }
        let range = DisplayPacing.range(hz)
        if displayLink.preferredFrameRateRange != range {
            displayLink.preferredFrameRateRange = range
            AppLog.write("display: pacing=\(direct ? "producer" : "CADisplayLink") requested=\(hz)Hz")
        }
    }

    private var effectiveRateLocked: Int { external == nil ? frameRate : min(frameRate, 60) }

    @MainActor private var offeredHz: Int?
    @MainActor private func offerRefresh() {
        let hz = frameLock.withLock { effectiveRateLocked }
        guard hz != offeredHz, let machine = inputLock.withLock({ self.machine }) else { return }
        let result = crate_display_set_refresh(machine, index, UInt32(hz))
        if result == CRATE_OK { offeredHz = hz }
        AppLog.write("display: EDID preferred=\(hz)Hz success=\(result == CRATE_OK)")
    }

    // MARK: - The guest's size

    /// The sizes for a new machine: the external display's first, if one is
    /// showing the screen, or else the one that fits the view, if the view has
    /// been laid out; then `others`, which later offers keep.
    func modes(after others: [crate_display_mode]) -> [crate_display_mode] {
        frameLock.withLock {
            otherModes = others
            offered = preferred
            return list()
        }
    }

    /// The view is `points` big, in a window `window` big: the guest is offered
    /// a desktop of the view's shape in landscape, and switches to it if it
    /// follows its display's preferred mode, as a guest does by default.
    ///
    /// In portrait it gets the desktop it had in landscape in a window this
    /// size, remembered (or, before there's been one, the portrait view's sides
    /// swapped), so turning the iPhone changes nothing: the desktop sits
    /// letterboxed. Folding it, a window of another size, offers a new one.
    ///
    /// Without a window, `points` is all there is to fill (iPhone Duo folded
    /// like a laptop, the desktop above the fold): it gets that shape, and
    /// nothing is remembered, so unfolding brings back the desktop it had.
    @MainActor
    func fit(_ points: CGSize, window: CGSize?) {
        let mode: crate_display_mode
        if let window {
            let key = "display.landscape.\(Int(max(window.width, window.height)))x\(Int(min(window.width, window.height)))"
            if points.width >= points.height {
                guard let fitted = Self.mode(fitting: points) else { return }
                UserDefaults.standard.set([Int(fitted.width), Int(fitted.height)], forKey: key)
                mode = fitted
            } else if let saved = UserDefaults.standard.array(forKey: key) as? [Int], saved.count == 2 {
                mode = crate_display_mode(width: UInt32(saved[0]), height: UInt32(saved[1]))
            } else {
                guard let swapped = Self.mode(fitting: points) else { return }
                mode = swapped
            }
        } else {
            guard let fitted = Self.mode(fitting: points) else { return }
            mode = fitted
        }
        // Rotating or folding lays the view out more than once on the way:
        // only the size it settles on is offered.
        pendingFit?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let (changed, deferred) = frameLock.withLock { () -> (Bool, Bool) in
                guard self.fitted?.width != mode.width || self.fitted?.height != mode.height else { return (false, false) }
                self.fitted = mode
                return (true, self.external != nil)
            }
            guard changed else { return }
            AppLog.write("display: \(mode.width)x\(mode.height) fits \(Int(points.width))x\(Int(points.height)) pt"
                         + (deferred ? ", offered once the external display goes" : ""))
            offerModes()
        }
        pendingFit = work
        // The first size goes at once, so a booting machine starts at it.
        let first = frameLock.withLock { fitted == nil }
        DispatchQueue.main.asyncAfter(deadline: .now() + (first ? 0 : 0.4), execute: work)
    }
    @MainActor private var pendingFit: DispatchWorkItem?

    /// While an external display shows the screen, the guest is offered a
    /// desktop of the display's shape and size (`pixels`, its own) instead of
    /// the view's: the iPhone or iPad is then only where the person points and
    /// types. The view's latest size is kept meanwhile, and offered again once
    /// the display goes (nil).
    @MainActor
    func fitExternal(_ pixels: CGSize?) {
        let mode = pixels.flatMap(Self.mode(forPixels:))
        let (changed, view) = frameLock.withLock { () -> (Bool, crate_display_mode?) in
            guard external?.width != mode?.width || external?.height != mode?.height else { return (false, nil) }
            external = mode
            return (true, fitted)
        }
        guard changed else { return }
        updatePacing()
        offerRefresh()
        if let mode, let pixels {
            AppLog.write("display: \(mode.width)x\(mode.height) fits the external display's \(Int(pixels.width))x\(Int(pixels.height)) px")
        } else if let view {
            AppLog.write("display: \(view.width)x\(view.height) fits the view again")
        }
        // A display can connect, go and come back within a moment as it
        // settles (the Simulator's does): only where it ends up is offered.
        pendingExternal?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.offerModes() }
        pendingExternal = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }
    @MainActor private var pendingExternal: DispatchWorkItem?

    /// A guest pixel for each point, so the desktop's text is the size of the
    /// app's, but at least 600 pixels on the short side, where a desktop's
    /// windows start to fit, and at most 2560 on the long one. Multiples of 8.
    /// Always landscape: a desktop is laid out for it, and in a portrait view
    /// it sits letterboxed, the same desktop as with the iPhone on its side.
    nonisolated static func mode(fitting points: CGSize) -> crate_display_mode? {
        let short = min(points.width, points.height), long = max(points.width, points.height)
        guard short >= 100 else { return nil }
        return landscape(long: long, short: short, scale: min(max(1, 600 / short), 2560 / long))
    }

    /// An external display's own pixels, a guest pixel each, but at most 2560
    /// on the long side to bound the memory used for scanout. Multiples of 8, landscape.
    nonisolated static func mode(forPixels pixels: CGSize) -> crate_display_mode? {
        let short = min(pixels.width, pixels.height), long = max(pixels.width, pixels.height)
        guard short >= 100 else { return nil }
        return landscape(long: long, short: short, scale: min(1, 2560 / long))
    }

    private nonisolated static func landscape(long: CGFloat, short: CGFloat, scale: CGFloat) -> crate_display_mode {
        let round8 = { (v: CGFloat) in UInt32(max(8, (v * scale / 8).rounded() * 8)) }
        return crate_display_mode(width: round8(long), height: round8(short))
    }

    /// The preferred size first, then the others.
    private func list() -> [crate_display_mode] {
        guard let preferred else { return otherModes }
        return [preferred] + otherModes.filter { $0.width != preferred.width || $0.height != preferred.height }
    }

    /// Tells a running machine about a new preferred size.
    @MainActor
    private func offerModes() {
        guard let machine = inputLock.withLock({ self.machine }) else { return }
        let modes = frameLock.withLock { () -> [crate_display_mode]? in
            guard let preferred, !otherModes.isEmpty,
                  offered?.width != preferred.width || offered?.height != preferred.height else { return nil }
            offered = preferred
            return list()
        }
        // Outside both locks, which the GPU and input paths take independently.
        if let modes {
            crate_display_set_modes(machine, index, modes, modes.count)
        }
    }

    /// The VM stopped: its screen goes too, so an external display still
    /// showing it, or one connected later, doesn't show a VM that's gone.
    @MainActor
    func detach() {
        inputLock.withLock { machine = nil }
        forgetScreen()
    }

    /// A new boot: forget the last one's screen, so a VM that never shows its
    /// display isn't taken for one showing another's.
    @MainActor
    func reset() {
        forgetScreen()
    }

    @MainActor
    private func forgetScreen() {
        let sinks = frameLock.withLock { () -> [@MainActor (DisplayPicture?) -> Void] in
            flushScheduled = false
            frames.reset()
            discardMetal()
            failedMetal = false
            return Array(self.sinks.values)
        }
        displayLink?.invalidate()
        displayLink = nil
        for sink in sinks { sink(nil) }
    }

    // MARK: - The viewers' side, on the main thread

    /// A late EGL fence must not revive the display after the app resigned.
    /// Reactivation asks the engine for a complete repaint, even on an idle VM.
    @MainActor
    func setForeground(_ active: Bool) {
        ScreenLayer.setForeground(active)
        let update = frameLock.withLock {
            guard active != foreground else { return false }
            foreground = active
            if !active {
                epoch &+= 1
                retryTarget = nil
                pulseScheduled = false
                waitingForTick = false
                needsDisplay = false
                needsRefresh = false
            }
            return wantsActive
        }
        if !active { displayLink?.isPaused = true }
        if update, let machine = inputLock.withLock({ self.machine }) {
            crate_display_set_active(machine, index, active)
        }
    }

    /// Starts handing `viewer`'s `sink` pictures, and asks crate for frames if
    /// it's the first.
    @MainActor
    func connect(_ viewer: Viewer, _ sink: @escaping @MainActor (DisplayPicture?) -> Void) {
        let first = frameLock.withLock { () -> Bool in
            let first = sinks.isEmpty
            sinks[viewer] = sink
            wantsActive = true
            return first && foreground
        }
        if first, let machine = inputLock.withLock({ self.machine }) {
            crate_display_set_active(machine, index, true)
        }
        if let image = presented() { sink(image) }
        if viewer == .external {
            onExternalChange?(true)
        }
    }

    /// Stop rendering when the last viewer disconnects.
    @MainActor
    func disconnect(_ viewer: Viewer) {
        let (removed, last) = frameLock.withLock { () -> (Bool, Bool) in
            guard sinks.removeValue(forKey: viewer) != nil else { return (false, false) }
            guard sinks.isEmpty else { return (true, false) }
            wantsActive = false
            return (true, true)
        }
        if last, let machine = inputLock.withLock({ self.machine }) {
            crate_display_set_active(machine, index, false)
        }
        if removed, viewer == .external {
            onExternalChange?(false)
        }
    }

    /// Whether an external display shows the screen now.
    @MainActor
    var isShownExternally: Bool {
        frameLock.withLock { sinks[.external] != nil }
    }

    /// The app's view, told when an external display starts or stops showing
    /// the screen: meanwhile it's a trackpad for the pointer there.
    @MainActor var onExternalChange: ((Bool) -> Void)?

    /// The screen's size in pixels, once a frame has come.
    var size: CGSize {
        frameLock.withLock { currentMetal?.size ?? CGSize(width: frames.width, height: frames.height) }
    }

    // Input, for the machine's virtio keyboard and tablet.

    // A burst posts a single main-thread update. The existing 1 s memory
    // sampler drops the boost 1–2 s after the final event, without a new timer.
    @MainActor var onInput: (() -> Void)?
    private var lastInput: CFTimeInterval = -.infinity
    var recentInput: Bool { inputLock.withLock { CACurrentMediaTime() - lastInput < 1 } }

    private func noteInputLocked() {
        let now = CACurrentMediaTime()
        let began = now - lastInput >= 1
        lastInput = now
        if began {
            DispatchQueue.main.async { [weak self] in self?.onInput?() }
        }
    }

    func key(_ code: UInt16, down: Bool) {
        inputLock.withLock {
            guard let machine else { return }
            noteInputLocked()
            crate_input_key(machine, code, down)
        }
    }

    /// `x` and `y` from 0 to 1 across the screen.
    func pointer(x: Double, y: Double, buttons: UInt32) {
        let x = max(0, min(1, x)), y = max(0, min(1, y))
        let scale = 32767.0
        inputLock.withLock {
            lastPointer = CGPoint(x: x, y: y)
            guard let machine else { return }
            noteInputLocked()
            crate_input_pointer(machine, UInt32(x * scale), UInt32(y * scale), buttons)
        }
    }

    /// Where the guest's pointer was last put, 0 to 1 across the screen each
    /// way: kept here, which outlives the display view, so a trackpad carries
    /// on from where the pointer is after the view is made again.
    var pointerPosition: CGPoint {
        inputLock.withLock { lastPointer }
    }

    func scroll(dx: Int32, dy: Int32) {
        inputLock.withLock {
            guard let machine else { return }
            noteInputLocked()
            crate_input_scroll(machine, dx, dy)
        }
    }

    // MARK: - crate's side, on the GPU's thread

    private func take(_ frame: crate_frame) {
        guard let source = frame.pixels else { return }
        frameLock.withLock {
            if sharing { discardMetal() }
            let w = Int(frame.width), h = Int(frame.height)
            let changed = w != frames.width || h != frames.height
            guard frames.take(source: source, stride: Int(frame.stride), width: w, height: h,
                              x: Int(frame.dirty_x), y: Int(frame.dirty_y),
                              dirtyWidth: Int(frame.dirty_width), dirtyHeight: Int(frame.dirty_height)) else { return }
            if changed { AppLog.write("display: \(w)x\(h)") }
            guard foreground, !sinks.isEmpty, !flushScheduled else { return }
            flushScheduled = true
            // Coalesce dirty rectangles while still delivering the final frame.
            DispatchQueue.main.asyncAfter(deadline: .now() + (effectiveRateLocked == 30 ? 1.0 / 30 : 0)) { self.flush() }
        }
    }

    /// Both viewers share a retained, immutable image.
    @MainActor
    private func flush() {
        let sinks = frameLock.withLock { () -> [@MainActor (DisplayPicture?) -> Void] in
            flushScheduled = false
            return foreground ? Array(self.sinks.values) : []
        }
        guard !sinks.isEmpty, let image = presented() else { return }
        for sink in sinks { sink(image) }
    }

    /// The screen so far, at the guest's own size: what a screenshot is of.
    func snapshot() -> CGImage? {
        switch presented() {
        case .pixels(let image): return image
        case .metal(let picture):
            guard frameLock.withLock({ foreground }) else { return nil }
            return MetalCompositor.shared?.snapshot(picture)
        case nil: return nil
        }
    }

    #if DEBUG
    /// Debug builds pretending JIT is on: `image` as the screen, so the
    /// display can be tried without a VM. It goes to any viewer already
    /// showing the screen, as a frame would: an external display is.
    @MainActor
    func pretend(_ image: CGImage) {
        defer { flush() }
        frameLock.withLock {
            let width = image.width, height = image.height
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
                  let data = context.data else { return }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            frames.take(source: data, stride: context.bytesPerRow, width: width, height: height,
                        x: 0, y: 0, dirtyWidth: width, dirtyHeight: height)
        }
    }
    #endif

    private func presented() -> DisplayPicture? {
        frameLock.withLock { pictureLocked() }
    }

    private func pictureLocked() -> DisplayPicture? {
        if let frame = currentMetal { return .metal(frame) }
        return frames.image().map(DisplayPicture.pixels)
    }

    // Snapshot both the image and its consumers while clearing the dirty bit.
    // A publication racing delivery therefore belongs to the next tick.
    private func takeDeliveryLocked() -> (@MainActor () -> Void)? {
        guard needsDisplay, foreground, wantsActive else { return nil }
        needsDisplay = false
        guard let picture = pictureLocked() else { return nil }
        if sinks.count == 1, let app = sinks[.app] { return { app(picture) } }
        let viewers = Array(sinks.values)
        return { for sink in viewers { sink(picture) } }
    }

    // Only the GPU thread touches the producer. Everything below it except
    // the display link is protected by frameLock. Waiting for GLES completion
    // never holds a lock and never occupies the guest or UI thread.
    private let producer = SharedScanout()
    private let allowMetal = !ProcessInfo.processInfo.arguments.contains("--cpu-display")
    private let completion = DispatchQueue(label: "crate.egl-completion", qos: .userInteractive)
    private var epoch: UInt64 = 0
    private var sharing = false
    private var failedMetal = false
    private var currentMetal: MetalPicture?
    private var latestCursor: MetalPicture.Cursor?
    private var needsDisplay = false
    private var needsRefresh = false
    private var pulseScheduled = false
    private var waitingForTick = false
    private var retryTarget: Double?
    private var lastPublished = -Double.infinity
    private var lastCaptured = -Double.infinity
    @MainActor private var displayLink: CADisplayLink?

    private func discardMetal() {
        epoch &+= 1
        retryTarget = nil
        currentMetal = nil
        latestCursor = nil
        sharing = false
        needsDisplay = false
        needsRefresh = false
        pulseScheduled = false
        waitingForTick = false
    }

    private func takeGL(_ ptr: UnsafePointer<crate_gl_frame>?) -> Bool {
        guard let ptr else {
            producer.close()
            frameLock.withLock { discardMetal() }
            return true
        }
        let (failed, previous) = frameLock.withLock { (failedMetal, latestCursor) }
        guard allowMetal, !failed, let compositor = MetalCompositor.shared else { return false }
        let f = ptr.pointee
        let cursor = compositor.cursor(x: f.cursor_x, y: f.cursor_y, width: Int(f.cursor_width),
                                       height: Int(f.cursor_height), bytes: f.cursor_rgba, previous: previous)
        if f.cursor_rgba != nil && cursor == nil { return false }
        let token = frameLock.withLock { () -> UInt64? in
            guard foreground && wantsActive else { return nil }
            latestCursor = cursor
            if f.cursor_only, let currentMetal {
                self.currentMetal = MetalPicture(surface: currentMetal.surface, cursor: cursor)
                needsDisplay = true
                schedulePulse()
                return nil
            }
            sharing = true
            return epoch
        }
        guard let token else { return true }
        let capturedAt = CACurrentMediaTime()
        guard let surface = producer.capture(x: f.x, y: f.y, width: f.width, height: f.height) else {
            if let error = producer.failure {
                AppLog.write("display: Metal unavailable (\(error)), using CPU frames")
                frameLock.withLock { failedMetal = true }
                return false
            }
            frameLock.withLock {
                needsRefresh = true
                schedulePulse()
            }
            return true
        }
        let backend = producer.backend
        frameLock.withLock {
            guard epoch == token else { return }
            lastCaptured = capturedAt
            needsRefresh = false
        }
        // A shared event is waited on by the GPU command itself. Do not
        // enqueue that path behind an older EGL client wait.
        let publish: @Sendable (Bool) -> Void = { [weak self] ready in
            guard let self else { return }
            self.frameLock.withLock {
                guard self.epoch == token, !self.failedMetal, capturedAt > self.lastPublished else { return }
                guard ready else {
                    self.failedMetal = true
                    self.needsRefresh = true
                    self.schedulePulse()
                    AppLog.write("display: EGL fence failed, requesting CPU repaint")
                    return
                }
                if self.currentMetal == nil {
                    self.frames.releasePixels()
                    AppLog.write("display: sync=\(surface.readyEvent == nil ? "EGL fence" : "Metal shared event")")
                    AppLog.write("display: ANGLE \(backend) → IOSurface → Metal, color check passed")
                }
                self.lastPublished = capturedAt
                self.currentMetal = MetalPicture(surface: surface, cursor: self.latestCursor)
                self.needsDisplay = true
                self.schedulePulse()
            }
        }
        if surface.readyEvent != nil { publish(true) }
        else { completion.async { publish(surface.waitForProducer()) } }
        return true
    }

    // Coalesce missed captures into one retry. A subsequent successful
    // capture supersedes the retry, even if its EGL fence is still pending.
    private func retryRepaintLocked() {
        let queued = retryTarget != nil
        retryTarget = lastCaptured
        guard !queued else { return }
        let token = epoch
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / Double(effectiveRateLocked)) { [weak self] in
            guard let self else { return }
            let needed = self.frameLock.withLock {
                guard self.epoch == token else { return false }
                defer { self.retryTarget = nil }
                return self.foreground && self.wantsActive && (self.lastCaptured == self.retryTarget || self.failedMetal)
            }
            if needed { self.requestRepaint() }
        }
    }

    /// Under frameLock. Coalesce publications until the main thread can
    /// hand off the newest image. Only slower modes must wait for a tick.
    private func schedulePulse() {
        guard foreground, wantsActive, !pulseScheduled, !waitingForTick else { return }
        pulseScheduled = true
        DispatchQueue.main.async { [weak self] in self?.armPulse() }
    }

    @MainActor private func armPulse() {
        let paced = frameLock.withLock { () -> Bool? in
            guard foreground, pulseScheduled else { return nil }
            pulseScheduled = false
            waitingForTick = !immediateLocked
            return waitingForTick
        }
        guard let paced else { return }
        if !paced {
            pulse()
            return
        }
        if displayLink == nil {
            let link = CADisplayLink(target: FramePulse(self), selector: #selector(FramePulse.tick))
            link.isPaused = true
            link.add(to: .main, forMode: .common)
            displayLink = link
            updatePacing()
        }
        displayLink?.isPaused = false
    }

    // Pause at the first tick without work. Publication and disarming share
    // the lock so an update on the idle boundary always gets another tick.
    @MainActor fileprivate func pulse() {
        let (deliver, pause) = frameLock.withLock { () -> ((@MainActor () -> Void)?, Bool) in
            let pending = foreground && wantsActive && (needsDisplay || needsRefresh)
            waitingForTick = pending && !immediateLocked
            if pending && needsRefresh { retryRepaintLocked() }
            needsRefresh = false
            return (takeDeliveryLocked(), !waitingForTick)
        }
        if pause { displayLink?.isPaused = true }
        deliver?()
    }

    @MainActor private func requestRepaint() {
        inputLock.withLock {
            if let machine { crate_display_refresh(machine, index) }
        }
    }

    @MainActor func presentationFailed() {
        guard frameLock.withLock({ () -> Bool in
            guard sharing && !failedMetal else { return false }
            failedMetal = true
            return true
        }) else { return }
        AppLog.write("display: Metal presentation failed, requesting CPU repaint")
        requestRepaint()
    }
}

@MainActor private final class FramePulse: NSObject {
    weak var owner: DisplayBridge?
    init(_ owner: DisplayBridge) { self.owner = owner }
    @objc func tick(_ link: CADisplayLink) {
        guard let owner else { link.invalidate(); return }
        owner.pulse()
    }
}
