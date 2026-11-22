import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import VelariumCore

/// Wraps a PDIImage so SwiftUI's fileExporter can save it as a PNG.
struct PNGDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.png]
    let image: PDIImage

    init(image: PDIImage) { self.image = image }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw PDIError.cannotRead }
        image = try PDIImage(cgImage: cgImage)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: try image.pngData())
    }
}
