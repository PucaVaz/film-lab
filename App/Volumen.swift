import CoreGraphics
import Foundation
import Observation
import VelariumCore

/// One photo in the gallery: the untouched original is a PNG on disk, the film is just settings.
/// So changing the film later never loses quality, and Ferramentas always works on the original.
struct Shot: Identifiable, Codable, Hashable {
    var id = UUID()
    var date = Date()
    var stockID: String
    var look: FilmLook

    var stock: FilmStock { FilmStock.with(id: stockID) }
}

/// The gallery ("Volumen", a Roman scroll). Stored in Application Support/Volumen:
/// one PNG per shot plus index.json with the film settings.
@MainActor @Observable
final class Volumen {
    static let shared = Volumen()

    private(set) var shots: [Shot] = []
    private(set) var thumbnails: [UUID: CGImage] = [:]

    private let folder: URL
    private let thumbnailRenderer = GPU.shared.map { FilmRenderer(gpu: $0) }

    init() {
        let base = (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )) ?? FileManager.default.temporaryDirectory
        folder = base.appendingPathComponent("Volumen", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: indexURL),
           let saved = try? JSONDecoder().decode([Shot].self, from: data) {
            shots = saved
        }
        for shot in shots { refreshThumbnail(shot) }
    }

    private var indexURL: URL { folder.appendingPathComponent("index.json") }

    func fileURL(for shot: Shot) -> URL {
        folder.appendingPathComponent("\(shot.id.uuidString).png")
    }

    @discardableResult
    func add(_ image: PDIImage, stock: FilmStock, look: FilmLook? = nil) -> Shot? {
        let shot = Shot(stockID: stock.id, look: look ?? stock.look)
        do {
            try image.writePNG(to: fileURL(for: shot))
        } catch {
            return nil
        }
        shots.insert(shot, at: 0)
        save()
        refreshThumbnail(shot, original: image)
        return shot
    }

    /// Imported PNGs start with "Sem filme", so the grader sees the file exactly as it is.
    func importPNG(from url: URL) throws -> Shot {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let image = try PDIImage(contentsOf: url)
        guard let shot = add(image, stock: .none) else { throw PDIError.cannotWrite }
        return shot
    }

    func original(of shot: Shot) throws -> PDIImage {
        try PDIImage(contentsOf: fileURL(for: shot))
    }

    func update(_ shot: Shot) {
        guard let index = shots.firstIndex(where: { $0.id == shot.id }), shots[index] != shot else { return }
        shots[index] = shot
        save()
        refreshThumbnail(shot)
    }

    func delete(_ shot: Shot) {
        shots.removeAll { $0.id == shot.id }
        thumbnails[shot.id] = nil
        try? FileManager.default.removeItem(at: fileURL(for: shot))
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(shots) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    private func refreshThumbnail(_ shot: Shot, original: PDIImage? = nil) {
        guard let gpu = GPU.shared, let renderer = thumbnailRenderer else { return }
        let url = fileURL(for: shot)
        let look = shot.look
        let id = shot.id
        Task.detached(priority: .utility) {
            guard let image = original ?? (try? PDIImage(contentsOf: url)),
                  let small = try? gpu.resized(image, maxSide: 360),
                  let rendered = try? renderer.render(small, look: look),
                  let cgImage = rendered.makeCGImage()
            else { return }
            await MainActor.run { self.thumbnails[id] = cgImage }
        }
    }
}
