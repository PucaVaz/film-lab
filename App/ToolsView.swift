import Charts
import SwiftUI
import VelariumCore

/// Ferramentas, the graded screen: pick an op, move its controls, see original next to result, save a PNG.
struct ToolsView: View {
    @Bindable var model: ToolsModel
    /// False inside Officina, where the image comes from the gallery.
    var allowsOpen = true

    @State private var importing = false
    @State private var exporting = false
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        VStack(spacing: 12) {
            comparison
            if !model.extras.isEmpty {
                HStack(spacing: 8) {
                    ForEach(Array(model.extras.enumerated()), id: \.offset) { index, extra in
                        ImagePanel(title: extra.title, image: extra.image, identifier: "extra-\(index)")
                    }
                }
                .frame(maxHeight: 180)
            }
            if model.operation.showsHistograms, let before = model.originalHistogram {
                HStack(spacing: 12) {
                    HistogramChart(counts: before, title: "Histograma original")
                        .accessibilityIdentifier("histogram-original")
                    if let after = model.resultHistogram {
                        HistogramChart(counts: after, title: "Histograma equalizado")
                            .accessibilityIdentifier("histogram-result")
                    }
                }
                .frame(height: 110)
            }
            controls
        }
        .padding()
        .background(Palette.nero)
        .foregroundStyle(Palette.travertine)
        .toolbar {
            if allowsOpen {
                ToolbarItem { Button("Abrir PNG", systemImage: "folder") { importing = true } }
            }
            ToolbarItem {
                Button("Salvar PNG", systemImage: "square.and.arrow.down") { exporting = true }
                    .disabled(model.result == nil)
                    .accessibilityIdentifier("tools-save-png")
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.png]) { result in
            if case .success(let url) = result { model.load(from: url) }
        }
        .fileExporter(
            isPresented: $exporting,
            document: model.result.map { PNGDocument(image: $0) },
            contentType: .png,
            defaultFilename: "\(model.operation.id).png"
        ) { result in
            if case .failure(let error) = result { model.errorMessage = error.localizedDescription }
        }
        .alert("Erro", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    // Side by side on Mac and iPad, stacked on an iPhone held upright.
    private var comparison: some View {
        let layout = sizeClass == .compact
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            ImagePanel(title: "Original", image: model.original, identifier: "original")
            ImagePanel(title: resultCaption, image: model.result, busy: model.isRunning, identifier: "result")
        }
    }

    /// Colour-only ops on gray, or gray-only ops on colour: the message replaces the controls.
    private var cannotRunOnCurrentImage: Bool {
        model.original != nil && !model.isAvailable
    }

    private var resultCaption: String {
        guard let ms = model.lastMilliseconds, model.result != nil else { return "Resultado" }
        return String(format: "Resultado · %.1f ms", ms)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            // A Menu, not a Picker: the macOS Picker drops the second Text, a Menu button shows it
            // as a subtitle, so the list tells the ops apart at a glance.
            Menu {
                ForEach(OperationFamily.allCases, id: \.self) { family in
                    Section(family.rawValue) {
                        ForEach(Operations.all.filter { $0.family == family }, id: \.id) { op in
                            Button { model.select(op) } label: {
                                Text(!op.worksOnGray ? "\(op.name) (só colorida)" : !op.worksOnColour ? "\(op.name) (só cinza)" : op.name)
                                Text("\(op.summary) (\(op.formula))")
                            }
                        }
                    }
                }
            } label: {
                Text(model.operation.name)
            }
            .tint(Palette.lutea)
            .accessibilityIdentifier("op-picker")

            VStack(alignment: .leading, spacing: 2) {
                Text(model.operation.summary)
                Text(model.operation.formula).font(.body.monospaced()).foregroundStyle(Palette.lutea)
            }
            .font(.callout)
            .accessibilityIdentifier("op-summary")

            if model.original == nil {
                Text(allowsOpen ? "Abra um PNG para começar." : "Carregando a foto…")
                    .foregroundStyle(.secondary)
            } else if cannotRunOnCurrentImage {
                Text(model.operation.worksOnGray
                     ? "\(model.operation.name) só vale para imagens em tons de cinza."
                     : "\(model.operation.name) precisa de uma imagem colorida.")
                    .foregroundStyle(Palette.lutea)
                    .accessibilityIdentifier("needs-colour")
            }

            if !cannotRunOnCurrentImage {
                ForEach(Array(model.operation.parameters.enumerated()), id: \.element.id) { index, parameter in
                    ParameterControl(parameter: parameter, value: Binding(
                        get: { model.values.indices.contains(index) ? model.values[index] : parameter.defaultValue },
                        set: { model.set(index, to: $0) }
                    ))
                }
            }
        }
        .frame(maxWidth: 680)
    }
}

/// A slider, or a segmented picker for parameters with named choices.
struct ParameterControl: View {
    let parameter: Parameter
    @Binding var value: Double
    @Environment(\.horizontalSizeClass) private var sizeClass

    private static let regularLabelWidth: CGFloat = 150

