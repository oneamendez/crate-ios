// SPDX-License-Identifier: MPL-2.0
import Foundation

@main struct RuntimeBudgetTests {
    static func main() {
        var limit = ThermalLimit()
        var memory = GuestPressure()
        func policy(_ thermal: Int, lowPower: Bool = false, high: Bool = true,
                    foreground: Bool = true, input: Bool = true) -> RuntimeBudget {
            RuntimeBudget(thermal: thermal, lowPower: lowPower, memory: memory, highRefresh: high,
                          foreground: foreground, recentInput: input)
        }
        precondition(policy(0, high: false).refreshHz == 60)
        precondition(policy(0).refreshHz == 120 && policy(0).priority == .initiated)
        precondition(policy(0, input: false).priority == .normal)
        precondition(policy(0, foreground: false).priority == .utility)
        precondition(policy(1).refreshHz == 60 && policy(1).priority == .normal)
        precondition(policy(2).refreshHz == 30 && policy(3).priority == .utility)
        precondition(policy(0, lowPower: true).refreshHz == 30)
        limit.update(2, now: 0)
        limit.update(0, now: 1)
        limit.update(2, now: 9)
        limit.update(0, now: 10)
        limit.update(0, now: 19.9)
        precondition(policy(limit.level).refreshHz == 30)
        limit.update(0, now: 20)
        precondition(policy(limit.level).refreshHz == 120)
        memory.update(availableMiB: 1200, warning: true)
        precondition(policy(0).refreshHz == 60 && policy(0).priority == .normal)
        memory.update(availableMiB: 200)
        precondition(policy(0).refreshHz == 30 && policy(0).priority == .utility)
        print("Power, thermal hysteresis, guest refresh and worker priority passed.")
        let split4 = GuestMemory.dynamicSplit(totalMiB: 4096, allowDynamic: true)
        precondition(split4.baseMiB == 2048 && split4.dynamicMiB == 2048)
        let split5 = GuestMemory.dynamicSplit(totalMiB: 5120, allowDynamic: true)
        precondition(split5.baseMiB == 2048 && split5.dynamicMiB == 3072)
        let splitOdd = GuestMemory.dynamicSplit(totalMiB: 4350, allowDynamic: true)
        precondition(splitOdd.dynamicMiB == 2176 && splitOdd.baseMiB == 2174)
        let splitOff = GuestMemory.dynamicSplit(totalMiB: 4096, allowDynamic: false)
        precondition(splitOff.baseMiB == 4096 && splitOff.dynamicMiB == 0)
        let splitSmall = GuestMemory.dynamicSplit(totalMiB: 2048, allowDynamic: true)
        precondition(splitSmall.baseMiB == 2048 && splitSmall.dynamicMiB == 0)
        var pressure = GuestPressure()
        pressure.update(availableMiB: 1610)
        precondition(pressure.level == .normal)
        pressure.update(availableMiB: 1325, warning: true)
        precondition(pressure.level == .low && !pressure.criticalPressure)
        for mb in [1331, 1279, 1231, 998, 840, 690, 660] {
            pressure.update(availableMiB: mb)
            precondition(pressure.level == .low)
        }
        for mb in [488, 367, 351, 102] {
            pressure.update(availableMiB: mb)
            precondition(pressure.level == .critical && pressure.criticalPressure)
        }
        for _ in 0..<9 { pressure.update(availableMiB: 1800) }
        precondition(pressure.level == .low)
        pressure.update(availableMiB: 1800)
        precondition(pressure.level == .normal)
        var replay = GuestPressure()
        replay.update(availableMiB: 1331, warning: true)
        for mb in [1330, 948, 918, 863, 989, 991, 997, 964, 996, 928, 937] {
            replay.update(availableMiB: mb)
            precondition(replay.level == .low && !replay.criticalPressure)
        }
        replay.update(availableMiB: 512)
        for mb in [910, 910, 875, 896, 901, 920, 930] {
            replay.update(availableMiB: mb)
            precondition(replay.criticalPressure)
        }
        replay.update(availableMiB: 940)
        precondition(!replay.criticalPressure && replay.level == .low)
        print("Memory budget and pressure transitions passed.")
        var balloon = BalloonController(guestMiB: 4096)
        precondition(balloon.update(availableMiB: nil, actualMiB: 0) == nil)
        precondition(balloon.update(availableMiB: 896, actualMiB: 0) == 128 << 20)
        precondition(balloon.update(availableMiB: 450, actualMiB: 32) == nil)
        precondition(balloon.update(availableMiB: 256, actualMiB: 128) == 640 << 20)
        precondition(balloon.update(availableMiB: 1800, actualMiB: 640, warning: true) == 896 << 20)
        precondition(balloon.update(availableMiB: 102, actualMiB: 896) == 1024 << 20)
        precondition(balloon.update(availableMiB: 102, actualMiB: 1024) == nil)
        for mb in [1320, 1520, 1600, 1500, 1279, 1160, 897] {
            precondition(balloon.update(availableMiB: mb, actualMiB: 1024) == nil)
        }
        for target in stride(from: 896, through: 0, by: -128) {
            for _ in 0..<4 { precondition(balloon.update(availableMiB: 1280, actualMiB: target + 128) == nil) }
            precondition(balloon.update(availableMiB: 1280, actualMiB: target + 128) == UInt64(target) << 20)
        }
        var tiny = BalloonController(guestMiB: 512)
        precondition(tiny.update(availableMiB: 5, actualMiB: 0, warning: true) == nil)
        var small = BalloonController(guestMiB: 600)
        precondition(small.update(availableMiB: 5, actualMiB: 0) == 88 << 20)
        // Replay the burst on the iPhone when the keyboard closed in Chrome.
        var burst = BalloonController(guestMiB: 4096)
        precondition(burst.update(availableMiB: 1328, actualMiB: 0, warning: true, uptime: 119.240) == 256 << 20)
        for time in [119.262, 119.281, 119.282, 119.283, 119.284, 119.322, 119.342, 119.352,
                     119.806, 121.519, 121.698] {
            precondition(burst.update(availableMiB: 1325, actualMiB: 256, warning: true, uptime: time) == nil)
        }
        precondition(burst.update(availableMiB: 850, actualMiB: 256, uptime: 122) == 384 << 20)
        precondition(burst.update(availableMiB: 1328, actualMiB: 384, warning: true, uptime: 124.241) == 640 << 20)
        precondition(burst.update(availableMiB: 512, actualMiB: 640, warning: true, uptime: 124.242) == 896 << 20)
        // Warning-floor calibration: a warning at 1325 raises the recovery floor
        // to 1581 MiB so 1455 and 1522 do not deflate into another warning.
        var calibrated = BalloonController(guestMiB: 4096)
        precondition(calibrated.update(availableMiB: 1325, actualMiB: 0, warning: true, uptime: 10) == 256 << 20)
        for mb in [1455, 1522] {
            for i in 0..<6 {
                precondition(calibrated.update(availableMiB: mb, actualMiB: 256, uptime: 20 + Double(i)) == nil)
            }
        }
        for i in 0..<4 {
            precondition(calibrated.update(availableMiB: 1581, actualMiB: 256, uptime: 40 + Double(i)) == nil)
        }
        precondition(calibrated.update(availableMiB: 1581, actualMiB: 256, uptime: 44) == 128 << 20)
        // DynamicMemoryController: waits for guest plug, shrinks in 256 MiB steps
        // (512 MiB critical), coalesces warnings, recovers after 8 healthy samples.
        var dyn = DynamicMemoryController(maxMiB: 2048)
        precondition(!dyn.isActive && dyn.update(availableMiB: 700, pluggedMiB: 0, warning: true, uptime: 1) == nil)
        precondition(dyn.update(availableMiB: 1325, pluggedMiB: 2048, warning: true, uptime: 10) == 1792 << 20)
        precondition(dyn.isActive)
        precondition(dyn.update(availableMiB: 1325, pluggedMiB: 1792, warning: true, uptime: 11) == nil)
        precondition(dyn.update(availableMiB: 500, pluggedMiB: 1792, warning: true, uptime: 12) == 1280 << 20)
        precondition(dyn.update(availableMiB: 800, pluggedMiB: 1792, uptime: 13) == nil) // wait for guest unplug
        for i in 0..<8 {
            precondition(dyn.update(availableMiB: 1500, pluggedMiB: 1280, uptime: 20 + Double(i)) == nil)
        }
        for i in 0..<7 {
            precondition(dyn.update(availableMiB: 1581, pluggedMiB: 1280, uptime: 30 + Double(i)) == nil)
        }
        precondition(dyn.update(availableMiB: 1581, pluggedMiB: 1280, uptime: 37) == 1536 << 20)
        print("Repeated memory warnings coalesced, low and critical readings still handled.")
        print("Memory balloon limits, guest feedback and recovery passed.")
    }
}
