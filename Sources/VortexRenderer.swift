import AppKit
import MetalKit
import CoreVideo
import QuartzCore

/// The capture queue owns writes; Metal's drawing callback only reads a retained frame.
final class LatestFrame: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: CVPixelBuffer?

    func set(_ value: CVPixelBuffer) {
        lock.lock()
        buffer = value
        lock.unlock()
    }

    func get() -> CVPixelBuffer? {
        lock.lock()
        defer { lock.unlock() }
        return buffer
    }
}

struct VortexUniforms {
    var resolution: SIMD2<Float>
    var center: SIMD2<Float>
    var time: Float
    var radius: Float
    var strength: Float
    var composite: Float
    var deltaTime: Float = 1.0 / 60.0
    var resetHistory: Float = 0
    var effectKind: Float = 0
    var reliefStrength: Float = 0.60
    var vortex: SIMD4<Float> = SIMD4(1, 1, 1, 0.68)
    var ballShape: SIMD4<Float> = SIMD4(0.425, 0.7395, 5, 1)
    var ballFabric: SIMD4<Float> = SIMD4(1, 11, 1.45, 1.0 / 18.0)
    var ballSurface: SIMD4<Float> = SIMD4(1, 0.08, 1, 0.65)
}

enum VortexError: LocalizedError {
    case unavailable(String)
    var errorDescription: String? {
        switch self { case .unavailable(let message): return message }
    }
}

final class VortexRenderer: NSObject, MTKViewDelegate {
    let device: MTLDevice
    let frames = LatestFrame()
    let commandQueue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    private let presentationPipeline: MTLRenderPipelineState
    private var textureCache: CVMetalTextureCache!
    private var demoTexture: MTLTexture?
    private var previousTime: CFTimeInterval = CACurrentMediaTime()
    private var motion: VortexMotion
    private let composite: Bool
    private var flowTextures: [MTLTexture] = []
    private var historyIndex = 0
    private var historyReady = false
    var effect: DesktopEffect {
        didSet {
            if effect != oldValue { historyReady = false }
        }
    }
    var settings: EffectSettings {
        didSet { motion.configure(speed: settings.motionSpeed, bend: settings.motionBend) }
    }
    var reliefStrength: Float {
        get { settings.reliefStrength }
        set { settings.reliefStrength = min(1, max(0, newValue)) }
    }

    init(size: CGSize, demoImage: CGImage? = nil, effect: DesktopEffect = .vortex,
         reliefStrength: Float? = nil, settings: EffectSettings = .defaults) throws {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            throw VortexError.unavailable("这台 Mac 暂时无法使用 Metal 图形加速。")
        }
        self.device = device
        self.effect = effect
        var selectedSettings = settings.normalized()
        if let reliefStrength { selectedSettings.reliefStrength = min(1, max(0, reliefStrength)) }
        self.settings = selectedSettings
        commandQueue = queue
        motion = VortexMotion(size: SIMD2(Float(size.width), Float(size.height)),
            speedFactor: selectedSettings.motionSpeed, bendFactor: selectedSettings.motionBend)
        composite = demoImage != nil
        guard let url = Bundle.main.url(forResource: "Vortex", withExtension: "metal") else {
            throw VortexError.unavailable("找不到桌面特效着色器，请重新构建 App。")
        }
        let source = try String(contentsOf: url, encoding: .utf8)
        let library = try device.makeLibrary(source: source, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "vortexVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "flowFragment")
        descriptor.colorAttachments[0].pixelFormat = .rgba16Float
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        descriptor.fragmentFunction = library.makeFunction(name: "presentFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        presentationPipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        super.init()
        let result = CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &textureCache)
        guard result == kCVReturnSuccess else {
            throw VortexError.unavailable("无法创建屏幕画面的 GPU 纹理缓存。")
        }
        if let image = demoImage {
            demoTexture = try MTKTextureLoader(device: device).newTexture(cgImage: image, options: [
                .SRGB: false, .origin: MTKTextureLoader.Origin.topLeft
            ])
        }
    }

