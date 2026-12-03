// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CrateEngine
import UIKit

/// GPU access is a property of the process, including while a worker is
/// creating a VM. UIKit's application notifications aggregate all scenes.
@MainActor
final class VMBackgroundRuntime: NSObject {
    var running = false { didSet { updateAudio() } }
    private var foreground = true
    private var drained = false
    private var deferred: [() -> Void] = []

    override init() {
        super.init()
        guard CrateHasHostGraphics() else { return }
        let notifications = NotificationCenter.default
        notifications.addObserver(self, selector: #selector(deactivate(_:)),
                                  name: UIApplication.willResignActiveNotification, object: nil)
        notifications.addObserver(self, selector: #selector(activate(_:)),
                                  name: UIApplication.didBecomeActiveNotification, object: nil)
        if UIApplication.shared.applicationState != .active { deactivate() }
    }

    /// Creating or destroying a driver may wait for permission to use the
    /// GPU. Never block the main thread waiting for its own next activation.
    func whenForeground(_ operation: @escaping () -> Void) {
        if foreground { operation() } else { deferred.append(operation) }
    }

    @objc private func deactivate(_ notification: Notification? = nil) {
        guard foreground else { return }
        foreground = false
        let status = CrateSetHostForeground(false)
        drained = status == CRATE_OK
        if !drained { AppLog.write("vm: background graphics: \(String(cString: crate_last_error()))") }
        updateAudio()
    }

    @objc private func activate(_ notification: Notification) {
        guard !foreground else { return }
        foreground = true
        drained = false
        _ = CrateSetHostForeground(true)
        updateAudio()
        let operations = deferred
        deferred.removeAll()
        for operation in operations { operation() }
    }

    private func updateAudio() {
        let enabled = UserDefaults.standard.bool(forKey: SettingsKey.backgroundVM)
        BackgroundAudio.shared.set(.vm, active: running && !foreground && drained && enabled)
    }
}