    // On an upright iPhone the label goes above the control, so segmented options keep their full names.
    var body: some View {
        if sizeClass == .compact {
            VStack(alignment: .leading, spacing: 4) {
                Text(parameter.label)
                control
            }
        } else {
            HStack {
                Text(parameter.label).frame(width: Self.regularLabelWidth, alignment: .leading)
                control
            }
        }
    }

    @ViewBuilder
    private var control: some View {
        HStack {
            if let choices = parameter.choices {
                Picker(parameter.label, selection: Binding(get: { Int(value.rounded()) }, set: { value = Double($0) })) {
                    ForEach(Array(choices.enumerated()), id: \.offset) { index, name in
                        Text(name).tag(index)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityIdentifier("param-\(parameter.id)")
            } else {
                Slider(value: $value, in: parameter.range, step: parameter.step)
                    .tint(Palette.lutea)
                    .accessibilityIdentifier("param-\(parameter.id)")
                Text(String(format: parameter.step < 1 ? "%.2f" : "%.0f", value))
                    .monospacedDigit()
                    .frame(width: 52, alignment: .trailing)
            }
        }
    }
}

struct ImagePanel: View {
    let title: String
    let image: PDIImage?
    var busy = false
    /// Lets UI tests check whether the panel holds an image ("vazio" when it doesn't).
    var identifier: String


    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                if let cgImage = image?.makeCGImage() {
                    Image(decorative: cgImage, scale: 1)
                        .resizable()
                        .interpolation(.none)
                        .scaledToFit()
                } else {
                    Rectangle()
                        .fill(Palette.travertine.opacity(0.06))
                        .overlay(Text("Nulla dies sine imagine.").italic().foregroundStyle(.secondary))
                }
                if busy {
                    ProgressView().tint(Palette.lutea)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("\(identifier)-image")
            .accessibilityValue(image.map { "\($0.width)×\($0.height)" } ?? "vazio")
            Text(title).font(.caption).foregroundStyle(.secondary)
                .accessibilityIdentifier("\(identifier)-caption")
        }
    }
}

struct HistogramChart: View {
    let counts: [Int]
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Chart {
                ForEach(0..<counts.count, id: \.self) { value in
                    BarMark(x: .value("Valor", value), y: .value("Pixels", counts[value]))
                        .foregroundStyle(Palette.lutea)
                }
            }
            .chartXScale(domain: 0...255)
            .chartYAxis(.hidden)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Ferramentas on its own, with Abrir PNG: the straight path the grader uses.
/// The arrows step through the gallery; Galeria shows it as a grid.
struct ToolsWindow: View {
    @State private var model = ToolsModel()
    @State private var showingGallery = false
    private let volumen = Volumen.shared

    var body: some View {
        NavigationStack {
            ToolsView(model: model)
                .navigationTitle("Ferramentas")
                .toolbar {
                    ToolbarItemGroup(placement: .navigation) {
                        Button("Imagem anterior", systemImage: "chevron.left") { model.step(-1) }
                            .keyboardShortcut(.leftArrow, modifiers: .command)
                            .accessibilityIdentifier("tools-previous")
                        if let position {
                            Text(position).monospacedDigit().foregroundStyle(.secondary)
                                .accessibilityIdentifier("tools-position")
                        }
                        Button("Próxima imagem", systemImage: "chevron.right") { model.step(1) }
                            .keyboardShortcut(.rightArrow, modifiers: .command)
                            .accessibilityIdentifier("tools-next")
                    }
                    ToolbarItem {
                        Button("Galeria", systemImage: "square.grid.2x2") { showingGallery = true }
                            .accessibilityIdentifier("tools-gallery")
                    }
                }
        }
        .sheet(isPresented: $showingGallery) {
            GalleryView(current: model.shot) { model.open($0) }
        }
        #if os(macOS)
        .frame(minWidth: 960, minHeight: 680)
        #endif
    }

    /// "3/12" when the image on screen is in the gallery.
    private var position: String? {
        guard let shot = model.shot, let index = volumen.shots.firstIndex(where: { $0.id == shot.id }) else { return nil }
        return "\(index + 1)/\(volumen.shots.count)"
    }
}

/// Every photo and imported PNG in the gallery; picking one hands it to the caller (Ferramentas or Officina).
struct GalleryView: View {
    let current: Shot?
    let choose: (Shot) -> Void
    @Environment(\.dismiss) private var dismiss
    private let volumen = Volumen.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                if volumen.shots.isEmpty {
                    Text("Nulla dies sine imagine.").italic().foregroundStyle(.secondary).padding(.top, 80)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 4)], spacing: 4) {
                    ForEach(volumen.shots) { shot in
                        Button { choose(shot); dismiss() } label: {
                            ShotThumbnail(shot: shot)
                                .overlay {
                                    if shot.id == current?.id {
                                        Rectangle().stroke(Palette.lutea, lineWidth: 3)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("gallery-item")
                    }
                }
                .padding(8)
            }
            .background(Palette.nero)
            .navigationTitle("Galeria")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
        #if os(macOS)
        .frame(minWidth: 640, minHeight: 480)
        #endif
    }
}
