import Foundation
import Observation
import VelariumCore

/// State behind the Tools tab: one original image, the chosen op, its slider values, and the result.
@MainActor @Observable
final class ToolsModel {
    var original: PDIImage?
    var result: PDIImage?
    var operation: any Operation = Operations.all[0]
    var values: [Double] = Operations.all[0].defaultValues
    var lastMilliseconds: Double?
    var errorMessage: String?

    private var pending: Task<Void, Never>?

    func load(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            original = try PDIImage(contentsOf: url)
            result = nil
            run()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func select(_ op: any Operation) {
        operation = op
        values = op.defaultValues
        run()
    }

    var isAvailable: Bool {
        guard let original else { return false }
        return original.kind == .rgb || operation.worksOnGray
    }

    /// Always runs on the original, never on the previous result. Debounced so dragging a slider
    /// doesn't queue a job per pixel of travel.
    func run() {
        pending?.cancel()
        guard let original, isAvailable, let gpu = GPU.shared else { result = nil; return }
        let op = operation
        let values = values
        pending = Task {
            try? await Task.sleep(for: .milliseconds(30))
            guard !Task.isCancelled else { return }
            let start = ContinuousClock.now
            let output = await Task.detached { try? op.apply(to: original, values: values, gpu: gpu) }.value
            guard !Task.isCancelled else { return }
            result = output
            let elapsed = start.duration(to: .now).components
            lastMilliseconds = Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15
        }
    }
}
