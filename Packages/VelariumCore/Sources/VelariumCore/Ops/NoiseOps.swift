import Foundation

// Noise and restoration. Kernels are in Shaders/Noise.metal and Shaders/Spatial.metal.
// The random numbers come from a hash of (x, y, seed), so the same seed gives the same noise every time.

/// Ruído gaussiano: s = r + n, n drawn from a normal distribution with mean μ and deviation σ
/// (Box–Muller transform from two uniform numbers). Each colour channel gets its own noise.
public struct GaussianNoise: ImageOperation {
    public let id = "gaussian-noise"
    public let name = "Ruído gaussiano"
    public let summary = "Soma ruído com distribuição normal a cada pixel."
    public let formula = "s = r + n, n ~ N(μ, σ)"
    public let family = OperationFamily.noise
    public let parameters = [
        Parameter(id: "mean", label: "Média μ", range: -50...50, defaultValue: 0, step: 1),
        Parameter(id: "sigma", label: "Desvio σ", range: 0...100, defaultValue: 20, step: 1),
        Parameter(id: "seed", label: "Semente", range: 0...99, defaultValue: 1, step: 1),
    ]

    public init() {}

    struct Params {
        var mean: Float
        var sigma: Float
        var seed: UInt32
    }

    public func apply(to image: PDIImage, values: [Double], gpu: GPU) throws -> PDIImage {
        try gpu.run(kernel: "gaussian_noise", on: image, params: Params(
            mean: Float(values[0]) / 255, sigma: Float(values[1]) / 255, seed: UInt32(values[2])
        ))
    }
}

/// Ruído sal e pimenta: each pixel becomes black with probability Pp, white with probability Ps,
/// and stays as it was otherwise.
public struct SaltAndPepperNoise: ImageOperation {
    public let id = "salt-pepper"
    public let name = "Ruído sal e pimenta"
    public let summary = "Troca pixels aleatórios por branco ou preto."
    public let formula = "P(255) = Ps, P(0) = Pp"
    public let family = OperationFamily.noise
    public let parameters = [
        Parameter(id: "salt", label: "Sal Ps (%)", range: 0...50, defaultValue: 5, step: 0.5),
        Parameter(id: "pepper", label: "Pimenta Pp (%)", range: 0...50, defaultValue: 5, step: 0.5),
        Parameter(id: "seed", label: "Semente", range: 0...99, defaultValue: 1, step: 1),
    ]

    public init() {}

    struct Params {
        var salt: Float
        var pepper: Float
        var seed: UInt32
    }

    public func apply(to image: PDIImage, values: [Double], gpu: GPU) throws -> PDIImage {
        try gpu.run(kernel: "salt_pepper", on: image, params: Params(
            salt: Float(values[0]) / 100, pepper: Float(values[1]) / 100, seed: UInt32(values[2])
        ))
    }
}

/// Mediana adaptativa (Gonzalez & Woods): start with a 3×3 window.
/// Stage A: if zmin < zmed < zmax go to stage B, else grow the window; past Smax output zmed.
/// Stage B: if zmin < zxy < zmax keep zxy (not noise), else output zmed.
/// Removes dense salt and pepper while keeping more detail than a plain median.
public struct AdaptiveMedian: ImageOperation {
    public let id = "adaptive-median"
    public let name = "Mediana adaptativa"
    public let summary = "Remove ruído denso aumentando a janela só onde precisa."
    public let formula = "zxy se zmin < zxy < zmax, senão zmed"
    public let family = OperationFamily.noise
    public let parameters = [
        Parameter(id: "smax", label: "Janela máxima Smax", range: 3...15, defaultValue: 7, step: 2),
    ]

    public init() {}

    struct Params {
        var maxRadius: Int32
        var channels: Int32
    }

    public func apply(to image: PDIImage, values: [Double], gpu: GPU) throws -> PDIImage {
        try gpu.run(kernel: "adaptive_median", on: image, params: Params(
            maxRadius: radius(fromWindow: values[0]), channels: Int32(min(image.kind.channels, 3))
        ))
    }
}
