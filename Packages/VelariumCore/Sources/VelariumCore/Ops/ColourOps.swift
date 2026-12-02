import Foundation

/// Separar canais RGB: shows one channel of a colour image as a gray image.
public struct RGBSplit: ImageOperation {
    public let id = "rgb"
    public let name = "Separar canais RGB"
    public let summary = "Mostra cada canal de cor como uma imagem cinza."
    public let formula = "R, G, B → cinza"
    public let family = OperationFamily.colour
    public let worksOnGray = false
    public let parameters = [
        Parameter(id: "channel", label: "Canal", choices: ["R", "G", "B"]),
    ]

    public init() {}

    struct Params {
        var channel: UInt32
    }

    public func apply(to image: PDIImage, values: [Double], gpu: GPU) throws -> PDIImage {
        try gpu.run(kernel: "split_rgb", on: image, params: Params(channel: UInt32(values[0].rounded())),
                    outputKind: .gray)
    }
}

/// Separar canais HSV: converts to hue, saturation and value and shows one of them as gray.
/// V = max(R,G,B), S = (V − min) / V, H = angle on the colour wheel (0...360°, shown as 0...255).
public struct HSVSplit: ImageOperation {
    public let id = "hsv"
    public let name = "Separar canais HSV"
    public let summary = "Converte para matiz, saturação e valor."
    public let formula = "V = max(R,G,B), S = (V − min) / V"
    public let family = OperationFamily.colour
    public let worksOnGray = false
    public let parameters = [
        Parameter(id: "channel", label: "Canal", choices: ["H (matiz)", "S (saturação)", "V (valor)"]),
    ]

    public init() {}

    struct Params {
        var channel: UInt32
    }

    public func apply(to image: PDIImage, values: [Double], gpu: GPU) throws -> PDIImage {
        try gpu.run(kernel: "split_hsv", on: image, params: Params(channel: UInt32(values[0].rounded())),
                    outputKind: .gray)
    }
}
