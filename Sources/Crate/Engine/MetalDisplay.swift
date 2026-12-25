// SPDX-License-Identifier: MPL-2.0
import Foundation
import Metal
import QuartzCore
import CoreGraphics

// Leave room for lower refresh rates when the producer is quiet.
enum DisplayPacing {
    static func range(_ hz: Int) -> CAFrameRateRange {
        let rate = Float(hz)
        return CAFrameRateRange(minimum: 30, maximum: rate, preferred: rate)
    }

    static func immediate(hz: Int, external: Bool) -> Bool {
        hz >= 120 && !external
    }
}

/// A serial consumer waits for a drawable before taking the latest frame.
/// Only the transition from empty to occupied schedules work.
final class LatestFrame<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: Value?

    func offer(_ value: Value) -> Bool {
        let previous = lock.withLock {
            defer { pending = value }
            return pending
        }
        // Release the displaced surface outside the lock.
        return previous == nil
    }

    func take() -> Value? {
        lock.withLock {
            defer { pending = nil }
            return pending
        }
    }
}

enum DisplayPicture {
    case pixels(CGImage)
    case metal(MetalPicture)

    var size: CGSize {
        switch self {
        case .pixels(let image): CGSize(width: image.width, height: image.height)
        case .metal(let picture): picture.size
        }
    }
}

/// The GL producer has finished or supplied a Metal timeline event. This lease survives the display command,
/// including both consumers if an external screen is connected.
struct MetalPicture: @unchecked Sendable {
    struct Cursor {
        let origin: SIMD2<Int32>
        let texture: MTLTexture
        let pixels: Data
    }
    let surface: CrateSurface
    let cursor: Cursor?
    var size: CGSize { CGSize(width: surface.texture.width, height: surface.texture.height) }
}

final class MetalCompositor: @unchecked Sendable {
    static let shared = MetalCompositor()
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let opaquePipeline: MTLRenderPipelineState

