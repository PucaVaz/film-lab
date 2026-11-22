import Foundation

/// Global threshold: s = 255 if r >= T, else 0.
/// On colour images r is the luminance 0.299 R + 0.587 G + 0.114 B, so the result is black and white.
public struct Threshold: Operation {
    public let id = "threshold"
    public let name = "Threshold"
    public let family = OperationFamily.tone
    public let parameters = [
        Parameter(id: "t", label: "Threshold T", range: 0...255, defaultValue: 128, step: 1),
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
