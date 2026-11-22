import Foundation
import Metal

/// Every setting of the film look. The Filme tab edits one of these; the stocks below are presets.
public struct FilmLook: Codable, Hashable, Sendable {
    // Tom
    public var exposure: Float = 0          // stops, −2...2
    public var logMix: Float = 0            // 0...1, how much of the log curve
    public var gamma: Float = 1             // 0.5...2
    // Cor
    public var warmth: Float = 0            // −1 cool ... 1 warm
    public var redGain: Float = 1
    public var greenGain: Float = 1
    public var blueGain: Float = 1
    public var saturation: Float = 1        // 0 = black and white
    public var fade: Float = 0              // 0...0.3, lifted blacks
    // Halação
    public var halation: Float = 0          // 0...1
    public var halationThreshold: Float = 0.8
    public var halationSize: Float = 0.012  // blur sigma as a fraction of the short side
    // Suavidade
    public var softness: Float = 0          // 0...1
    // Grão
    public var grain: Float = 0             // 0...0.15, noise deviation

    public init() {}

    public static let neutral = FilmLook()
}

public struct FilmStock: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let look: FilmLook

    public static let none = FilmStock(id: "sem-filme", name: "Sem filme", look: .neutral)

    public static let ambra = FilmStock(id: "ambra-400", name: "Ambra 400", look: {
        var l = FilmLook()
        l.exposure = 0.1; l.logMix = 0.15; l.gamma = 1.05
        l.warmth = 0.35; l.saturation = 1.05; l.fade = 0.03
        l.halation = 0.25; l.halationThreshold = 0.8
        l.softness = 0.15; l.grain = 0.035
        return l
    }())

    public static let lumen = FilmStock(id: "lumen-100", name: "Lumen 100", look: {
        var l = FilmLook()
        l.gamma = 1.12; l.warmth = 0.05; l.saturation = 1.2
        l.halation = 0.1; l.grain = 0.015
        return l
    }())

    public static let nox = FilmStock(id: "nox-800t", name: "Nox 800T", look: {
        var l = FilmLook()
        l.logMix = 0.25; l.warmth = -0.45; l.greenGain = 0.98; l.saturation = 0.95; l.fade = 0.04
        l.halation = 0.6; l.halationThreshold = 0.7; l.halationSize = 0.02
        l.softness = 0.2; l.grain = 0.07
        return l
    }())

    public static let fresco = FilmStock(id: "fresco-200", name: "Fresco 200", look: {
        var l = FilmLook()
        l.logMix = 0.35; l.gamma = 0.95; l.warmth = 0.1; l.saturation = 0.7; l.fade = 0.12
        l.halation = 0.15; l.softness = 0.2; l.grain = 0.04
        return l
    }())

    public static let marmor = FilmStock(id: "marmor-400", name: "Marmor 400", look: {
        var l = FilmLook()
        l.logMix = 0.1; l.gamma = 1.15; l.saturation = 0; l.fade = 0.02
        l.halation = 0.1; l.softness = 0.1; l.grain = 0.06
        return l
    }())

    public static let sol = FilmStock(id: "sol-200", name: "Sol 200", look: {
        var l = FilmLook()
        l.exposure = 0.15; l.logMix = 0.1; l.warmth = 0.55; l.saturation = 1.2; l.fade = 0.03
        l.halation = 0.3; l.softness = 0.1; l.grain = 0.04
        return l
    }())

    public static let forum = FilmStock(id: "forum-400", name: "Forum 400", look: {
        var l = FilmLook()
        l.exposure = 0.2; l.gamma = 1.1; l.warmth = 0.2; l.greenGain = 1.04; l.saturation = 1.1; l.fade = 0.05
        l.halation = 0.2; l.softness = 0.35; l.grain = 0.06
        return l
    }())

    public static let antica = FilmStock(id: "antica-100", name: "Antica 100", look: {
        var l = FilmLook()
        l.logMix = 0.3; l.gamma = 0.9; l.warmth = 0.25
        l.redGain = 1.05; l.greenGain = 0.97; l.blueGain = 1.04; l.saturation = 0.75; l.fade = 0.15
        l.halation = 0.2; l.softness = 0.25; l.grain = 0.09
        return l
    }())

    /// The 3×3 grid order, with "Sem filme" in the centre like Photo Booth's "Normal".
    public static let grid: [FilmStock] = [ambra, lumen, nox, fresco, none, marmor, sol, forum, antica]
    /// Swipe order on the camera.
    public static let all: [FilmStock] = [ambra, lumen, nox, fresco, marmor, sol, forum, antica, none]
    public static let `default` = ambra

    public static func with(id: String) -> FilmStock {
        all.first { $0.id == id } ?? .none
    }
}

