import Foundation

// Neighbourhood filters: each output pixel looks at an n×n window around the same input pixel.
// Kernels are in Shaders/Spatial.metal. Pixels outside the image repeat the nearest edge pixel.

/// Filtro gaussiano: weighted average with weights w = exp(−(x² + y²) / 2σ²), divided by their sum.
public struct GaussianBlur: ImageOperation {
    public let id = "gaussian"
    public let name = "Filtro gaussiano"
    public let summary = "Suaviza com uma média ponderada pela distância."
    public let formula = "w = exp(−(x² + y²) / 2σ²)"
    public let family = OperationFamily.spatial
    public let parameters = [
        Parameter(id: "sigma", label: "Sigma σ", range: 0.3...10, defaultValue: 1.5, step: 0.1),
        Parameter.window(defaultValue: 7),
    ]

    public init() {}

    struct Params {
        var sigma: Float
        var radius: Int32
    }

    public func apply(to image: PDIImage, values: [Double], gpu: GPU) throws -> PDIImage {
        try gpu.run(kernel: "gaussian_blur", on: image,
                    params: Params(sigma: Float(values[0]), radius: radius(fromWindow: values[1])))
    }
}

/// Filtros de ordem: sort the n×n window and take the middle (mediana), the smallest (mínimo)
/// or the largest (máximo). The median removes salt and pepper noise; min removes salt; max removes pepper.
public struct OrderStatisticFilter: ImageOperation {
    public enum Kind: Int32, Sendable {
        case minimum = 0
        case maximum = 1
        case median = 2
    }

    public let kind: Kind
    public let family = OperationFamily.spatial
    public let parameters = [Parameter.window(max: 15)]

    public init(kind: Kind) { self.kind = kind }

    public var id: String {
        switch kind {
        case .minimum: "min"
        case .maximum: "max"
        case .median: "median"
        }
    }

    public var name: String {
        switch kind {
        case .minimum: "Filtro de mínimo"
        case .maximum: "Filtro de máximo"
        case .median: "Filtro da mediana"
        }
    }

    public var summary: String {
        switch kind {
        case .minimum: "Escurece e remove sal pegando o menor valor da janela."
        case .maximum: "Clareia e remove pimenta pegando o maior valor da janela."
        case .median: "Remove ruído sal e pimenta pegando o valor do meio."
        }
    }

    public var formula: String {
        switch kind {
        case .minimum: "s = min(janela n×n)"
        case .maximum: "s = max(janela n×n)"
        case .median: "s = mediana(janela n×n)"
        }
    }

    struct Params {
        var radius: Int32
        var mode: Int32
        var channels: Int32
    }

    public func apply(to image: PDIImage, values: [Double], gpu: GPU) throws -> PDIImage {
        try gpu.run(kernel: "order_statistic", on: image, params: Params(
            radius: radius(fromWindow: values[0]), mode: kind.rawValue, channels: Int32(min(image.kind.channels, 3))
        ))
    }
}

/// Máscara de nitidez (unsharp masking): g = f + k · (f − blur(f)).
/// f − blur(f) is the detail ("mask"); k > 1 is high-boost filtering.
public struct UnsharpMask: ImageOperation {
    public let id = "unsharp"
    public let name = "Máscara de nitidez (unsharp)"
    public let summary = "Realça detalhes somando a diferença para a versão borrada."
    public let formula = "g = f + k · (f − blur(f))"
    public let family = OperationFamily.spatial
    public let parameters = [
        Parameter(id: "k", label: "Ganho k", range: 0...5, defaultValue: 1, step: 0.1),
        Parameter(id: "sigma", label: "Sigma σ", range: 0.3...10, defaultValue: 2, step: 0.1),
        Parameter.window(defaultValue: 9),
    ]

    public init() {}

    struct Params {
        var sigma: Float
        var radius: Int32
        var amount: Float
    }

    public func apply(to image: PDIImage, values: [Double], gpu: GPU) throws -> PDIImage {
        try gpu.run(kernel: "unsharp", on: image, params: Params(
            sigma: Float(values[1]), radius: radius(fromWindow: values[2]), amount: Float(values[0])
        ))
    }
}

