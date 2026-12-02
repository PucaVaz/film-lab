import Foundation

// Channel splits. The picker chooses which channel goes in the result (and the saved PNG);
// all three channels are always shown under it as extra images.

struct SplitParams {
    var channel: UInt32
}

/// Runs a split kernel once per channel, captioned with the channel names.
private func allChannels(kernel: String, names: [String], image: PDIImage, gpu: GPU) throws -> [ExtraImage] {
    try names.enumerated().map { index, name in
        ExtraImage(title: name, image: try gpu.run(kernel: kernel, on: image,
                                                   params: SplitParams(channel: UInt32(index)), outputKind: .gray))
    }
}

/// Separar canais RGB: each channel of a colour image as a gray image.
public struct RGBSplit: ImageOperation {
    public let id = "rgb"
    public let name = "Separar canais RGB"
    public let summary = "Mostra cada canal de cor como uma imagem cinza."
    public let formula = "R, G, B → cinza"
    public let family = OperationFamily.colour
    public let worksOnGray = false
    static let channels = ["R", "G", "B"]
    public let parameters = [
        Parameter(id: "channel", label: "Canal no resultado", choices: RGBSplit.channels),
    ]

    public init() {}

    public func apply(to image: PDIImage, values: [Double], gpu: GPU) throws -> PDIImage {
        try gpu.run(kernel: "split_rgb", on: image, params: SplitParams(channel: UInt32(values[0].rounded())),
                    outputKind: .gray)
    }

    public func extraImages(for image: PDIImage, values: [Double], gpu: GPU) throws -> [ExtraImage] {
        try allChannels(kernel: "split_rgb", names: Self.channels, image: image, gpu: gpu)
    }
}

/// Separar canais HSV: converts to hue, saturation and value and shows each as gray.
/// V = max(R,G,B), S = (V − min) / V, H = angle on the colour wheel (0...360°, shown as 0...255).
public struct HSVSplit: ImageOperation {
    public let id = "hsv"
    public let name = "Separar canais HSV"
    public let summary = "Converte para matiz, saturação e valor."
    public let formula = "V = max(R,G,B), S = (V − min) / V"
    public let family = OperationFamily.colour
    public let worksOnGray = false
    static let channels = ["H (matiz)", "S (saturação)", "V (valor)"]
    public let parameters = [
        Parameter(id: "channel", label: "Canal no resultado", choices: HSVSplit.channels),
    ]

    public init() {}

    public func apply(to image: PDIImage, values: [Double], gpu: GPU) throws -> PDIImage {
        try gpu.run(kernel: "split_hsv", on: image, params: SplitParams(channel: UInt32(values[0].rounded())),
                    outputKind: .gray)
    }

    public func extraImages(for image: PDIImage, values: [Double], gpu: GPU) throws -> [ExtraImage] {
        try allChannels(kernel: "split_hsv", names: Self.channels, image: image, gpu: gpu)
    }
}
