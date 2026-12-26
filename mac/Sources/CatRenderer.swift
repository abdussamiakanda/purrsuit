import AppKit
import Metal
import QuartzCore

/// Draws the cat on the GPU, into a window's layer or into an image.
final class CatRenderer {
    /// Size of the drawing area and where the cat stands in it, in local units.
    static let canvas = CGSize(width: 220, height: 180)
    static let origin = CGPoint(x: 110, y: 36)
    static let shared = CatRenderer()

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let noise: MTLTexture
    private static let tile: Float = 12     // pixels

    private init() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { fatalError("Purrsuit needs a Mac with Metal") }
        self.device = device
        self.queue = queue
        do {
            let library = try device.makeLibrary(source: catShader, options: nil)
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: "catVertex")
            d.fragmentFunction = library.makeFunction(name: "catFragment")
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try device.makeRenderPipelineState(descriptor: d)

            let n = MTLTextureDescriptor()
            n.textureType = .type3D
            n.pixelFormat = .r8Unorm
            (n.width, n.height, n.depth) = (64, 64, 64)
            n.usage = [.shaderRead, .shaderWrite]
            n.storageMode = .private
            let fill = try device.makeComputePipelineState(function: library.makeFunction(name: "catNoise")!)
            guard let texture = device.makeTexture(descriptor: n), let b = queue.makeCommandBuffer(), let e = b.makeComputeCommandEncoder() else { fatalError("Cat noise") }
            e.setComputePipelineState(fill)
            e.setTexture(texture, index: 0)
            e.dispatchThreads(MTLSize(width: 64, height: 64, depth: 64), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 8))
            e.endEncoding()
            b.commit()
            noise = texture
        } catch { fatalError("Cat shader: \(error)") }
    }

    private func encode(_ rig: Rig, to texture: MTLTexture, passes: Int = 1) -> MTLCommandBuffer? {
        guard let buffer = queue.makeCommandBuffer() else { return nil }
        for _ in 0..<passes {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].clearColor = MTLClearColor()
            pass.colorAttachments[0].storeAction = .store
            guard let e = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
            var tile = CatRenderer.tile
            let count = Int((Float(texture.width) / tile).rounded(.up) * (Float(texture.height) / tile).rounded(.up))
            e.setRenderPipelineState(pipeline)
            rig.data.withUnsafeBytes {
                e.setVertexBytes($0.baseAddress!, length: $0.count, index: 0)
                e.setFragmentBytes($0.baseAddress!, length: $0.count, index: 0)
            }
            e.setVertexBytes(&tile, length: 4, index: 1)
            e.setFragmentTexture(noise, index: 0)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
            e.endEncoding()
        }
        return buffer
    }

    /// GPU seconds per frame, averaged over enough frames for the chip to settle.
    func cost(of rig: Rig, size: CGSize) -> Double {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(size.width), height: Int(size.height), mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .private
        guard let texture = device.makeTexture(descriptor: d) else { return 0 }
        return (0..<5).compactMap { _ -> Double? in
            guard let b = encode(rig, to: texture, passes: 60) else { return nil }
            b.commit()
            b.waitUntilCompleted()
            return (b.gpuEndTime - b.gpuStartTime) / 60
        }.sorted()[2]
    }

    /// Presents together with the window's own movement, so the cat doesn't jitter.
    func draw(_ rig: Rig, in layer: CAMetalLayer) {
        guard let drawable = layer.nextDrawable(), let buffer = encode(rig, to: drawable.texture) else { return }
        buffer.commit()
        buffer.waitUntilScheduled()
        drawable.present()
    }

    func image(_ fig: Figure, _ particles: [Particle] = [], coat: Coat, zoom: Double, size: CGSize, ground: CGPoint) -> CGImage? {
        let w = Int(size.width), h = Int(size.height)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: d),
              let buffer = encode(Rig(fig, particles, coat: coat, zoom: zoom, ground: ground, size: size), to: texture) else { return nil }
        buffer.commit()
        buffer.waitUntilCompleted()
        if let error = buffer.error { print("GPU error:", error) }
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
              let bytes = c.data else { return nil }
        texture.getBytes(bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        return c.makeImage()
    }
}