    // The scanout's fourth byte can be undefined. Force opaque output even
    // for XRGB desktops. Cursor pixels arrive premultiplied, in RGBA order.
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    vertex float4 screenVertex(uint v [[vertex_id]]) {
        float2 p = float2((v << 1) & 2, v & 2);
        return float4(p * 2.0 - 1.0, 0, 1);
    }
    fragment half4 screenPixelOpaque(float4 pos [[position]],
        texture2d<half, access::read> screen [[texture(0)]]) {
        return half4(screen.read(uint2(pos.xy)).rgb, 1);
    }
    fragment half4 screenPixel(float4 pos [[position]],
        texture2d<half, access::read> screen [[texture(0)]],
        texture2d<half, access::read> cursor [[texture(1)]],
        constant int2 &origin [[buffer(0)]]) {
        uint2 pixel = uint2(pos.xy);
        half3 rgb = screen.read(pixel).rgb;
        int2 c = int2(pos.xy) - origin;
        if (all(c >= 0) && c.x < int(cursor.get_width()) && c.y < int(cursor.get_height())) {
            half4 sprite = cursor.read(uint2(c));
            rgb = sprite.rgb + rgb * (1.0h - sprite.a);
        }
        return half4(rgb, 1);
    }
    """

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let lib = try? device.makeLibrary(source: Self.source, options: nil) else { return nil }
        let vertex = lib.makeFunction(name: "screenVertex")
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vertex
        desc.fragmentFunction = lib.makeFunction(name: "screenPixel")
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        let opaqueDesc = MTLRenderPipelineDescriptor()
        opaqueDesc.vertexFunction = vertex
        opaqueDesc.fragmentFunction = lib.makeFunction(name: "screenPixelOpaque")
        opaqueDesc.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: desc),
              let opaquePipeline = try? device.makeRenderPipelineState(descriptor: opaqueDesc) else { return nil }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
        self.opaquePipeline = opaquePipeline
    }

    func cursor(x: Int32, y: Int32, width: Int, height: Int, bytes: UnsafePointer<UInt8>?,
                previous: MetalPicture.Cursor? = nil) -> MetalPicture.Cursor? {
        guard let bytes, width > 0, height > 0, width <= 512, height <= 512 else { return nil }
        let origin = SIMD2(max(-512, x), max(-512, y))
        let count = width * height * 4
        if let previous, previous.texture.width == width, previous.texture.height == height,
           previous.pixels.withUnsafeBytes({ memcmp($0.baseAddress!, bytes, count) == 0 }) {
            return .init(origin: origin, texture: previous.texture, pixels: previous.pixels)
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm,
            width: width, height: height, mipmapped: false)
        desc.storageMode = .shared
        desc.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: desc) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                        withBytes: bytes, bytesPerRow: width * 4)
        return .init(origin: origin, texture: texture, pixels: Data(bytes: bytes, count: count))
    }

    func draw(_ picture: MetalPicture, into output: MTLTexture) -> MTLCommandBuffer? {
        let source = picture.surface.texture
        guard source.width == output.width, source.height == output.height,
              let command = queue.makeCommandBuffer() else { return nil }
        if let event = picture.surface.readyEvent {
            command.encodeWaitForEvent(event, value: picture.surface.readyValue)
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = output
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        if let cursor = picture.cursor {
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentTexture(source, index: 0)
            encoder.setFragmentTexture(cursor.texture, index: 1)
            var origin = cursor.origin
            encoder.setFragmentBytes(&origin, length: MemoryLayout.size(ofValue: origin), index: 0)
        } else {
            encoder.setRenderPipelineState(opaquePipeline)
            encoder.setFragmentTexture(source, index: 0)
        }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        command.addCompletedHandler { [surface = picture.surface] _ in withExtendedLifetime(surface) {} }
        return command
    }

    /// Explicit screenshots only. Never on the normal presentation path.
    func snapshot(_ picture: MetalPicture) -> CGImage? {
        let w = picture.surface.texture.width, h = picture.surface.texture.height
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,
            width: w, height: h, mipmapped: false)
        desc.storageMode = .shared
        desc.usage = .renderTarget
        guard let output = device.makeTexture(descriptor: desc),
              let command = draw(picture, into: output) else { return nil }
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed,
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue |
                                        CGImageAlphaInfo.noneSkipFirst.rawValue),
              let data = context.data else { return nil }
        output.getBytes(data, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        return context.makeImage()
    }
}

/// The outer layer owns placement and the CPU fallback. nextDrawable can
/// wait for the compositor, so acquire it on a bounded presentation queue.
@MainActor
final class ScreenLayer {
    let layer = CALayer()
    // nextDrawable can return after the app has moved to the background.
    // Serialize only commit with suspension, never drawable acquisition.
    private final class Submissions: @unchecked Sendable {
        let lock = NSLock()
        var active = true
        var epoch: UInt64 = 0
        weak var last: MTLCommandBuffer?

        func setActive(_ value: Bool) {
            let drain = lock.withLock { () -> MTLCommandBuffer? in
                if active != value { epoch &+= 1 }
                active = value
                return value ? nil : last
            }
            drain?.waitUntilScheduled()
        }

        var ticket: UInt64? { lock.withLock { active ? epoch : nil } }
        func commit(_ command: MTLCommandBuffer, ticket: UInt64) -> Bool {
            lock.withLock {
                guard active && ticket == epoch else { return false }
                command.commit()
                last = command
                return true
            }
        }
    }
    private static let submissions = Submissions()
    static func setForeground(_ active: Bool) { submissions.setActive(active) }

    private struct DrawableSource: @unchecked Sendable {
        let layer: CAMetalLayer
    }
    private var metal: CAMetalLayer?
    private var pending: MetalPicture?
    private struct Draw: Sendable {
        let frame: MetalPicture
        let target: CGSize
        let ticket: UInt64
        let serial: UInt64
    }
    private var serial: UInt64 = 0
    private var mailbox = LatestFrame<Draw>()
    private let queue = DispatchQueue(label: "crate.present", qos: .userInteractive)
    var failed: (() -> Void)?

    func show(_ picture: DisplayPicture?) {
        guard case .metal(let frame) = picture, let compositor = MetalCompositor.shared else {
            pending = nil
            if metal != nil {
                _ = mailbox.take()
                mailbox = LatestFrame()
            }
            metal?.removeFromSuperlayer()
            metal = nil
            if case .pixels(let image) = picture { layer.contents = image } else { layer.contents = nil }
            return
        }
        if metal == nil {
            let surface = CAMetalLayer()
            surface.device = compositor.device
            surface.pixelFormat = .bgra8Unorm
            surface.isOpaque = true
            surface.framebufferOnly = true
            surface.maximumDrawableCount = 3
            surface.contentsGravity = layer.contentsGravity
            surface.frame = layer.bounds
            layer.addSublayer(surface)
            layer.contents = nil
            metal = surface
        }
        pending = frame
        drawNext()
    }

    func layout() {
        guard let metal else { return }
        let size = metal.drawableSize
        metal.frame = layer.bounds
        if metal.drawableSize != size { metal.drawableSize = size }
        drawNext()
    }

    private func drawNext() {
        let submissions = Self.submissions
        guard !layer.isHidden, !layer.bounds.isEmpty,
              let frame = pending, let surface = metal,
              let ticket = submissions.ticket,
              let compositor = MetalCompositor.shared else { return }
        pending = nil
        let target = frame.size
        if surface.drawableSize != target { surface.drawableSize = target }
        serial &+= 1
        let slot = mailbox
        guard slot.offer(Draw(frame: frame, target: target, ticket: ticket, serial: serial)) else { return }
        let source = DrawableSource(layer: surface)
        queue.async { [weak self] in
            autoreleasepool {
                // The layer's three drawables bound GPU work. A blocked acquire
                // owns no guest frame, so newer frames can still replace it.
                let next = source.layer.nextDrawable()
                guard let job = slot.take(), submissions.ticket == job.ticket else { return }
                let frame = job.frame, ticket = job.ticket, target = job.target
                if let drawable = next, drawable.texture.width != Int(target.width) ||
                    drawable.texture.height != Int(target.height) {
                    // Retry only the newest frame after a concurrent resize.
                    DispatchQueue.main.async {
                        guard let self, self.metal === source.layer, self.serial == job.serial,
                              self.pending == nil, submissions.ticket == ticket,
                              source.layer.drawableSize == target else { return }
                        self.pending = frame
                        self.drawNext()
                    }
                    return
                }
                guard let drawable = next,
                      let command = compositor.draw(frame, into: drawable.texture) else {
                    DispatchQueue.main.async {
                        guard submissions.ticket == ticket else { return }
                        self?.renderFailed(source.layer)
                    }
                    return
                }
                command.present(drawable)
                command.addCompletedHandler { [weak self] buffer in
                    guard buffer.status != .completed else { return }
                    DispatchQueue.main.async {
                        guard submissions.ticket == ticket else { return }
                        self?.renderFailed(source.layer)
                    }
                }
                _ = submissions.commit(command, ticket: ticket)
            }
        }
    }

    private func renderFailed(_ surface: CAMetalLayer) {
        if surface === metal && !layer.isHidden && !layer.bounds.isEmpty {
            pending = nil
            failed?()
        }
    }
}
