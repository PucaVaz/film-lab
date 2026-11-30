import Foundation

// Point operations on brightness: every output pixel depends only on the same input pixel.
// Kernels are in Shaders/Pointwise.metal. Values go to the GPU in 0...1 (pixel / 255).

/// Limiarização: s = 255 if r >= T, else 0.
/// On colour images r is the luminance 0.299 R + 0.587 G + 0.114 B, so the result is black and white.
public struct Threshold: ImageOperation {
    public let id = "threshold"
    public let name = "Limiarização"
    public let family = OperationFamily.tone
    public let parameters = [
        Parameter(id: "t", label: "Limiar T", range: 0...255, defaultValue: 128, step: 1),
    ]

    public init() {}

    /// Must match `ThresholdParams` in Pointwise.metal field for field.
    struct Params {
        var threshold: Float
        var isGray: UInt32
    }

    public func apply(to image: PDIImage, values: [Double], gpu: GPU) throws -> PDIImage {
        try gpu.run(kernel: "threshold", on: image, params: Params(
            threshold: Float(values[0]) / 255,
            isGray: image.kind == .gray ? 1 : 0
        ))
    }
}

/// Transformação logarítmica: s = c · log(1 + r).
/// With r in 0...255 the curve is divided by log(256) so c = 1 maps 255 to 255.
/// It stretches the dark values and compresses the bright ones.
public struct LogTransform: ImageOperation {
    public let id = "log"
    public let name = "Transformação logarítmica"
    public let family = OperationFamily.tone
    public let parameters = [
        Parameter(id: "c", label: "Constante c", range: 0.1...2, defaultValue: 1, step: 0.05),
    ]

    public init() {}

    struct Params {
        var c: Float
    }

    public func apply(to image: PDIImage, values: [Double], gpu: GPU) throws -> PDIImage {
        try gpu.run(kernel: "log_transform", on: image, params: Params(c: Float(values[0])))
    }
}

/// Transformação de potência (gama): s = c · r^γ, with r and s in 0...1.
/// γ < 1 brightens the shadows, γ > 1 darkens them. Applied to each channel.
public struct Gamma: ImageOperation {
    public let id = "gamma"
    public let name = "Transformação de potência (gama)"
    public let family = OperationFamily.tone
    public let parameters = [
        Parameter(id: "gamma", label: "Gama γ", range: 0.1...5, defaultValue: 1, step: 0.05),
        Parameter(id: "c", label: "Constante c", range: 0.1...2, defaultValue: 1, step: 0.05),
    ]

    public init() {}

    /// Must match `GammaParams` in Pointwise.metal field for field.
    struct Params {
        var gamma: Float
        var c: Float
    }

    public func apply(to image: PDIImage, values: [Double], gpu: GPU) throws -> PDIImage {
        try gpu.run(kernel: "gamma", on: image, params: Params(gamma: Float(values[0]), c: Float(values[1])))
    }
}

/// Fatiamento de intensidade: values inside [A, B] become white.
/// Outside the range they become black (binary) or are kept as they were.
/// On colour images the test uses the luminance and the kept pixels keep their colour.
public struct IntensitySlicing: ImageOperation {
    public let id = "slicing"
    public let name = "Fatiamento de intensidade"
    public let family = OperationFamily.tone
    public let parameters = [
        Parameter(id: "a", label: "Início A", range: 0...255, defaultValue: 100, step: 1),
        Parameter(id: "b", label: "Fim B", range: 0...255, defaultValue: 180, step: 1),
        Parameter(id: "outside", label: "Fora da faixa", choices: ["Preto", "Manter"]),
    ]

    public init() {}

    struct Params {
        var low: Float
        var high: Float
        var keepOutside: UInt32
        var isGray: UInt32
    }

    public func apply(to image: PDIImage, values: [Double], gpu: GPU) throws -> PDIImage {
        let a = Float(min(values[0], values[1])) / 255
        let b = Float(max(values[0], values[1])) / 255
        return try gpu.run(kernel: "slicing", on: image, params: Params(
            low: a, high: b,
            keepOutside: values[2] >= 0.5 ? 1 : 0,
            isGray: image.kind == .gray ? 1 : 0
        ))
    }
}

/// Equalização de histograma, done on the CPU because it needs the whole image first.
/// 1. Count how many pixels have each value 0...255 (the histogram).
/// 2. Add the counts up (the cumulative distribution, CDF).
/// 3. Map each value v to round((CDF(v) − CDFmin) / (N − CDFmin) · 255).
/// On colour images this is done on V = max(R, G, B) from HSV, and R, G, B are scaled by V'/V,
/// which changes brightness but keeps hue and saturation.
public struct HistogramEqualization: ImageOperation {
    public let id = "equalize"
    public let name = "Equalização de histograma"
    public let family = OperationFamily.tone
    public let parameters: [Parameter] = []
    public let showsHistograms = true

    public init() {}

    public func apply(to image: PDIImage, values: [Double], gpu: GPU) throws -> PDIImage {
        let histogram = Histogram.counts(of: image)
        let map = Histogram.equalizationMap(histogram)
        var out = image.pixels
        let count = image.width * image.height
        if image.kind == .gray {
            for i in 0..<count { out[i] = map[Int(out[i])] }
        } else {
            for i in 0..<count {
                let p = i * 4
                let v = max(out[p], out[p + 1], out[p + 2])
                guard v > 0 else { continue }
                let scale = Double(map[Int(v)]) / Double(v)
                for c in 0..<3 {
                    out[p + c] = UInt8(min(255, (Double(out[p + c]) * scale).rounded()))
                }
            }
        }
        return PDIImage(width: image.width, height: image.height, kind: image.kind, pixels: out)
    }
}

public enum Histogram {
    /// 256 counts. Gray images count the gray value; colour images count V = max(R, G, B).
    public static func counts(of image: PDIImage) -> [Int] {
        var counts = [Int](repeating: 0, count: 256)
        let p = image.pixels
        if image.kind == .gray {
            for v in p { counts[Int(v)] += 1 }
        } else {
            for i in stride(from: 0, to: p.count, by: 4) {
                counts[Int(max(p[i], p[i + 1], p[i + 2]))] += 1
            }
        }
        return counts
    }

    /// The lookup table that equalises a histogram (step 2 and 3 above).
    public static func equalizationMap(_ counts: [Int]) -> [UInt8] {
        let total = counts.reduce(0, +)
        var cdf = [Int](repeating: 0, count: 256)
        var running = 0
        for v in 0..<256 {
            running += counts[v]
            cdf[v] = running
        }
        let cdfMin = cdf.first(where: { $0 > 0 }) ?? 0
        let denominator = max(total - cdfMin, 1)
        return cdf.map { value in
            UInt8(max(0, min(255, (Double(value - cdfMin) / Double(denominator) * 255).rounded())))
        }
    }
}
