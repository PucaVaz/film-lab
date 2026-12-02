import SwiftUI
import VelariumCore

/// The editor ("Officina", a Roman workshop). Tab 1 changes the film, tab 2 runs the 17 operations
/// on the photo's original.
struct OfficinaView: View {
    @State var shot: Shot
    @State private var tab = 0
    @State private var original: PDIImage?
    @State private var tools = ToolsModel()
    @State private var loadError: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // The arrows live in the view, not the toolbar: macOS sheets don't show .navigation items.
                HStack {
                    Button("Imagem anterior", systemImage: "chevron.left") { step(-1) }
                        .labelStyle(.iconOnly)
                        .keyboardShortcut(.leftArrow, modifiers: [])
                        .accessibilityIdentifier("officina-previous")
                    if let index = Volumen.shared.shots.firstIndex(where: { $0.id == shot.id }) {
                        Text("\(index + 1)/\(Volumen.shared.shots.count)").monospacedDigit().foregroundStyle(.secondary)
                    }
                    Button("Próxima imagem", systemImage: "chevron.right") { step(1) }
                        .labelStyle(.iconOnly)
                        .keyboardShortcut(.rightArrow, modifiers: [])
                        .accessibilityIdentifier("officina-next")
                    Picker("Aba", selection: $tab) {
                        Text("Filme").tag(0)
                        Text("Ferramentas").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityIdentifier("officina-tab")
                }
                .padding()

                if let original {
                    Group {
                        if tab == 0 {
                            FilmTab(shot: $shot, original: original)
                        } else {
                            ToolsView(model: tools, allowsOpen: false)
                        }
                    }
                    // A new photo starts the film tab fresh (its preview is cached per original).
                    .id(shot.id)
                } else if let loadError {
                    Text(loadError).foregroundStyle(Palette.lutea).frame(maxHeight: .infinity)
                } else {
                    ProgressView().tint(Palette.lutea).frame(maxHeight: .infinity)
                }
            }
            .background(Palette.nero)
            .navigationTitle("Officina")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fechar") { dismiss() }
                        .accessibilityIdentifier("officina-close")
                }
                ToolbarItem(placement: .destructiveAction) {
                    Button("Apagar", systemImage: "trash", role: .destructive) {
                        Volumen.shared.delete(shot)
                        dismiss()
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        #if os(macOS)
        .frame(minWidth: 960, minHeight: 720)
        #else
        .statusBarHidden()
        #endif
        .task(id: shot.id) {
            do {
                let image = try Volumen.shared.original(of: shot)
                original = image
                tools.setOriginal(image)
            } catch {
                loadError = error.localizedDescription
            }
        }
        .onDisappear { Volumen.shared.update(shot) }
    }

    /// Saves this photo's film, then moves to the previous (−1) or next (+1) one, wrapping at the ends.
    private func step(_ offset: Int) {
        let volumen = Volumen.shared
        volumen.update(shot)
        let shots = volumen.shots
        guard let index = shots.firstIndex(where: { $0.id == shot.id }), shots.count > 1 else { return }
        loadError = nil
        original = nil
        shot = shots[(index + offset + shots.count) % shots.count]
    }
}

/// First tool of the editor: choose the film and fine-tune its five stages.
struct FilmTab: View {
    @Binding var shot: Shot
    let original: PDIImage

    @State private var working: PDIImage?
    @State private var rendered: CGImage?
    @State private var showOriginal = false
    @State private var renderTask: Task<Void, Never>?
    @State private var exportDocument: PNGDocument?
    @State private var exporting = false
    @State private var saving = false

    private static let renderer = GPU.shared.map { FilmRenderer(gpu: $0) }

