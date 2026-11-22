import Foundation
import Metal

/// Owns the Metal device and compiled kernels, and runs one kernel over a whole image.
public final class GPU: @unchecked Sendable {
    public static let shared: GPU? = try? GPU()

    let device: MTLDevice
    let queue: MTLCommandQueue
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

    /// Gray goes to a one-channel r8Unorm texture, RGB to rgba8Unorm.
    /// Inside a kernel both read as float4 in 0...1; gray has its value in .r.
    func makeTexture(for image: PDIImage) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: image.kind == .gray ? .r8Unorm : .rgba8Unorm,
            width: image.width,
            height: image.height,
            mipmapped: false
        )
        descriptor.usage = [.shaderRead, .shaderWrite]
        guard let texture = device.makeTexture(descriptor: descriptor) else { throw PDIError.noMetal }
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

    func readBack(_ texture: MTLTexture, like template: PDIImage) -> PDIImage {
        var pixels = [UInt8](repeating: 0, count: template.pixels.count)
        pixels.withUnsafeMutableBytes { bytes in
            texture.getBytes(
                bytes.baseAddress!,
                bytesPerRow: template.bytesPerRow,
                from: MTLRegionMake2D(0, 0, template.width, template.height),
                mipmapLevel: 0
            )
        }
        return PDIImage(width: template.width, height: template.height, kind: template.kind, pixels: pixels)
    }

    // MARK: Running a kernel

    /// Runs `kernel(texture in [[0]], texture out [[1]], constant P& params [[buffer(0)]], gid)`
    /// once per pixel and returns the output image. Used by every point operation.
    public func run<P>(kernel name: String, on image: PDIImage, params: P) throws -> PDIImage {
        let pipeline = try pipeline(name)
        let input = try makeTexture(for: image)
        let output = try makeTexture(for: image)

        guard let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeComputeCommandEncoder()
        else { throw PDIError.noMetal }

        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(input, index: 0)
        encoder.setTexture(output, index: 1)
        var params = params
        encoder.setBytes(&params, length: MemoryLayout<P>.stride, index: 0)

        let group = MTLSize(width: 16, height: 16, depth: 1)
        let grid = MTLSize(width: image.width, height: image.height, depth: 1)
        encoder.dispatchThreads(grid, threadsPerThreadgroup: group)
        encoder.endEncoding()

        #if os(macOS)
        // On Macs with a separate GPU the texture lives in video memory; copy it back first.
        if output.storageMode == .managed, let blit = commands.makeBlitCommandEncoder() {
            blit.synchronize(resource: output)
            blit.endEncoding()
        }
        #endif

        commands.commit()
        commands.waitUntilCompleted()
        return readBack(output, like: image)
    }
}