/// Runs the film look on the GPU. One instance per thread of use (camera, editor, thumbnails),
/// because it keeps its scratch textures between frames.
public final class FilmRenderer: @unchecked Sendable {
    public let gpu: GPU
    private var scratch: (width: Int, height: Int, graded: MTLTexture, highlights: MTLTexture,
                          temp: MTLTexture, halo: MTLTexture, soft: MTLTexture)?
    private let lock = NSLock()

    public init(gpu: GPU) { self.gpu = gpu }

    struct GradeParams {
        var exposure, logMix, gamma, red, green, blue, saturation, fade: Float
    }
    struct HighlightParams { var threshold: Float }
    struct Blur1DParams { var sigma: Float; var radius: Int32 }
    struct CompositeParams {
        var softness, halation, haloR, haloG, haloB, grain: Float
        var seed: UInt32
    }

    private func textures(width: Int, height: Int) throws -> (MTLTexture, MTLTexture, MTLTexture, MTLTexture, MTLTexture) {
        if let s = scratch, s.width == width, s.height == height {
            return (s.graded, s.highlights, s.temp, s.halo, s.soft)
        }
        func make() throws -> MTLTexture {
            try gpu.makeTexture(width: width, height: height, format: .rgba16Float, private: true)
        }
        let set = (try make(), try make(), try make(), try make(), try make())
        scratch = (width, height, set.0, set.1, set.2, set.3, set.4)
        return set
    }

    private func blur(_ input: MTLTexture, into output: MTLTexture, temp: MTLTexture, sigma: Float,
                      encoder: MTLComputeCommandEncoder) throws {
        let s = max(sigma, 0.5)
        let params = Blur1DParams(sigma: s, radius: Int32(min(ceil(3 * s), 150)))
        try gpu.encode("blur_h", on: encoder, textures: [input, temp], params: params)
        try gpu.encode("blur_v", on: encoder, textures: [temp, output], params: params)
    }

    /// Adds the whole film chain to `encoder`. `input` and `output` must be the same size.
    public func encode(look: FilmLook, input: MTLTexture, output: MTLTexture, seed: UInt32,
                       encoder: MTLComputeCommandEncoder) throws {
        lock.lock(); defer { lock.unlock() }
        let (graded, highlights, temp, halo, soft) = try textures(width: output.width, height: output.height)
        let shortSide = Float(min(output.width, output.height))

        try gpu.encode("film_grade", on: encoder, textures: [input, graded], params: GradeParams(
            exposure: look.exposure, logMix: look.logMix, gamma: look.gamma,
            red: look.redGain * (1 + 0.12 * look.warmth),
            green: look.greenGain * (1 + 0.02 * look.warmth),
            blue: look.blueGain * (1 - 0.12 * look.warmth),
            saturation: look.saturation, fade: look.fade
        ))

        if look.halation > 0 {
            try gpu.encode("film_highlights", on: encoder, textures: [graded, highlights],
                           params: HighlightParams(threshold: look.halationThreshold))
            try blur(highlights, into: halo, temp: temp, sigma: look.halationSize * shortSide, encoder: encoder)
        }
        if look.softness > 0 {
            try blur(graded, into: soft, temp: temp, sigma: 0.004 * shortSide, encoder: encoder)
        }

        try gpu.encode("film_composite", on: encoder,
                       textures: [graded, look.softness > 0 ? soft : graded, look.halation > 0 ? halo : graded, output],
                       params: CompositeParams(
                           softness: look.softness, halation: look.halation,
                           haloR: 1.0, haloG: 0.35, haloB: 0.15,
                           grain: look.grain, seed: seed
                       ))
    }

    /// Renders a still photo. Gray images are turned into RGB first.
    public func render(_ image: PDIImage, look: FilmLook, seed: UInt32 = 1) throws -> PDIImage {
        if look == .neutral { return image }
        let rgb = image.toRGB()
        let input = try gpu.makeTexture(for: rgb)
        let output = try gpu.makeTexture(width: rgb.width, height: rgb.height, format: .rgba8Unorm)
        guard let commands = gpu.queue.makeCommandBuffer(),
              let encoder = commands.makeComputeCommandEncoder()
        else { throw PDIError.noMetal }
        try encode(look: look, input: input, output: output, seed: seed, encoder: encoder)
        encoder.endEncoding()
        gpu.synchronize(output, in: commands)
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw error }
        return gpu.readBack(output, kind: .rgb)
    }
}
