// SPDX-License-Identifier: MPL-2.0
import CoreGraphics
import Foundation

/// Owned by DisplayBridge under its lock. Crate supplies the entire screen
/// during the callback, but only the dirty rectangle changed. Each slot tracks
/// the union of changes since its own last use, including cursor movement.
final class DisplayFrames {
    private final class Pixels {
        let address: UnsafeMutableRawPointer
        let size: Int
        init(_ count: Int) {
            size = count
            address = .allocate(byteCount: count, alignment: 64)
        }
        deinit { address.deallocate() }
    }
    private final class Slot {
        var pixels: Pixels
        var damage: CGRect
        init(width: Int, height: Int) {
            pixels = Pixels(width * height * 4)
            damage = CGRect(x: 0, y: 0, width: width, height: height)
        }
        // The data provider owns one strong reference until its final reader
        // (including a snapshot, external screen or a retained layer) lets go.
        var writable: Bool { isKnownUniquelyReferenced(&pixels) }
    }

    private let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private var slots: [Slot] = []
    private(set) var width = 0
    private(set) var height = 0
    private(set) var copiedBytes = 0
    private(set) var allocations = 0
    private(set) var frames = 0

    func releasePixels() {
        slots.removeAll()
        width = 0
        height = 0
    }

    func reset() {
        releasePixels()
        copiedBytes = 0
        allocations = 0
        frames = 0
    }

    func trim() {
        // Older images remain valid for Core Animation and any screenshots.
        if slots.count > 1 { slots.removeSubrange(1...) }
    }

    @discardableResult
    func take(source: UnsafeRawPointer, stride: Int, width w: Int, height h: Int,
              x: Int, y: Int, dirtyWidth: Int, dirtyHeight: Int) -> Bool {
        guard (1...16384).contains(w), (1...16384).contains(h),
              stride >= 4 * w, stride <= Int(UInt32.max) else { return false }
        if width != w || height != h {
            slots.removeAll()
            width = w
            height = h
        }
        if !slots.isEmpty {
            guard x >= 0, y >= 0, x < w, y < h, dirtyWidth > 0, dirtyHeight > 0 else { return false }
            let change = CGRect(x: x, y: y, width: min(dirtyWidth, w - x), height: min(dirtyHeight, h - y))
            for slot in slots { slot.damage = slot.damage.union(change) }
        }
        if let index = slots.firstIndex(where: { $0.writable }) {
            if index != 0 { slots.insert(slots.remove(at: index), at: 0) }
        } else {
            // Keep at most three slots in the cache. Never block the GPU
            // waiting for an old image pinned by a screenshot to be released.
            if slots.count >= 3 { slots.removeLast() }
            slots.insert(Slot(width: w, height: h), at: 0)
            allocations += 1
        }
        let slot = slots[0]
        let rect = slot.damage
        let rowBytes = Int(rect.width) * 4
        let offset = Int(rect.minX) * 4
        let start = Int(rect.minY)
        let rows = Int(rect.height)
        let output = slot.pixels.address
        if rowBytes == 4 * w && stride == rowBytes {
            let at = start * rowBytes
            output.advanced(by: at).copyMemory(from: source.advanced(by: at), byteCount: rows * rowBytes)
        } else {
            for row in start..<(start + rows) {
                output.advanced(by: row * w * 4 + offset).copyMemory(
                    from: source.advanced(by: row * stride + offset), byteCount: rowBytes)
            }
        }
        copiedBytes += rows * rowBytes
        frames += 1
        slot.damage = .null
        return true
    }

    func image() -> CGImage? {
        guard let pixels = slots.first?.pixels else { return nil }
        let retained = Unmanaged.passRetained(pixels)
        guard let provider = CGDataProvider(dataInfo: retained.toOpaque(),
                                           data: pixels.address, size: pixels.size,
                                           releaseData: { info, _, _ in
            if let info { Unmanaged<Pixels>.fromOpaque(info).release() }
        }) else {
            retained.release()
            return nil
        }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
