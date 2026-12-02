#if os(macOS)
import SwiftUI
import VelariumCore

/// Mac: Photo Booth style. Big live preview, a bar with the red shutter in the middle and
/// "Efeitos" on the right (the 3×3 film grid), and the filmstrip of shots along the bottom.
struct PhotoBoothView: View {
    @State private var model = CameraModel()
    @State private var importing = false
    @State private var editing: Shot?
    @State private var importError: String?
    @State private var showingGallery = false
    @State private var picked: Shot?
    @Environment(\.openWindow) private var openWindow
    private let volumen = Volumen.shared

    var body: some View {
        VStack(spacing: 0) {
            preview
            bar
            filmstrip
        }
        .background(Palette.nero)
        .preferredColorScheme(.dark)
        .frame(minWidth: 820, minHeight: 640)
        .task { await model.start() }
        .onDisappear { model.camera.stop() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.png]) { result in
            do {
                editing = try volumen.importPNG(from: result.get())
            } catch {
                importError = error.localizedDescription
            }
        }
        .sheet(item: $editing) { shot in OfficinaView(shot: shot) }
        // Officina opens once the grid has closed; macOS won't swap one sheet for another directly.
        .sheet(isPresented: $showingGallery, onDismiss: { editing = picked; picked = nil }) {
            GalleryView(current: nil) { picked = $0 }
        }
        .alert("Erro", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK") { importError = nil }
        } message: { Text(importError ?? "") }
    }

    private var preview: some View {
        ZStack {
            Color.black
            if let renderer = model.renderer {
                CameraPreview(renderer: renderer)
            }
            CameraOverlay(model: model)
            if model.cameraDenied {
                Text("Permita o acesso à câmera em Ajustes do Sistema › Privacidade › Câmera.\nVocê ainda pode importar PNGs.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Palette.travertine)
            }
            if model.flash {
                Color.white.allowsHitTesting(false)
            }
        }
        .aspectRatio(16 / 10, contentMode: .fit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }

    private var bar: some View {
        ZStack {
            HStack(spacing: 14) {
                Button("Importar PNG", systemImage: "square.and.arrow.down") { importing = true }
                Button("Ferramentas", systemImage: "slider.horizontal.3") { openWindow(id: "ferramentas") }
                Button("Galeria", systemImage: "square.grid.2x2") { showingGallery = true }
                    .accessibilityIdentifier("main-gallery")
                Spacer()
                if model.showsGrid {
                    Button("Página anterior", systemImage: "chevron.left") { model.turnPage(-1) }
                        .labelStyle(.iconOnly)
                        .keyboardShortcut(.leftArrow, modifiers: [])
                    Text("\(model.page + 1)/\(CameraModel.pageCount)")
                        .monospacedDigit()
                        .accessibilityIdentifier("effects-page")
                    Button("Próxima página", systemImage: "chevron.right") { model.turnPage(1) }
                        .labelStyle(.iconOnly)
                        .keyboardShortcut(.rightArrow, modifiers: [])
                }
                Text(model.title.uppercased())
                    .font(.cameraLabel)
                    .foregroundStyle(Palette.lutea)
                Button(model.showsGrid ? "Fechar efeitos" : "Efeitos") { model.showsGrid.toggle() }
            }
            .buttonStyle(.bordered)
            .padding(.horizontal, 16)

            Button { model.shoot() } label: {
                ZStack {
                    Circle().fill(Palette.russa).frame(width: 52, height: 52)
                    Image(systemName: "camera.fill").foregroundStyle(.white)
                }
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.return, modifiers: [])
            .accessibilityLabel("Fotografar")
            .accessibilityIdentifier("shutter")
            .overlay(alignment: .leading) {
                Picker("Quadros por segundo", selection: $model.fps) {
                    ForEach(CameraModel.fpsOptions, id: \.self) { fps in
                        Text(fps == 0 ? "Máx fps" : "\(fps.formatted()) fps").tag(fps)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
                .offset(x: 52 + 16)
                .accessibilityIdentifier("fps-menu")
            }
        }
        .frame(height: 72)
        .background(LinearGradient(colors: [Color(white: 0.22), Color(white: 0.12)], startPoint: .top, endPoint: .bottom))
    }

    private var filmstrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if volumen.shots.isEmpty {
                    Text("Nulla dies sine imagine.")
                        .italic()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                }
                ForEach(volumen.shots) { shot in
                    Button { editing = shot } label: {
                        ShotThumbnail(shot: shot)
                            .frame(width: 96, height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("shot-thumbnail")
                    .contextMenu {
                        Button("Apagar", role: .destructive) { volumen.delete(shot) }
                    }
                }
            }
            .padding(8)
        }
        .frame(height: 92)
        .background(Color(white: 0.08))
    }
}
#endif
