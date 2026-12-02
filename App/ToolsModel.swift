import Foundation
import Observation
import VelariumCore

/// State behind Ferramentas: one original image, the chosen op, its values, and the result.
@MainActor @Observable
final class ToolsModel {
    private(set) var original: PDIImage?
    private(set) var result: PDIImage?
    private(set) var originalHistogram: [Int]?
    private(set) var resultHistogram: [Int]?
    /// Captioned images shown under the result (channel splits, the Laplacian). Empty for most ops.
    private(set) var extras: [ExtraImage] = []
    private(set) var operation: any ImageOperation = Operations.all[0]
    var values: [Double] = Operations.all[0].defaultValues
    private(set) var lastMilliseconds: Double?
    private(set) var isRunning = false
    var errorMessage: String?

    private var pending: Task<Void, Never>?

    init(original: PDIImage? = nil) {
        setOriginal(original)
    }

    func setOriginal(_ image: PDIImage?) {
        original = image
        result = nil
        extras = []
        originalHistogram = image.map(Histogram.counts(of:))
        resultHistogram = nil
        run()
    }

    func load(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            setOriginal(try PDIImage(contentsOf: url))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func select(_ op: any ImageOperation) {
        operation = op
        values = op.defaultValues
        extras = []
        run()
    }

    func set(_ index: Int, to value: Double) {
        guard values.indices.contains(index), values[index] != value else { return }
        values[index] = value
        run()
    }

    var isAvailable: Bool {
        guard let original else { return false }
        return original.kind == .rgb ? operation.worksOnColour : operation.worksOnGray
    }

    /// Always runs on the original, never on the previous result. Debounced so dragging a slider
    /// doesn't queue one job per step.
    func run() {
        pending?.cancel()
        guard let original, isAvailable, let gpu = GPU.shared else {
            result = nil
            resultHistogram = nil
            extras = []
            return
        }
        let op = operation
        let values = values
        isRunning = true
        pending = Task {
            try? await Task.sleep(for: .milliseconds(30))
            guard !Task.isCancelled else { return }
            let start = ContinuousClock.now
            let output: Result<(PDIImage, [ExtraImage]), Error> = await Task.detached(priority: .userInitiated) {
                Result {
                    (try op.apply(to: original, values: values, gpu: gpu),
                     try op.extraImages(for: original, values: values, gpu: gpu))
                }
            }.value
            let elapsed = start.duration(to: .now).components
            guard !Task.isCancelled else { return }
            isRunning = false
            switch output {
            case .success(let (image, extraImages)):
                result = image
                extras = extraImages
                resultHistogram = op.showsHistograms ? Histogram.counts(of: image) : nil
                lastMilliseconds = Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15
            case .failure(let error):
                extras = []
                errorMessage = error.localizedDescription
            }
        }
    }
}
