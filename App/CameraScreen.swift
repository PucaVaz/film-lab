#if os(iOS)
import SwiftUI
import VelariumCore

/// iPhone: opens straight on the camera, iOS 7 Camera style. The default film is already on.
/// Tap the film name or the three circles for the 3×3 grid, swipe the viewfinder to change film.
struct CameraScreen: View {
    @State private var model = CameraModel()
    @State private var showingVolumen = false
    @State private var showingTools = false
    private let volumen = Volumen.shared

    var body: some View {
        VStack(spacing: 0) {
            topBar
            viewfinder
            filmStrip
            bottomBar
        }
        .background(Color.black)
        .statusBarHidden()
        .task { await model.start() }
        .sheet(isPresented: $showingVolumen) { VolumenView() }
        .sheet(isPresented: $showingTools) { ToolsWindow() }
    }

    private var topBar: some View {
        HStack {
            Button { showingTools = true } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .accessibilityLabel("Ferramentas")
            .accessibilityIdentifier("tools-button")
            Spacer()
            Button { model.showsGrid.toggle() } label: {
                Text(model.title.uppercased())
                    .font(.cameraLabel)
                    .foregroundStyle(Palette.lutea)
            }
            .accessibilityIdentifier("film-name")
            Spacer()
            Button { model.camera.switchCamera() } label: {
                Image(systemName: "arrow.triangle.2.circlepath.camera")
            }
            .accessibilityLabel("Trocar câmera")
        }
        .font(.title3)
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .frame(height: 48)
    }

    private var viewfinder: some View {
        ZStack {
            if let renderer = model.renderer {
                CameraPreview(renderer: renderer)
            }
            CameraOverlay(model: model)
            if model.showsGrid {
                // Page dots: swipe left or right to see the course operations.
                HStack(spacing: 6) {
                    ForEach(0..<CameraModel.pageCount, id: \.self) { index in
                        Circle().fill(index == model.page ? Palette.lutea : .white.opacity(0.5)).frame(width: 6, height: 6)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, 6)
                .allowsHitTesting(false)
            }
            if model.cameraDenied {
                Text("Permita o acesso à câmera em Ajustes para fotografar.\nVocê ainda pode importar PNGs no Volumen.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Palette.travertine)
                    .padding()
            }
            if model.flash {
                Color.white.allowsHitTesting(false)
            }
        }
        .aspectRatio(3 / 4, contentMode: .fit)
        .frame(maxHeight: .infinity)
        .clipped()
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("viewfinder")
        .gesture(DragGesture(minimumDistance: 30).onEnded { value in
            let offset = value.translation.width < -30 ? 1 : value.translation.width > 30 ? -1 : 0
            guard offset != 0 else { return }
            if model.showsGrid { model.turnPage(offset) } else { model.step(offset) }
        })
    }

    /// Film names in a row above the shutter, like VIDEO / PHOTO / SQUARE in iOS 7.
    private var filmStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 22) {
                    ForEach(FilmStock.all) { stock in
                        Button { model.choose(stock) } label: {
                            Text(stock.name.uppercased())
                                .font(.cameraLabel)
                                .foregroundStyle(stock == model.stock && model.effect == nil ? Palette.lutea : .white)
                        }
                        .id(stock.id)
                        .accessibilityIdentifier("strip-\(stock.id)")
                    }
                }
                .padding(.horizontal, 160)
            }
            .frame(height: 36)
            .onChange(of: model.stock) {
                withAnimation { proxy.scrollTo(model.stock.id, anchor: .center) }
            }
            .onAppear { proxy.scrollTo(model.stock.id, anchor: .center) }
        }
    }

    private var bottomBar: some View {
        HStack {
            Button { showingVolumen = true } label: {
                Group {
                    if let last = volumen.shots.first, let thumb = volumen.thumbnails[last.id] {
                        Image(decorative: thumb, scale: 1).resizable().scaledToFill()
                    } else {
                        Color.white.opacity(0.15)
                    }
                }
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            .accessibilityLabel("Volumen")
            .accessibilityIdentifier("volumen-button")
            Spacer()
            Button { model.shoot() } label: {
                ZStack {
                    Circle().stroke(.white, lineWidth: 4).frame(width: 74, height: 74)
                    Circle().fill(.white).frame(width: 62, height: 62)
                }
            }
            .accessibilityLabel("Fotografar")
            .accessibilityIdentifier("shutter")
            Spacer()
            Button { model.showsGrid.toggle() } label: {
                Image(systemName: "circle.grid.cross")
                    .font(.title2)
                    .foregroundStyle(model.showsGrid ? Palette.lutea : .white)
                    .frame(width: 48, height: 48)
            }
            .accessibilityLabel("Filmes")
            .accessibilityIdentifier("film-grid-button")
        }
        .padding(.horizontal, 24)
        .frame(height: 120)
        .background(Color.black)
    }
}

/// Volumen on iPhone: grid of shots, import a PNG, open one in Officina.
struct VolumenView: View {
    private let volumen = Volumen.shared
    @State private var importing = false
    @State private var editing: Shot?
    @State private var importError: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                if volumen.shots.isEmpty {
                    Text("Nulla dies sine imagine.")
                        .italic()
                        .foregroundStyle(.secondary)
                        .padding(.top, 80)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 2)], spacing: 2) {
                    ForEach(volumen.shots) { shot in
                        Button { editing = shot } label: { ShotThumbnail(shot: shot) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("shot-thumbnail")
                    }
                }
            }
            .background(Palette.nero)
            .navigationTitle("Volumen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Câmera") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("Importar PNG", systemImage: "square.and.arrow.down") { importing = true }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.png]) { result in
                do {
                    editing = try volumen.importPNG(from: result.get())
                } catch {
                    importError = error.localizedDescription
                }
            }
            .fullScreenCover(item: $editing) { shot in OfficinaView(shot: shot) }
            .statusBarHidden()
            .alert("Erro", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
                Button("OK") { importError = nil }
            } message: { Text(importError ?? "") }
        }
        .preferredColorScheme(.dark)
    }
}
#endif

import SwiftUI

/// A square thumbnail with the film already applied.
struct ShotThumbnail: View {
    let shot: Shot
    private let volumen = Volumen.shared

    var body: some View {
        Color.white.opacity(0.08)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let thumb = volumen.thumbnails[shot.id] {
                    Image(decorative: thumb, scale: 1).resizable().scaledToFill()
                }
            }
            .clipped()
            // clipped() only clips drawing; without this a wide photo's hidden edges catch taps meant for its neighbours.
            .contentShape(Rectangle())
    }
}
