import Metal
import os
import Synchronization

/// Draws scenes as instances of rectangles and of names.
/// It may be used on any thread.
///
/// The target is sRGB: colours are linear and premultiplied up to the blending, and a hex colour of
/// the theme reaches the screen as that value.
final class RollRenderer: Sendable {

    enum Failure: Error {
        case noDevice, noCommandQueue, noFunction
    }

    static let pixelFormat = MTLPixelFormat.bgra8Unorm_srgb

    /// As the shader reads them.
    private struct Uniforms {
        let size: SIMD2<Float>
        let scale: Float
        let dim: Float
        var part: Float = 0
    }

    /// What all renderers of a device share.
    fileprivate final class Shared: Sendable {
        let queue: any MTLCommandQueue
        let pipeline: any MTLRenderPipelineState
        let namePipeline: any MTLRenderPipelineState
        private let device: any MTLDevice
        /// By their scale.
        private let names = Mutex<[CGFloat: NameTexture]>([:])

        init(_ device: any MTLDevice, source: String) throws {
            guard let queue = device.makeCommandQueue() else { throw Failure.noCommandQueue }
            let library = try device.makeLibrary(source: source, options: nil)
            guard let vertex = library.makeFunction(name: Shaders.vertexFunction),
                  let fragment = library.makeFunction(name: Shaders.fragmentFunction),
                  let nameFragment = library.makeFunction(name: Shaders.nameFragmentFunction)
            else { throw Failure.noFunction }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = vertex
            descriptor.fragmentFunction = fragment
            let attachment = descriptor.colorAttachments[0]!
            attachment.pixelFormat = pixelFormat
            attachment.isBlendingEnabled = true
            attachment.sourceRGBBlendFactor = .one
            attachment.sourceAlphaBlendFactor = .one
            attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
            attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            self.queue = queue
            self.device = device
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
            descriptor.fragmentFunction = nameFragment
            namePipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        }

        func names(scale: CGFloat) -> NameTexture? {
            names.withLock { names in
                if let known = names[scale] { return known }
                let new = NameAtlas.texture(device, scale: scale).map(NameTexture.init)
                names[scale] = new
                return new
            }
        }
    }

    let commandQueue: any MTLCommandQueue
    let pipeline: any MTLRenderPipelineState
    let device: any MTLDevice
    private let shared: Shared
    private let buffers = BufferPool()

    /// The first renderer of a device compiles the shader. Throws when it does not compile, or
    /// there is no device.
    init(device: (any MTLDevice)?, source: String = Shaders.source, pipelines: RollPipelines = .shared) throws {
        guard let device else { throw Failure.noDevice }
        shared = try pipelines.shared(device, source: source)
        self.device = device
        commandQueue = shared.queue
        pipeline = shared.pipeline
    }

    /// The instance buffers kept for later frames.
    var bufferCount: Int { buffers.count }

    /// Draws a frame over all of the texture, which must have `pixelFormat`.
    func draw(_ scene: RollScene, into texture: any MTLTexture, commandBuffer: any MTLCommandBuffer) {
        guard texture.pixelFormat == Self.pixelFormat else { return }
        let pass = MTLRenderPassDescriptor()
        let attachment = pass.colorAttachments[0]!
        attachment.texture = texture
        attachment.loadAction = .clear
        attachment.storeAction = .store
        let background = SIMD4<Double>(scene.background)
        attachment.clearColor = MTLClearColor(red: background.x, green: background.y, blue: background.z, alpha: background.w)
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        defer { encoder.endEncoding() }

        let layers = scene.layers
        let count = layers.reduce(0) { $0 + $1.count }
        let stride = MemoryLayout<RectInstance>.stride
        guard count > 0, scene.size.width > 0, scene.size.height > 0,
              let buffer = buffers.take(length: count * stride, device) else { return }
        let contents = buffer.metal.contents()
        commandBuffer.addCompletedHandler { [buffers] _ in buffers.giveBack(buffer) }
        var ranges: [(first: Int, count: Int)] = []
        var offset = 0
        for layer in layers {
            ranges.append((offset / stride, layer.count))
            layer.withUnsafeBytes { bytes in
                guard let start = bytes.baseAddress else { return }
                contents.advanced(by: offset).copyMemory(from: start, byteCount: bytes.count)
                offset += bytes.count
            }
        }

        var uniforms = Uniforms(
            size: SIMD2(Float(scene.size.width), Float(scene.size.height)), scale: Float(scene.scale), dim: scene.dim
        )
        encoder.setVertexBuffer(buffer.metal, offset: 0, index: 0)
        for pass in RollScene.passes where ranges[pass.layer].count > 0 {
            uniforms.part = pass.part.rawValue
            if pass.part == .name {
                guard let names = shared.names(scale: scene.scale) else { continue }
                encoder.setFragmentTexture(names.metal, index: 0)
            }
            encoder.setRenderPipelineState(pass.part == .name ? shared.namePipeline : pipeline)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawPrimitives(
                type: .triangleStrip, vertexStart: 0, vertexCount: 4,
                instanceCount: ranges[pass.layer].count, baseInstance: ranges[pass.layer].first
            )
        }
    }
}

/// What was prepared for each device, also that it failed: it is not tried again for each view.
final class RollPipelines: Sendable {

    private struct Key: Hashable {
        let device: UInt64
        let source: String
    }

    private static let logger = Logger(subsystem: "MidiWatch", category: "Renderer")

    static let shared = RollPipelines { error in
        logger.error("the Metal pipeline could not be made: \(String(describing: error), privacy: .public)")
    }

    private let cache = Mutex<[Key: Result<RollRenderer.Shared, any Error>]>([:])
    private let log: @Sendable (any Error) -> Void

    /// `log` is called once for each failure.
    init(log: @escaping @Sendable (any Error) -> Void) {
        self.log = log
    }

    /// How often something was prepared; for tests.
    var attempts: Int { cache.withLock { $0.count } }

    fileprivate func shared(_ device: any MTLDevice, source: String) throws -> RollRenderer.Shared {
        let key = Key(device: device.registryID, source: source)
        let (result, isNew) = cache.withLock { cache in
            if let known = cache[key] { return (known, false) }
            let new = Result { try RollRenderer.Shared(device, source: source) }
            cache[key] = new
            return (new, true)
        }
        if isNew, case .failure(let error) = result { log(error) }
        return try result.get()
    }
}

/// `@unchecked`: it is only read once it is made.
private struct NameTexture: @unchecked Sendable {
    let metal: any MTLTexture
}

/// `@unchecked`: the pool hands a buffer to one frame at a time, and only that frame touches it.
private struct InstanceBuffer: @unchecked Sendable {
    let metal: any MTLBuffer
}

/// The instance buffers that no frame in flight uses.
private final class BufferPool: Sendable {

    /// As many as frames are in flight.
    private static let limit = 3
    private static let minimumLength = 1 << 14

    private let free = Mutex<[InstanceBuffer]>([])

    var count: Int { free.withLock { $0.count } }

    /// A buffer that is too small makes way for a larger one.
    func take(length: Int, _ device: any MTLDevice) -> InstanceBuffer? {
        if let buffer = free.withLock({ $0.popLast() }), buffer.metal.length >= length { return buffer }
        var size = Self.minimumLength
        while size < length { size *= 2 }
        return device.makeBuffer(length: size, options: .storageModeShared).map(InstanceBuffer.init)
    }

    func giveBack(_ buffer: InstanceBuffer) {
        free.withLock { if $0.count < Self.limit { $0.append(buffer) } }
    }
}
