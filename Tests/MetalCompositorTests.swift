// SPDX-License-Identifier: MPL-2.0
import Metal
import Foundation

private final class Fixture: CrateSurface {
    var source: MTLTexture!
    override var texture: MTLTexture { source }
}

@main enum TestCompositor {
    static func main() {
        let fast = DisplayPacing.range(120)
        precondition(fast.minimum == 30 && fast.maximum == 120 && fast.preferred == 120)
        precondition(DisplayPacing.range(60).maximum == 60 && DisplayPacing.range(30).maximum == 30)
        precondition(DisplayPacing.immediate(hz: 120, external: false))
        precondition(!DisplayPacing.immediate(hz: 60, external: false))
        precondition(!DisplayPacing.immediate(hz: 120, external: true))
        let latest = LatestFrame<Int>()
        precondition(latest.offer(1) && !latest.offer(2))
        precondition(latest.take() == 2 && latest.take() == nil)
        precondition(latest.offer(3) && latest.take() == 3)
        guard let renderer = MetalCompositor.shared else { fatalError("Metal shader or pipeline failed") }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 2, height: 2, mipmapped: false)
        desc.storageMode = .shared
        desc.usage = [.shaderRead, .renderTarget]
        let lease = Fixture()
        lease.source = renderer.device.makeTexture(descriptor: desc)!
        let source: [UInt32] = [0x00ff0000, 0x0000ff00, 0x000000ff, 0x00888888]
        source.withUnsafeBytes {
            lease.source.replace(region: MTLRegionMake2D(0, 0, 2, 2), mipmapLevel: 0,
                                 withBytes: $0.baseAddress!, bytesPerRow: 8)
        }
        let sprite: [UInt8] = [0, 0, 0, 0, 128, 0, 0, 128]
        let cursor = sprite.withUnsafeBufferPointer {
            renderer.cursor(x: -1, y: 1, width: 2, height: 1, bytes: $0.baseAddress!)
        }
        let moved = renderer.cursor(x: 4, y: 4, width: 2, height: 1, bytes: sprite, previous: cursor)
        precondition(moved?.texture === cursor?.texture && moved?.origin == SIMD2<Int32>(4, 4))
        let changed = renderer.cursor(x: 4, y: 4, width: 2, height: 1, bytes: [UInt8](repeating: 0, count: 8), previous: moved)
        precondition(changed?.texture !== moved?.texture)
        let picture = MetalPicture(surface: lease, cursor: cursor)
        let target = renderer.device.makeTexture(descriptor: desc)!
        let command = renderer.draw(picture, into: target)!
        command.commit()
        command.waitUntilCompleted()
        precondition(command.status == .completed)
        var out = [UInt32](repeating: 0, count: 4)
        target.getBytes(&out, bytesPerRow: 8, from: MTLRegionMake2D(0, 0, 2, 2), mipmapLevel: 0)
        precondition(out == [0xffff0000, 0xff00ff00, 0xff80007f, 0xff888888], String(describing: out))
        let noCursor = renderer.draw(MetalPicture(surface: lease, cursor: nil), into: target)!
        noCursor.commit()
        noCursor.waitUntilCompleted()
        precondition(noCursor.status == .completed)
        target.getBytes(&out, bytesPerRow: 8, from: MTLRegionMake2D(0, 0, 2, 2), mipmapLevel: 0)
        precondition(out == source.map { $0 | 0xff000000 })
        let shot = renderer.snapshot(picture)!
        precondition(shot.width == 2 && shot.height == 2)
        print("Metal compositing, opaque XRGB, clipped cursor and snapshot passed.")
    }
}
