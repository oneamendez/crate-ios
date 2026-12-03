// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AVFoundation

/// Pairing and an opted-in background VM share the app's one audio session.
/// The last user releases it. iPadOS can interrupt playback and suspend us.
@MainActor
final class BackgroundAudio: NSObject {
    enum Use: Hashable { case pairing, vm }
    static let shared = BackgroundAudio()
    private var uses: Set<Use> = []
    private var engine: AVAudioEngine?
    private var interrupted = false
    // The final pairing card can still be floating after its silent loop ends.
    private var pairingPictureVisible = false

    private override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(interruption(_:)), name: AVAudioSession.interruptionNotification, object: nil)
        center.addObserver(self, selector: #selector(reset(_:)), name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
    }

    func beginPairing() {
        pairingPictureVisible = true
        set(.pairing, active: true)
    }

    func endPairing() {
        guard pairingPictureVisible else { return }
        set(.pairing, active: false)
        pairingPictureVisible = false
        releaseSessionIfUnused()
    }

    private func releaseSessionIfUnused() {
        if uses.isEmpty && !pairingPictureVisible {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func set(_ use: Use, active: Bool) {
        if active {
            guard uses.insert(use).inserted else { return }
            startIfNeeded()
        } else if uses.remove(use) != nil && uses.isEmpty {
            engine?.stop()
            engine = nil
            releaseSessionIfUnused()
        }
    }

    // Audio notifications can originate off-main. Ownership changes always
    // run on the main actor along with UIKit's foreground transitions.
    @objc nonisolated private func interruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
        Task { @MainActor in
            self.interrupted = type == .began
            if self.interrupted {
                self.engine?.stop()
                self.engine = nil
            } else if options.contains(.shouldResume) {
                self.startIfNeeded()
            }
        }
    }

    @objc nonisolated private func reset(_ note: Notification) {
        Task { @MainActor in
            self.engine = nil
            self.interrupted = false
            self.startIfNeeded()
        }
    }

    private func startIfNeeded() {
        guard !uses.isEmpty, !interrupted, engine == nil else { return }
        let audio = AVAudioEngine()
        let player = AVAudioPlayerNode()
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100),
              let channels = buffer.floatChannelData else { return }
        buffer.frameLength = buffer.frameCapacity
        for i in 0..<Int(format.channelCount) {
            channels[i].update(repeating: 0, count: Int(buffer.frameLength))
        }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
            try session.setActive(true)
            audio.attach(player)
            audio.connect(player, to: audio.mainMixerNode, format: format)
            player.scheduleBuffer(buffer, at: nil, options: .loops)
            try audio.start()
            player.play()
            engine = audio
        } catch {
            audio.stop()
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            AppLog.write("audio: background playback unavailable (\(error.localizedDescription))")
        }
    }
}