    var body: some View {
        VStack(spacing: 12) {
            preview
            stockPicker
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    stage("Tom") {
                        slider("Exposição", \.exposure, -2...2)
                        slider("Curva log", \.logMix, 0...1)
                        slider("Gama γ", \.gamma, 0.5...2)
                    }
                    stage("Cor") {
                        slider("Temperatura", \.warmth, -1...1)
                        slider("Saturação", \.saturation, 0...2)
                        slider("Desbotado", \.fade, 0...0.3)
                    }
                    stage("Halação") {
                        slider("Intensidade", \.halation, 0...1)
                        slider("Limiar", \.halationThreshold, 0.4...0.98)
                    }
                    stage("Suavidade") {
                        slider("Suavidade", \.softness, 0...1)
                    }
                    stage("Grão") {
                        slider("Grão", \.grain, 0...0.15)
                    }
                }
                .padding(.horizontal)
            }
            HStack {
                Button("Restaurar filme") { shot.look = shot.stock.look }
                Spacer()
                if saving { ProgressView().controlSize(.small).tint(Palette.lutea) }
                Button("Salvar PNG", systemImage: "square.and.arrow.down") { export() }
                    .accessibilityIdentifier("film-save-png")
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.lutea)
                    .foregroundStyle(Palette.nero)
                    .disabled(saving)
            }
            .padding([.horizontal, .bottom])
        }
        .foregroundStyle(Palette.travertine)
        .task {
            if let gpu = GPU.shared { working = try? gpu.resized(original, maxSide: 1600) }
            rerender()
        }
        .onChange(of: shot.look) { rerender() }
        .fileExporter(isPresented: $exporting, document: exportDocument, contentType: .png,
                      defaultFilename: "velarium-\(shot.stock.name).png") { _ in }
    }

    private var preview: some View {
        Group {
            if showOriginal, let cg = (working ?? original).makeCGImage() {
                previewImage(cg)
            } else if let rendered {
                previewImage(rendered)
            } else {
                ProgressView().tint(Palette.lutea)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in showOriginal = true }
            .onEnded { _ in showOriginal = false })
    }

    /// The badge sits on the image itself, so it stays inside the picture at any aspect ratio.
    private func previewImage(_ cgImage: CGImage) -> some View {
        Image(decorative: cgImage, scale: 1)
            .resizable()
            .scaledToFit()
            .overlay(alignment: .bottomLeading) {
                Text(showOriginal ? "Original" : "Segure para ver o original")
                    .font(.caption2)
                    .padding(6)
                    .background(.black.opacity(0.5), in: Capsule())
                    .padding(8)
            }
    }

    private var stockPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 18) {
                ForEach(FilmStock.all) { stock in
                    Button {
                        shot.stockID = stock.id
                        shot.look = stock.look
                    } label: {
                        Text(stock.name.uppercased())
                            .font(.cameraLabel)
                            .foregroundStyle(stock.id == shot.stockID ? Palette.lutea : Palette.travertine)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("stock-\(stock.id)")
                }
            }
            .padding(.horizontal)
        }
    }

    private func stage<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(Palette.bronze)
            content()
        }
    }

    private func slider(_ label: String, _ key: WritableKeyPath<FilmLook, Float>, _ range: ClosedRange<Double>) -> some View {
        HStack {
            Text(label).frame(width: 110, alignment: .leading)
            Slider(value: Binding(
                get: { Double(shot.look[keyPath: key]) },
                set: { shot.look[keyPath: key] = Float($0) }
            ), in: range)
            .tint(Palette.lutea)
            .accessibilityIdentifier("film-slider-\(label)")
            Text(String(format: "%.2f", shot.look[keyPath: key]))
                .monospacedDigit()
                .frame(width: 44, alignment: .trailing)
        }
    }

    private func rerender() {
        renderTask?.cancel()
        guard let image = working, let renderer = Self.renderer else { return }
        let look = shot.look
        renderTask = Task {
            try? await Task.sleep(for: .milliseconds(20))
            guard !Task.isCancelled else { return }
            let output = await Task.detached(priority: .userInitiated) {
                try? renderer.render(image, look: look)
            }.value
            guard !Task.isCancelled else { return }
            rendered = output?.makeCGImage()
        }
    }

    /// Renders the full-size original with the current film, then asks where to save it.
    private func export() {
        guard let renderer = Self.renderer else { return }
        let image = original
        let look = shot.look
        saving = true
        Task {
            let output = await Task.detached(priority: .userInitiated) {
                try? renderer.render(image, look: look)
            }.value
            saving = false
            if let output {
                exportDocument = PNGDocument(image: output)
                exporting = true
            }
        }
    }
}
