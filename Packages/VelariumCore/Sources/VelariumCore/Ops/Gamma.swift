import Foundation

/// Power-law (gamma) transform: s = c * r^gamma, with r and s in 0...1.
/// gamma < 1 brightens the shadows, gamma > 1 darkens them. Applied to each channel.
public struct Gamma: Operation {
    public let id = "gamma"
    public let name = "Gamma"
    public let family = OperationFamily.tone
    public let parameters = [
        Parameter(id: "gamma", label: "Gamma γ", range: 0.1...5, defaultValue: 1, step: 0.05),
        Parameter(id: "c", label: "Gain c", range: 0.1...2, defaultValue: 1, step: 0.05),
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
