// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AudioToolbox
import AVFAudio
import CrateEngine
import Foundation

/// The VM's stereo PCM, played on the current iOS route. Audio Queue converts
/// from the card's fixed 48 kHz to the device rate. No microphone is opened.
///
/// All session and Audio Queue work runs on `playback`, never on a vCPU or
/// audio render thread. Only the bounded inbox crosses from crate's worker.
final class AudioBridge: NSObject, @unchecked Sendable {
    private let playback = DispatchQueue(label: "com.amendez.crate.audio", qos: .userInitiated)
    private let returned = DispatchQueue(label: "com.amendez.crate.audio-return", qos: .userInitiated)
    private let inbox = AudioInbox()
    private var output: AudioQueueRef?
    private var generation = 0
    private var active = false
    private var route: Route?
    private var interrupted = false
    private var retryAfter = DispatchTime.now()
    private var idle: DispatchSourceTimer?

    override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(interruption), name: AVAudioSession.interruptionNotification, object: nil)
        center.addObserver(self, selector: #selector(routeChanged), name: AVAudioSession.routeChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(reset), name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
    }

    deinit {
        idle?.cancel()
        if let output { AudioQueueDispose(output, true) }
    }

    /// The runner owns this bridge until after crate_machine_free.
    var callbacks: crate_audio_callbacks {
        crate_audio_callbacks(
            size: MemoryLayout<crate_audio_callbacks>.size,
            context: Unmanaged.passUnretained(self).toOpaque(),
            output: { context, samples, frames in
                guard let context, let samples, frames > 0 else { return }
                let bridge = Unmanaged<AudioBridge>.fromOpaque(context).takeUnretainedValue()
                if bridge.inbox.push(samples, frames: frames) {
                    // One wake per idle-to-audible transition. Allow Linux to
                    // fill the initial three buffers even on a fast route.
                    bridge.playback.asyncAfter(deadline: .now() + .milliseconds(30)) { [weak bridge] in
                        bridge?.startIfNeeded()
                    }
                }
            })
    }

    /// Called after crate_machine_free has joined the sound worker.
    func detach() {
        playback.async {
            self.close()
            self.interrupted = false
            self.retryAfter = .now()
        }
    }

    // MARK: - Playback queue

    private func startIfNeeded() {
        guard !interrupted, inbox.hasAudio else {
            if interrupted { inbox.clear() }
            return
        }
        guard output == nil else { return }
        guard DispatchTime.now() >= retryAfter else { inbox.clear(); return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            active = true
        } catch {
            return failed(error.localizedDescription)
        }
        var format = AudioStreamBasicDescription(
            mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
            mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
        let current = generation
        var made: AudioQueueRef?
        // Disposal is synchronous. Deliver callbacks on a different queue so
        // disposal never waits on playback itself. A returned buffer belongs
        // to its original queue only, even if its address is recycled.
        let status = AudioQueueNewOutputWithDispatchQueue(&made, &format, 0, returned) {
            [weak self] _, buffer in
            let returned = ReturnedBuffer(buffer: buffer)
            self?.playback.async { [weak self] in
                guard let self, self.generation == current, let output = self.output else { return }
                _ = self.fill(returned.buffer, on: output)
            }
        }
        guard status == noErr, let made else { return failed("create: \(status)") }
        output = made
        // Three 10 ms buffers. A short final block is padded with silence.
        for _ in 0..<3 {
            var buffer: AudioQueueBufferRef?
            let result = AudioQueueAllocateBuffer(made, 480 * 4, &buffer)
            guard result == noErr, let buffer else { return failed("allocate: \(result)") }
            guard fill(buffer, on: made) else { return }
        }
        let result = AudioQueueStart(made, nil)
        guard result == noErr else { return failed("start: \(result)") }
        let timer = DispatchSource.makeTimerSource(queue: playback)
        timer.schedule(deadline: .now() + 1, repeating: 0.5)
        timer.setEventHandler { [weak self] in
            guard let self, self.generation == current, self.inbox.isIdle else { return }
            self.close()
        }
        idle = timer
        timer.activate()
        route = Route(session)
        let ports = session.currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ", ")
        AppLog.write("audio: 48 kHz stereo on \(ports)")
    }

    private struct ReturnedBuffer: @unchecked Sendable {
        let buffer: AudioQueueBufferRef
    }

    private func fill(_ buffer: AudioQueueBufferRef, on queue: AudioQueueRef) -> Bool {
        let size = buffer.pointee.mAudioDataBytesCapacity
        inbox.read(into: buffer.pointee.mAudioData, bytes: Int(size))
        buffer.pointee.mAudioDataByteSize = size
        let result = AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
        if result != noErr { failed("enqueue: \(result)") }
        return result == noErr
    }

    private func failed(_ message: String) {
        AppLog.write("audio: playback unavailable (\(message))")
        retryAfter = .now() + 2
        close()
    }

    private func close(waitForSilence: Bool = false) {
        generation &+= 1
        idle?.cancel()
        idle = nil
        inbox.clear(waitForSilence: waitForSilence)
        if let output { AudioQueueDispose(output, true) }
        output = nil
        route = nil
        if active {
            active = false
            let session = AVAudioSession.sharedInstance()
            // The pairing overlay owns the session in moviePlayback mode.
            if session.mode == .default {
                try? session.setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
    }

    private struct Route: Equatable {
        let outputs: [String]
        let rate: Double

        init(_ session: AVAudioSession) {
            outputs = session.currentRoute.outputs.map(\.uid)
            rate = session.sampleRate
        }
    }

    @objc private func interruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        let options = AVAudioSession.InterruptionOptions(rawValue:
            note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
        playback.async {
            guard self.active || self.interrupted else { return }
            self.interrupted = type == .began
            self.active = false
            self.close(waitForSilence: type == .ended && !options.contains(.shouldResume))
        }
    }

    @objc private func routeChanged(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
              reason != .categoryChange else { return }
        let previous = note.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription
        let privatePorts: [AVAudioSession.Port] = [.headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP]
        let unplugged = reason == .oldDeviceUnavailable &&
            previous?.outputs.contains(where: { privatePorts.contains($0.portType) }) == true
        playback.async {
            self.retryAfter = .now()
            // Session activation can itself post route notifications. Keep
            // playing if the output and its sample rate did not change.
            guard let route = self.route, route != Route(.sharedInstance()) else { return }
            self.close(waitForSilence: unplugged)
        }
    }

    @objc private func reset() {
        playback.async {
            self.interrupted = false
            self.active = false
            self.retryAfter = .now()
            self.close()
        }
    }
}
