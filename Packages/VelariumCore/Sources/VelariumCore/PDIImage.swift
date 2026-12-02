import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Gray images keep one 8-bit channel end to end. RGB images use 4 bytes per pixel (R, G, B, unused).
public enum ImageKind: Sendable {
    case gray
    case rgb

    public var channels: Int { self == .gray ? 1 : 4 }
}

public enum PDIError: Error, LocalizedError {
    case cannotRead
    case cannotWrite
    case noMetal
    case missingKernel(String)
    case needsGray

    public var errorDescription: String? {
        switch self {
        case .cannotRead: "Não foi possível ler este arquivo como PNG."
        case .cannotWrite: "Não foi possível salvar o PNG."
        case .noMetal: "Este aparelho não tem GPU com Metal."
        case .missingKernel(let name): "O kernel Metal '\(name)' não foi encontrado."
        case .needsGray: "Esta operação só vale para imagens em tons de cinza."
        }
    }
}

/// A plain block of 8-bit pixels. Every operation takes one of these and returns a new one,
/// so the original is never changed.
public struct PDIImage: Sendable {
    public let width: Int
    public let height: Int
    public let kind: ImageKind
    /// Row-major, `width * channels` bytes per row, no padding.
    public var pixels: [UInt8]

    public init(width: Int, height: Int, kind: ImageKind, pixels: [UInt8]) {
        precondition(pixels.count == width * height * kind.channels)
        self.width = width
        self.height = height
        self.kind = kind
        self.pixels = pixels
    }

    public var bytesPerRow: Int { width * kind.channels }

    /// Copies a gray image into RGB (same value in R, G and B). RGB images come back unchanged.
    public func toRGB() -> PDIImage {
        guard kind == .gray else { return self }
        var rgb = [UInt8](repeating: 255, count: width * height * 4)
        for i in 0..<(width * height) {
            let v = pixels[i]
            rgb[i * 4] = v
            rgb[i * 4 + 1] = v
            rgb[i * 4 + 2] = v
        }
        return PDIImage(width: width, height: height, kind: .rgb, pixels: rgb)
    }

    // MARK: Load

    public init(contentsOf url: URL) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw PDIError.cannotRead }
        try self.init(cgImage: cgImage)
    }

    public init(cgImage: CGImage) throws {
        // Decide gray vs colour from the file's own colour space, not from what the OS would like.
        let isGray = cgImage.colorSpace?.model == .monochrome
        let kind: ImageKind = isGray ? .gray : .rgb
        let width = cgImage.width
        let height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * kind.channels)

        // Redraw into a buffer whose layout we control. This also flattens 16-bit, palette
        // and gray+alpha PNGs into plain 8-bit gray or RGB.
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * kind.channels,
                space: isGray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: isGray ? CGImageAlphaInfo.none.rawValue
                                   : CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { throw PDIError.cannotRead }
        self.init(width: width, height: height, kind: kind, pixels: pixels)
    }

    // MARK: Save

    public func makeCGImage() -> CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 8 * kind.channels,
            bytesPerRow: bytesPerRow,
            space: kind == .gray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: kind == .gray ? CGImageAlphaInfo.none.rawValue
                                                             : CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    /// Writes through ImageIO so a gray image stays an 8-bit gray PNG.
    /// (UIImage.pngData() would turn it into RGBA.)
    public func pngData() throws -> Data {
        guard let cgImage = makeCGImage() else { throw PDIError.cannotWrite }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData, UTType.png.identifier as CFString, 1, nil
        ) else { throw PDIError.cannotWrite }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else { throw PDIError.cannotWrite }
        return data as Data
    }

    public func writePNG(to url: URL) throws {
        try pngData().write(to: url)
    }
}
