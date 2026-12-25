// SPDX-License-Identifier: MPL-2.0
import CoreGraphics
import Foundation

@main struct DisplayFramesTests {
    static func main() {
        let queue = DisplayFrames()
        let w = 880, h = 1632, stride = 4 * w + 32
        let screen = UnsafeMutableRawPointer.allocate(byteCount: stride * h, alignment: 64)
        defer { screen.deallocate() }
        screen.initializeMemory(as: UInt8.self, repeating: 0, count: stride * h)
        func set(_ x: Int, _ y: Int, _ n: UInt8) {
            screen.storeBytes(of: n, toByteOffset: y * stride + 4 * x, as: UInt8.self)
        }
        func draw(_ x: Int, _ y: Int, _ dw: Int, _ dh: Int) {
            precondition(queue.take(source: screen, stride: stride, width: w, height: h,
                                    x: x, y: y, dirtyWidth: dw, dirtyHeight: dh))
        }
        func channel(_ image: CGImage, _ x: Int, _ y: Int) -> UInt8 {
            let data = image.dataProvider!.data!
            return withExtendedLifetime(data) { CFDataGetBytePtr(data)![y * image.bytesPerRow + 4 * x] }
        }
        precondition(queue.image() == nil)
        precondition(!queue.take(source: screen, stride: 2, width: w, height: h, x: 0, y: 0, dirtyWidth: w, dirtyHeight: h))
        set(w - 1, h - 1, 7)
        draw(1, 1, 1, 1)
        let first = queue.image()!
        precondition(channel(first, w - 1, h - 1) == 7)
        var showing: CGImage?
        for n in 1...120 {
            let x = n % 20
            set(x, 42, UInt8(n))
            draw(x, 42, 1, 1)
            let next = queue.image()!
            if let showing { precondition(channel(showing, x, 42) == UInt8(max(n-20, 0))) }
            showing = next
        }
        precondition(channel(first, 0, 42) == 0 && channel(showing!, 0, 42) == 120)
        precondition(channel(showing!, 19, 42) == 119 && channel(showing!, w - 1, h - 1) == 7)
        precondition(queue.allocations <= 3)
        let before = queue.copiedBytes
        for i in 0..<300 {
            let x = 80 + i % 100
            set(x, 100, UInt8(i % 256))
            draw(x, 100, 32, 32)
            showing = queue.image()
        }
        let bytes = queue.copiedBytes - before
        precondition(bytes < 4 * w * h)
        let original = (4 * w * h + 32 * 32 * 4) * 300
        print("300 cursor frames at 880×1632: \(bytes) Swift copy bytes vs \(original) with full-frame snapshots")
        precondition(channel(first, 80, 100) == 0)
        queue.trim()
        set(0, 0, 99)
        draw(0, 0, w, h)
        precondition(channel(showing!, 0, 0) == 0)
        let held = queue.image()!
        let other = queue.image()!
        set(0, 0, 120)
        draw(0, 0, w, h)
        precondition(channel(held, 0, 0) == 99 && channel(other, 0, 0) == 99)
        precondition(queue.take(source: screen, stride: stride, width: 32, height: 16,
                                x: 0, y: 0, dirtyWidth: 32, dirtyHeight: 16))
        precondition(queue.image()?.width == 32)
        queue.reset()
        precondition(queue.image() == nil && channel(held, 0, 0) == 99)
        print("Stride, dirty rectangles, immutable snapshots, two viewers, trimming and resizing passed.")
    }
}
