// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Throttle immediately. Wait for ten seconds of cooler readings to avoid
/// sending a stream of display hotplug events around a thermal boundary.
struct ThermalLimit {
    private(set) var level = 0
    private var coolingSince: TimeInterval?

    mutating func update(_ reading: Int, now: TimeInterval) {
        if reading >= level {
            level = reading
            coolingSince = nil
        } else if let since = coolingSince {
            if now - since >= 10 {
                level = reading
                coolingSince = nil
            }
        } else {
            coolingSince = now
        }
    }
}

enum WorkerPriority { case utility, normal, initiated }

struct RuntimeBudget: Equatable {
    let refreshHz: Int
    let priority: WorkerPriority

    init(thermal: Int, lowPower: Bool, memory: GuestPressure, highRefresh: Bool,
         foreground: Bool, recentInput: Bool) {
        let throttle = lowPower || thermal >= 2 || memory.criticalPressure
        let constrained = thermal >= 1 || memory.level != .normal
        refreshHz = throttle ? 30 : (highRefresh && !constrained ? 120 : 60)
        if !foreground || throttle {
            priority = .utility
        } else {
            priority = recentInput && !constrained ? .initiated : .normal
        }
    }
}
