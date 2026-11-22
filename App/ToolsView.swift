import SwiftUI
import VelariumCore

/// The graded screen: pick an op, move its sliders, see original next to result, save a PNG.
struct ToolsView: View {
    @State private var model = ToolsModel()
    @State private var importing = false
    @State private var exporting = false
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                comparison
                controls
            }
            .padding()
            .background(.black)
            .foregroundStyle(.white)
            .navigationTitle("Tools")
            .toolbar {
                ToolbarItem { Button("Open PNG") { importing = true } }
                ToolbarItem { Button("Save PNG") { exporting = true }.disabled(model.result == nil) }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.png]) { result in
                if case .success(let url) = result { model.load(from: url) }
            }
            .fileExporter(
                isPresented: $exporting,
                document: model.result.map(PNGDocument.init),
                contentType: .png,
                defaultFilename: "\(model.operation.id).png"
            ) { _ in }
            .alert("Error", isPresented: .constant(model.errorMessage != nil)) {
                Button("OK") { model.errorMessage = nil }
            } message: {
                Text(model.errorMessage ?? "")
            }
        }
    }

    // Side by side on Mac and iPad, stacked on an iPhone held upright.
    private var comparison: some View {
        let layout = sizeClass == .compact ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            panel("Original", model.original)
            panel(resultCaption, model.result)
        }
    }

    private var resultCaption: String {
        guard let ms = model.lastMilliseconds, model.result != nil else { return "Result" }
        return String(format: "Result · %.1f ms", ms)
    }

    private func panel(_ title: String, _ image: PDIImage?) -> some View {
        VStack(spacing: 4) {
            Group {
                if let cg = image?.makeCGImage() {
                    Image(decorative: cg, scale: 1).resizable().interpolation(.none).scaledToFit()
                } else {
                    Rectangle().fill(.white.opacity(0.08))
                        .overlay(Text("No image").foregroundStyle(.secondary))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Operation", selection: Binding(
                get: { model.operation.id },
                set: { id in if let op = Operations.all.first(where: { $0.id == id }) { model.select(op) } }
            )) {
                ForEach(OperationFamily.allCases, id: \.self) { family in
                    let ops = Operations.all.filter { $0.family == family }
                    if !ops.isEmpty {
                        Section(family.rawValue) {
                            ForEach(ops, id: \.id) { op in Text(op.name).tag(op.id) }
                        }
                    }
                }
            }

            if model.original != nil && !model.isAvailable {
                Text("\(model.operation.name) needs a colour image.").foregroundStyle(.yellow)
            }

            ForEach(Array(model.operation.parameters.enumerated()), id: \.element.id) { index, parameter in
                HStack {
                    Text(parameter.label).frame(width: 110, alignment: .leading)
                    Slider(
                        value: Binding(get: { model.values[index] }, set: { model.values[index] = $0; model.run() }),
                        in: parameter.range,
                        step: parameter.step
                    )
                    .tint(.yellow)
                    Text(String(format: parameter.step < 1 ? "%.2f" : "%.0f", model.values[index]))
                        .monospacedDigit().frame(width: 50, alignment: .trailing)
                }
            }
        }
        .frame(maxWidth: 640)
    }
}