    func makeView(frame: CGRect) -> MTKView {
        let view = MTKView(frame: frame, device: device)
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColorMake(0, 0, 0, 0)
        view.framebufferOnly = true
        view.preferredFramesPerSecond = 60
        view.isPaused = false
        view.enableSetNeedsDisplay = false
        view.autoResizeDrawable = true
        view.autoresizingMask = [.width, .height]
        view.wantsLayer = true
        if let layer = view.layer as? CAMetalLayer {
            layer.isOpaque = composite
            layer.backgroundColor = NSColor.clear.cgColor
            layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
            layer.presentsWithTransaction = false
        }
        view.delegate = self
        return view
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let deltaTime = max(0, min(Float(now - previousTime), 0.05))
        motion.step(deltaTime)
        previousTime = now

        let pixelBuffer = frames.get()
        var wrappedTexture: CVMetalTexture?
        var input = demoTexture
        if let pixelBuffer {
            let result = CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, textureCache,
                pixelBuffer, nil, .bgra8Unorm, CVPixelBufferGetWidth(pixelBuffer),
                CVPixelBufferGetHeight(pixelBuffer), 0, &wrappedTexture)
            if result == kCVReturnSuccess, let wrappedTexture {
                input = CVMetalTextureGetTexture(wrappedTexture)
            }
        }
        guard let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let commands = commandQueue.makeCommandBuffer() else { return }
        var uniforms = makeUniforms(time: motion.age, center: motion.center,
            strength: min(motion.age / 0.85, 1), deltaTime: deltaTime)
        var effect: MTLTexture?
        if input != nil {
            effect = try? encodeFlow(commands, uniforms: &uniforms)
        }
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        if let input, let effect {
            encodePresentation(encoder, desktop: input, effect: effect, uniforms: &uniforms)
        }
        encoder.endEncoding()
        // ScreenCaptureKit may recycle IOSurfaces once references are released.
        commands.addCompletedHandler { _ in
            withExtendedLifetime(pixelBuffer) {}
            withExtendedLifetime(wrappedTexture) {}
        }
        commands.present(drawable)
        commands.commit()
    }

    private func makeUniforms(time: Float, center: SIMD2<Float>? = nil, strength: Float = 1,
                              deltaTime: Float = 0, compositeOverride: Float? = nil) -> VortexUniforms {
        var result = VortexUniforms(resolution: motion.size, center: center ?? motion.size * SIMD2(0.56, 0.48),
            time: time, radius: motion.radius * (effect == .vortex ? settings.vortexSize : 1),
            strength: strength, composite: compositeOverride ?? (composite ? 1 : 0), deltaTime: deltaTime,
            effectKind: Float(effect.rawValue), reliefStrength: settings.reliefStrength)
        result.vortex = SIMD4(settings.vortexSpin, settings.vortexPull, settings.vortexRecovery, settings.vortexDepth)
        result.ballShape = SIMD4(0.85 * settings.ballDiameter, 0.85 * 0.58 * settings.ballHeight,
                                settings.ballBlur, settings.ballWarp)
        result.ballFabric = SIMD4(settings.foldStrength, settings.foldCount, settings.foldSpread, settings.ballRise)
        result.ballSurface = SIMD4(settings.ballRecovery, settings.reliefLimit,
                                  settings.adaptiveRelief ? 1 : 0, settings.foldBend)
        return result
    }

    private func encodeFlow(_ commands: MTLCommandBuffer,
                            uniforms: inout VortexUniforms) throws -> MTLTexture {
        // A smooth field at point resolution retains full Retina source detail.
        let width = max(1, Int(uniforms.resolution.x.rounded(.up)))
        let height = max(1, Int(uniforms.resolution.y.rounded(.up)))
        if flowTextures.first?.width != width || flowTextures.first?.height != height {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float,
                width: width, height: height, mipmapped: false)
            descriptor.usage = [.renderTarget, .shaderRead]
            descriptor.storageMode = .private
            guard let a = device.makeTexture(descriptor: descriptor),
                  let b = device.makeTexture(descriptor: descriptor) else {
                throw VortexError.unavailable("无法创建桌面水流的历史画面。")
            }
            flowTextures = [a, b]
            historyReady = false
            historyIndex = 0
        }
        uniforms.resetHistory = historyReady ? 0 : 1
        let previous = flowTextures[historyIndex]
        let output = flowTextures[1 - historyIndex]
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = output
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else {
            throw VortexError.unavailable("无法渲染桌面水流。")
        }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(previous, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<VortexUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        historyIndex = 1 - historyIndex
        historyReady = true
        return output
    }

    private func encodePresentation(_ encoder: MTLRenderCommandEncoder, desktop: MTLTexture,
                                    effect: MTLTexture, uniforms: inout VortexUniforms) {
        encoder.setRenderPipelineState(presentationPipeline)
        encoder.setFragmentTexture(desktop, index: 0)
        encoder.setFragmentTexture(effect, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<VortexUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    /// Runs the exact production shader offscreen for visual QA and alpha checks.
    func renderOffscreen(time: Float, strength: Float = 1, overlay: Bool = false,
                         center: SIMD2<Float>? = nil, deltaTime: Float = 0,
                         resetHistory: Bool = false) throws -> CGImage {
        guard let input = demoTexture else { throw VortexError.unavailable("缺少预览画面。") }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,
            width: input.width, height: input.height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard let output = device.makeTexture(descriptor: descriptor),
              let commands = commandQueue.makeCommandBuffer() else {
            throw VortexError.unavailable("无法创建预览渲染目标。")
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = output
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        if resetHistory { historyReady = false }
        var uniforms = makeUniforms(time: time, center: center, strength: strength,
            deltaTime: deltaTime, compositeOverride: overlay ? 0 : 1)
        let effect = try encodeFlow(commands, uniforms: &uniforms)
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else {
            throw VortexError.unavailable("无法创建预览渲染器。")
        }
        encodePresentation(encoder, desktop: input, effect: effect, uniforms: &uniforms)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw error }
        var pixels = [UInt8](repeating: 0, count: input.width * input.height * 4)
        output.getBytes(&pixels, bytesPerRow: input.width * 4,
                        from: MTLRegionMake2D(0, 0, input.width, input.height), mipmapLevel: 0)
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        return CGImage(width: input.width, height: input.height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: input.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)
                .union(.byteOrder32Little), provider: provider, decode: nil,
            shouldInterpolate: true, intent: .defaultIntent)!
    }

    /// Reads a single production field texel for geometry validation.
    func sampleField(at point: SIMD2<Float>) throws -> SIMD4<Float> {
        guard historyReady, !flowTextures.isEmpty,
              let commands = commandQueue.makeCommandBuffer(),
              let buffer = device.makeBuffer(length: 256, options: .storageModeShared),
              let encoder = commands.makeBlitCommandEncoder() else {
            throw VortexError.unavailable("无法读取特效几何数据。")
        }
        let texture = flowTextures[historyIndex]
        let x = max(0, min(texture.width - 1, Int(point.x)))
        let y = max(0, min(texture.height - 1, Int(point.y)))
        encoder.copy(from: texture, sourceSlice: 0, sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: x, y: y, z: 0), sourceSize: MTLSize(width: 1, height: 1, depth: 1),
            to: buffer, destinationOffset: 0, destinationBytesPerRow: 256, destinationBytesPerImage: 256)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw error }
        let values = buffer.contents().bindMemory(to: UInt16.self, capacity: 4)
        return SIMD4((0..<4).map { Float(Float16(bitPattern: values[$0])) })
    }

    /// Exercises the exact production flow without a window or image readback.
    func advanceOffscreen(time: Float, duration: Float, strength: Float = 1,
                          center: SIMD2<Float>? = nil, resetHistory: Bool = false) throws {
        if resetHistory { historyReady = false }
        guard let commands = commandQueue.makeCommandBuffer() else {
            throw VortexError.unavailable("无法推进水流模拟。")
        }
        let steps = max(1, Int(ceil(duration * 60)))
        let dt = duration / Float(steps)
        for step in 0..<steps {
            var uniforms = makeUniforms(time: time + Float(step) * dt, center: center,
                strength: strength, deltaTime: dt)
            _ = try encodeFlow(commands, uniforms: &uniforms)
        }
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw error }
    }
}
