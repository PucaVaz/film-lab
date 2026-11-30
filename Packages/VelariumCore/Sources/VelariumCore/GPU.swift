import Foundation
import Metal

/// Owns the Metal device and compiled kernels, and runs kernels over images.
///
/// Kernel convention used by every .metal file in this package:
/// input textures first (index 0, 1, ...), the output texture right after them,
/// the parameter struct at buffer(0), and extra float arrays (like Sobel weights) at buffer(1), buffer(2)...
public final class GPU: @unchecked Sendable {
    public static let shared: GPU? = try? GPU()

    public let device: MTLDevice
    public let queue: MTLCommandQueue
    let library: MTLLibrary
    private var pipelines: [String: MTLComputePipelineState] = [:]
    private let lock = NSLock()

    public init() throws {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue()
        else { throw PDIError.noMetal }
        self.device = device
        self.queue = queue
        self.library = try device.makeDefaultLibrary(bundle: .module)
    }

    func pipeline(_ name: String) throws -> MTLComputePipelineState {
        lock.lock(); defer { lock.unlock() }
        if let cached = pipelines[name] { return cached }
        guard let function = library.makeFunction(name: name) else { throw PDIError.missingKernel(name) }
        let state = try device.makeComputePipelineState(function: function)
        pipelines[name] = state
        return state
    }

    // MARK: Textures

    public func makeTexture(width: Int, height: Int, format: MTLPixelFormat, private gpuOnly: Bool = false) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: width, height: height, mipmapped: false
        )
        descriptor.usage = [.shaderRead, .shaderWrite]
        if gpuOnly { descriptor.storageMode = .private }
        guard let texture = device.makeTexture(descriptor: descriptor) else { throw PDIError.noMetal }
        return texture
    }

    /// Gray goes to a one-channel r8Unorm texture, RGB to rgba8Unorm.
    /// Inside a kernel both read as float4 in 0...1; gray has its value in .r.
    public func makeTexture(for image: PDIImage) throws -> MTLTexture {
        let texture = try makeTexture(width: image.width, height: image.height, format: image.kind.pixelFormat)
        image.pixels.withUnsafeBytes { bytes in
            texture.replace(
                region: MTLRegionMake2D(0, 0, image.width, image.height),
                mipmapLevel: 0,
                withBytes: bytes.baseAddress!,
                bytesPerRow: image.bytesPerRow
            )
        }
        return texture
    }

    /// Copies an r8Unorm or rgba8Unorm texture back into a PDIImage.
    public func readBack(_ texture: MTLTexture, kind: ImageKind) -> PDIImage {
        let width = texture.width, height = texture.height
        var pixels = [UInt8](repeating: 0, count: width * height * kind.channels)
        pixels.withUnsafeMutableBytes { bytes in
            texture.getBytes(
                bytes.baseAddress!,
                bytesPerRow: width * kind.channels,
                from: MTLRegionMake2D(0, 0, width, height),
                mipmapLevel: 0
            )
        }
        return PDIImage(width: width, height: height, kind: kind, pixels: pixels)
    }

    // MARK: Encoding

    /// Adds one kernel dispatch, one thread per pixel of `grid` (defaults to the last texture's size).
    public func encode<P>(
        _ name: String,
        on encoder: MTLComputeCommandEncoder,
        textures: [MTLTexture],
        params: P,
        buffers: [[Float]] = [],
        grid: MTLSize? = nil
    ) throws {
        let pipeline = try pipeline(name)
        encoder.setComputePipelineState(pipeline)
        for (index, texture) in textures.enumerated() {
            encoder.setTexture(texture, index: index)
        }
        var params = params
        encoder.setBytes(&params, length: MemoryLayout<P>.stride, index: 0)
        for (index, values) in buffers.enumerated() {
            guard let buffer = values.withUnsafeBytes({ bytes in
                device.makeBuffer(bytes: bytes.baseAddress!, length: max(bytes.count, 4), options: .storageModeShared)
            }) else { throw PDIError.noMetal }
            encoder.setBuffer(buffer, offset: 0, index: index + 1)
        }
        let output = textures.last!
        let size = grid ?? MTLSize(width: output.width, height: output.height, depth: 1)
        encoder.dispatchThreads(size, threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
    }

    /// Copies a texture the GPU wrote back into memory the CPU can read (only needed on some Macs).
    func synchronize(_ texture: MTLTexture, in commands: MTLCommandBuffer) {
        #if os(macOS)
        if texture.storageMode == .managed, let blit = commands.makeBlitCommandEncoder() {
            blit.synchronize(resource: texture)
            blit.endEncoding()
        }
        #endif
    }

    // MARK: Running one op on a whole image

    /// Runs one kernel over `image` and returns the output.
    /// `outputKind` lets a kernel turn a colour image into a gray one (the channel splits do that).
    public func run<P>(
        kernel name: String,
        on image: PDIImage,
        params: P,
        outputKind: ImageKind? = nil,
        buffers: [[Float]] = []
    ) throws -> PDIImage {
        let kind = outputKind ?? image.kind
        let input = try makeTexture(for: image)
        let output = try makeTexture(width: image.width, height: image.height, format: kind.pixelFormat)

        guard let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeComputeCommandEncoder()
        else { throw PDIError.noMetal }
        try encode(name, on: encoder, textures: [input, output], params: params, buffers: buffers)
        encoder.endEncoding()
        synchronize(output, in: commands)
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw error }
        return readBack(output, kind: kind)
    }

    // MARK: Resizing (for thumbnails and fast previews, not a course op)

    struct ResampleParams {
        var dstOriginX: Int32 = 0
        var dstOriginY: Int32 = 0
        var dstWidth: Int32
        var dstHeight: Int32
        var mirror: Int32 = 0
        var fill: Int32 = 0
    }

    /// Shrinks an image so its longer side is at most `maxSide`. Returns it unchanged if already small.
    public func resized(_ image: PDIImage, maxSide: Int) throws -> PDIImage {
        let longest = max(image.width, image.height)
        guard longest > maxSide else { return image }
        let scale = Double(maxSide) / Double(longest)
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        let input = try makeTexture(for: image)
        let output = try makeTexture(width: width, height: height, format: image.kind.pixelFormat)
        guard let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeComputeCommandEncoder()
        else { throw PDIError.noMetal }
        try encode("resample", on: encoder, textures: [input, output],
                   params: ResampleParams(dstWidth: Int32(width), dstHeight: Int32(height)))
        encoder.endEncoding()
        synchronize(output, in: commands)
        commands.commit()
        commands.waitUntilCompleted()
        return readBack(output, kind: image.kind)
    }
}

public extension ImageKind {
    var pixelFormat: MTLPixelFormat { self == .gray ? .r8Unorm : .rgba8Unorm }
}