/// Laplaciano: ∇²f ≈ (sum of the n×n window without the centre) − (n² − 1) · f(centre).
/// For n = 3 this is the 8-neighbour kernel with −8 in the middle. Larger windows are rescaled to the
/// same strength. The result is the sharpened image g = f − c · ∇²f; the extra image is the
/// Laplacian scaled for display, 0.5 + 0.5 · c · ∇²f (zero = mid gray).
public struct Laplacian: ImageOperation {
    public let id = "laplacian"
    public let name = "Laplaciano"
    public let summary = "Realça bordas com a segunda derivada."
    public let formula = "g = f − c · ∇²f"
    public let family = OperationFamily.spatial
    public let parameters = [
        Parameter(id: "c", label: "Ganho c", range: 0.1...5, defaultValue: 1, step: 0.1),
        Parameter.window(max: 15),
    ]

    public init() {}

    struct Params {
        var radius: Int32
        var gain: Float
        var mode: Int32
    }

    /// Mode 0 is the scaled Laplacian, mode 1 the sharpened image (see `laplacian` in Spatial.metal).
    private func run(_ image: PDIImage, values: [Double], mode: Int32, gpu: GPU) throws -> PDIImage {
        try gpu.run(kernel: "laplacian", on: image, params: Params(
            radius: radius(fromWindow: values[1]), gain: Float(values[0]), mode: mode
        ))
    }

    public func apply(to image: PDIImage, values: [Double], gpu: GPU) throws -> PDIImage {
        try run(image, values: values, mode: 1, gpu: gpu)
    }

    public func extraImages(for image: PDIImage, values: [Double], gpu: GPU) throws -> [ExtraImage] {
        [ExtraImage(title: "Laplaciano ajustado", image: try run(image, values: values, mode: 0, gpu: gpu))]
    }
}

/// Sobel: Gx and Gy are a smoothing column times a derivative row. For n = 3:
/// Gx = [1 2 1]ᵀ · [−1 0 1]. Larger n use the next binomial row (1 4 6 4 1 ...) the same way.
/// The magnitude √(Gx² + Gy²) is the edge strength. Computed on the luminance.
public struct Sobel: ImageOperation {
    public let id = "sobel"
    public let name = "Sobel"
    public let summary = "Detecta bordas pelo gradiente horizontal e vertical."
    public let formula = "|G| = √(Gx² + Gy²)"
    public let family = OperationFamily.spatial
    public let parameters = [
        Parameter(id: "show", label: "Mostrar", choices: ["Magnitude", "Gx", "Gy"]),
        Parameter.window(max: 9),
    ]

    public init() {}

    struct Params {
        var radius: Int32
        var mode: Int32
        var norm: Float
        var isGray: UInt32
    }

    public func apply(to image: PDIImage, values: [Double], gpu: GPU) throws -> PDIImage {
        let r = radius(fromWindow: values[1])
        let gx = Sobel.weights(size: Int(2 * r + 1))
        // Norm = sum of the positive weights, so a full black-to-white step gives magnitude ≈ 1.
        let norm = gx.filter { $0 > 0 }.reduce(0, +)
        return try gpu.run(kernel: "sobel", on: image, params: Params(
            radius: r, mode: Int32(values[0].rounded()), norm: norm, isGray: image.kind == .gray ? 1 : 0
        ), buffers: [gx])
    }

    static func binomial(_ n: Int) -> [Float] {
        var row: [Float] = [1]
        for _ in 0..<max(n, 0) {
            var next = [Float](repeating: 0, count: row.count + 1)
            for i in 0..<row.count {
                next[i] += row[i]
                next[i + 1] += row[i]
            }
            row = next
        }
        return row
    }

    /// Gx weights, row-major size×size. Gy is the transpose, which the kernel reads by swapping x and y.
    static func weights(size: Int) -> [Float] {
        let smooth = binomial(size - 1)
        let base = binomial(size - 2)
        var derivative = [Float](repeating: 0, count: size)
        for i in 0..<base.count {
            derivative[i] -= base[i]
            derivative[i + 1] += base[i]
        }
        var w = [Float](repeating: 0, count: size * size)
        for y in 0..<size {
            for x in 0..<size {
                w[y * size + x] = smooth[y] * derivative[x]
            }
        }
        return w
    }
}
