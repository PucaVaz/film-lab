import Accelerate
import Foundation

/// Filtros no domínio da frequência, on the CPU with Accelerate's 2D FFT (vDSP).
///
/// 1. Pad the image to a power of two in each direction (mirroring the edges, to avoid a hard seam).
/// 2. Forward FFT: F(u, v).
/// 3. Multiply by the filter H(u, v), which depends only on the distance D from the zero frequency:
///    Gaussian low pass  H = exp(−D² / 2D0²)          high pass  1 − H
///    Butterworth low pass H = 1 / (1 + (D/D0)^2n)     high pass  1 / (1 + (D0/D)^2n)
/// 4. Inverse FFT, crop back to the original size.
/// A high-pass result is centred on zero, so it is stretched to 0...255 to be visible.
///
/// No fftshift is done: instead D is measured with wrap-around (u and N − u are the same frequency).
public struct FrequencyFilter: ImageOperation {
    public enum Shape: Sendable {
        case gaussian
        case butterworth
    }

    public let shape: Shape
    public let family = OperationFamily.frequency

    public init(shape: Shape) { self.shape = shape }

    public var id: String { shape == .gaussian ? "freq-gaussian" : "butterworth" }
    public var name: String { shape == .gaussian ? "Gaussiano na frequência" : "Butterworth" }
    public var summary: String {
        shape == .gaussian
            ? "Passa-baixa ou passa-alta com curva gaussiana, via FFT."
            : "Passa-baixa ou passa-alta com corte ajustável pela ordem n, via FFT."
    }
    public var formula: String {
        (shape == .gaussian ? "H = exp(−D² / 2D0²)" : "H = 1 / (1 + (D/D0)^2n)") + "; passa-alta 1 − H"
    }

    public var parameters: [Parameter] {
        var list = [
            Parameter(id: "type", label: "Tipo", choices: ["Passa-baixa", "Passa-alta"]),
            Parameter(id: "d0", label: "Corte D0", range: 1...300, defaultValue: 30, step: 1),
        ]
        if shape == .butterworth {
            list.append(Parameter(id: "order", label: "Ordem n", range: 1...10, defaultValue: 2, step: 1))
        }
        return list
    }

    public func apply(to image: PDIImage, values: [Double], gpu: GPU) throws -> PDIImage {
        let highPass = values[0] >= 0.5
        let cutoff = Float(values[1])
        let order = shape == .butterworth ? Float(values[2]) : 0
        return try FFTFilter.apply(image, stretch: highPass) { distance in
            let low: Float
            switch shape {
            case .gaussian:
                low = expf(-(distance * distance) / (2 * cutoff * cutoff))
            case .butterworth:
                low = 1 / (1 + powf(distance / cutoff, 2 * order))
            }
            return highPass ? 1 - low : low
        }
    }
}

enum FFTFilter {
    /// Runs steps 1 to 4 on every channel. `transfer` returns H for a distance D.
    static func apply(_ image: PDIImage, stretch: Bool, transfer: (Float) -> Float) throws -> PDIImage {
        let width = image.width, height = image.height
        let log2W = Int(ceil(log2(Double(width)))), log2H = Int(ceil(log2(Double(height))))
        let paddedW = 1 << log2W, paddedH = 1 << log2H
        let side = Float(max(paddedW, paddedH))

        guard let setup = vDSP_create_fftsetup(vDSP_Length(max(log2W, log2H)), FFTRadix(kFFTRadix2)) else {
            throw PDIError.cannotRead
        }
        defer { vDSP_destroy_fftsetup(setup) }

        // H(u, v) is the same for every channel, so build it once.
        var mask = [Float](repeating: 0, count: paddedW * paddedH)
        for v in 0..<paddedH {
            let dv = Float(min(v, paddedH - v)) * side / Float(paddedH)
            for u in 0..<paddedW {
                let du = Float(min(u, paddedW - u)) * side / Float(paddedW)
                mask[v * paddedW + u] = transfer(sqrtf(du * du + dv * dv))
            }
        }

        let channels = min(image.kind.channels, 3)
        let stride = image.kind.channels
        var out = image.pixels
        var real = [Float](repeating: 0, count: paddedW * paddedH)
        var imag = [Float](repeating: 0, count: paddedW * paddedH)
        var result = [Float](repeating: 0, count: width * height)

        for c in 0..<channels {
            // 1. Pad by mirroring.
            for y in 0..<paddedH {
                let sy = y < height ? y : max(0, 2 * height - 1 - y)
                for x in 0..<paddedW {
                    let sx = x < width ? x : max(0, 2 * width - 1 - x)
                    real[y * paddedW + x] = Float(image.pixels[(sy * width + sx) * stride + c])
                }
            }
            for i in imag.indices { imag[i] = 0 }

            real.withUnsafeMutableBufferPointer { re in
                imag.withUnsafeMutableBufferPointer { im in
                    var split = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                    // 2. Forward FFT.
                    vDSP_fft2d_zip(setup, &split, 1, 0, vDSP_Length(log2W), vDSP_Length(log2H),
                                   FFTDirection(kFFTDirection_Forward))
                    // 3. Multiply by H (real), both parts.
                    mask.withUnsafeBufferPointer { h in
                        vDSP_vmul(re.baseAddress!, 1, h.baseAddress!, 1, re.baseAddress!, 1, vDSP_Length(re.count))
                        vDSP_vmul(im.baseAddress!, 1, h.baseAddress!, 1, im.baseAddress!, 1, vDSP_Length(im.count))
                    }
                    // 4. Inverse FFT. vDSP does not divide by N, so we do it below.
                    vDSP_fft2d_zip(setup, &split, 1, 0, vDSP_Length(log2W), vDSP_Length(log2H),
                                   FFTDirection(kFFTDirection_Inverse))
                }
            }

            let scale = 1 / Float(paddedW * paddedH)
            for y in 0..<height {
                for x in 0..<width {
                    result[y * width + x] = real[y * paddedW + x] * scale
                }
            }

            var low: Float = 0, high: Float = 255
            if stretch {
                low = result.min() ?? 0
                high = result.max() ?? 255
                if high - low < 1e-6 { high = low + 1 }
            }
            for i in 0..<(width * height) {
                let value = stretch ? (result[i] - low) / (high - low) * 255 : result[i]
                out[i * stride + c] = UInt8(max(0, min(255, value.rounded())))
            }
        }
        return PDIImage(width: width, height: height, kind: image.kind, pixels: out)
    }
}
