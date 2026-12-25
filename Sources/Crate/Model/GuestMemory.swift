// SPDX-License-Identifier: MPL-2.0
import Foundation

enum GuestMemory {
    /// Splits guest RAM into fixed boot RAM and a 128 MiB-aligned virtio-mem
    /// region so 2 MiB unplugs can reclaim complete 16 KiB host pages.
    static func dynamicSplit(totalMiB: Int, allowDynamic: Bool) -> (baseMiB: Int, dynamicMiB: Int) {
        guard allowDynamic, totalMiB >= 2048 + 128 else { return (totalMiB, 0) }
        let dynamicMiB = ((totalMiB - 2048) / 128) * 128
        let baseMiB = (totalMiB - dynamicMiB) / 2 * 2
        return (baseMiB, dynamicMiB)
    }
}

/// Sampled once per second. Keep reporting pressure while the balloon is
/// reclaiming pages. Display throttling has a separate
/// threshold so a transient warning cannot throttle a whole boot.
struct GuestPressure {
    enum Level { case normal, low, critical }
    private(set) var level: Level = .normal
    private(set) var criticalPressure = false
    private var recovered = 0
    private var healthy = 0

    mutating func update(availableMiB: Int?, warning: Bool = false) {
        if (availableMiB ?? (warning ? 0 : Int.max)) <= 512 {
            criticalPressure = true
            recovered = 0
        } else if criticalPressure {
            recovered = !warning && (availableMiB ?? 0) >= 896 ? recovered + 1 : 0
            if recovered >= 5 { criticalPressure = false; recovered = 0 }
        }
        if let free = availableMiB, free <= 512 {
            level = .critical
            healthy = 0
        } else if warning || (availableMiB ?? Int.max) <= 896 {
            level = .low
            healthy = 0
        } else if level != .normal {
            if level == .critical { level = .low }
            healthy = (availableMiB ?? 1280) >= 1280 ? healthy + 1 : 0
            if healthy >= 10 { level = .normal; healthy = 0 }
        }
    }
}

/// Absolute targets, in MiB. A guest may refuse to give up pages (or take
/// them back on OOM). Do not pile more requests on a stalled driver.
struct BalloonController {
    private let ceiling: Int
    private var healthy = 0
    private var warningFloor = 0
    private var lastWarningRequest: TimeInterval?
    private(set) var targetMiB = 0

    init(guestMiB: Int) {
        // Limit guest pressure even if the host's GPU keeps growing.
        ceiling = max(0, min(guestMiB / 4, guestMiB - 512))
    }

    mutating func update(availableMiB: Int?, actualMiB: Int, warning: Bool = false,
                         uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> UInt64? {
        guard ceiling > 0 else { return nil }
        let previous = targetMiB
        if warning, let free = availableMiB, (896...1600).contains(free) {
            warningFloor = max(warningFloor, min(free + 256, 1792))
        }
        if warning || (availableMiB ?? Int.max) <= 896 {
            healthy = 0
            guard actualMiB >= previous else { return nil }
            let free = availableMiB ?? 512
            // A resize can deliver many UIKit warnings within one second.
            // Linux can acknowledge each request before iOS updates its
            // accounting. Let the one-second budget samples keep responding
            // to real pressure, and never delay a critical reading.
            if warning, free > 512, let lastWarningRequest, uptime - lastWarningRequest < 5 {
                return nil
            }
            let step = warning || free <= 512 ? max(256, 768 - free) : 128
            targetMiB = min(ceiling, previous + step)
            if warning, targetMiB > previous { lastWarningRequest = uptime }
        } else {
            let recovery = max(1280, warningFloor)
            healthy = (availableMiB ?? 0) >= recovery ? min(5, healthy + 1) : 0
            if healthy == 5 && previous > 0 {
                healthy = 0
                targetMiB = max(0, previous - 128)
            }
        }
        return targetMiB == previous ? nil : UInt64(targetMiB) << 20
    }
}

/// Absolute plugged-memory targets (in MiB) for a `virtio-mem` region.
/// Becomes active only after the guest reports plugged blocks.
struct DynamicMemoryController {
    let maxMiB: Int
    private(set) var targetMiB: Int
    private(set) var isActive = false
    private var healthy = 0
    private var warningFloor = 0
    private var lastWarningRequest: TimeInterval?

    init(maxMiB: Int) {
        self.maxMiB = max(0, maxMiB / 2 * 2)
        self.targetMiB = self.maxMiB
    }

    mutating func update(availableMiB: Int?, pluggedMiB: Int, warning: Bool = false,
                         uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> UInt64? {
        if pluggedMiB > 0 { isActive = true }
        guard maxMiB > 0, isActive else { return nil }
        let previous = targetMiB
        if warning, let free = availableMiB, (896...1600).contains(free) {
            warningFloor = max(warningFloor, min(free + 256, 1792))
        }
        if warning || (availableMiB ?? Int.max) <= 896 {
            healthy = 0
            let free = availableMiB ?? 512
            guard pluggedMiB <= previous + 128 || free <= 512 else { return nil }
            if warning, free > 512, let lastWarningRequest, uptime - lastWarningRequest < 5 {
                return nil
            }
            let step = free <= 512 ? 512 : 256
            targetMiB = max(0, min(previous, pluggedMiB) - step) / 2 * 2
            if warning, targetMiB < previous { lastWarningRequest = uptime }
        } else {
            let recovery = max(1408, warningFloor)
            healthy = (availableMiB ?? 0) >= recovery ? min(8, healthy + 1) : 0
            if healthy == 8 && previous < maxMiB {
                healthy = 0
                targetMiB = min(maxMiB, previous + 256)
            }
        }
        return targetMiB == previous ? nil : UInt64(targetMiB) << 20
    }
}
