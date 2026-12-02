import MetalKit
import SwiftUI
import VelariumCore

/// Draws the live camera with the film applied, or the 3×3 grid of every film at once.
@MainActor
final class FilmPreviewRenderer: NSObject, MTKViewDelegate {
    let gpu: GPU
    let camera: CameraController
    var look: FilmLook = FilmStock.default.look
    var showsGrid = false

    private let mainFilm: FilmRenderer
    private let gridFilm: FilmRenderer
    private var work: MTLTexture?
    private var filmed: MTLTexture?
    private var cellInput: MTLTexture?
    private var cellOutput: MTLTexture?
    private var frame: UInt32 = 0
    private var lastDrawn: DrawKey?

    /// What a drawn picture depends on. Same key, same picture, so a held low-fps frame isn't redrawn
    /// (its grain would otherwise flicker on a frozen image).
    private struct DrawKey: Equatable {
        var cameraFrame: Int
        var look: FilmLook
        var showsGrid: Bool
        var size: CGSize
    }

    init(gpu: GPU, camera: CameraController) {
        self.gpu = gpu
        self.camera = camera
        self.mainFilm = FilmRenderer(gpu: gpu)
        self.gridFilm = FilmRenderer(gpu: gpu)
    }

    struct ResampleParams {
        var dstOriginX: Int32
        var dstOriginY: Int32
        var dstWidth: Int32
        var dstHeight: Int32
        var mirror: Int32
        var fill: Int32
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    private func texture(_ existing: MTLTexture?, width: Int, height: Int) throws -> MTLTexture {
        if let existing, existing.width == width, existing.height == height { return existing }
        return try gpu.makeTexture(width: width, height: height, format: .bgra8Unorm, private: true)
    }

    func draw(in view: MTKView) {
        let key = DrawKey(cameraFrame: camera.frameNumber, look: look, showsGrid: showsGrid, size: view.drawableSize)
        guard key != lastDrawn else { return }
        guard let drawable = view.currentDrawable,
              let current = camera.currentTexture(),
              let commands = gpu.queue.makeCommandBuffer(),
              let encoder = commands.makeComputeCommandEncoder()
        else { return }
        let (cameraTexture, keepAlive) = current
        frame &+= 1
        let target = drawable.texture
        let mirror: Int32 = camera.isMirrored ? 1 : 0

        do {
            if showsGrid {
                let cellW = target.width / 3, cellH = target.height / 3
                let input = try texture(cellInput, width: cellW, height: cellH)
                let output = try texture(cellOutput, width: cellW, height: cellH)
                cellInput = input
                cellOutput = output
                try gpu.encode("resample", on: encoder, textures: [cameraTexture, input],
                               params: ResampleParams(dstOriginX: 0, dstOriginY: 0, dstWidth: Int32(cellW),
                                                      dstHeight: Int32(cellH), mirror: mirror, fill: 1))
                for (index, stock) in FilmStock.grid.enumerated() {
                    try gridFilm.encode(look: stock.look, input: input, output: output, seed: frame, encoder: encoder)
                    try gpu.encode("resample", on: encoder, textures: [output, target],
                                   params: ResampleParams(dstOriginX: Int32((index % 3) * cellW),
                                                          dstOriginY: Int32((index / 3) * cellH),
                                                          dstWidth: Int32(cellW), dstHeight: Int32(cellH),
                                                          mirror: 0, fill: 0),
                                   grid: MTLSize(width: cellW, height: cellH, depth: 1))
                }
            } else {
                // Work at the screen's shape but at most 1280 px wide or tall (cropped to fill),
                // so a 4K camera or a Retina window doesn't cost 4K of film work per frame.
                let scale = min(1, 1280 / Double(max(target.width, target.height)))
                let w = max(1, Int(Double(target.width) * scale)), h = max(1, Int(Double(target.height) * scale))
                let input = try texture(work, width: w, height: h)
                let output = try texture(filmed, width: w, height: h)
                work = input
                filmed = output
                try gpu.encode("resample", on: encoder, textures: [cameraTexture, input],
                               params: ResampleParams(dstOriginX: 0, dstOriginY: 0, dstWidth: Int32(w),
                                                      dstHeight: Int32(h), mirror: mirror, fill: 1))
                try mainFilm.encode(look: look, input: input, output: output, seed: frame, encoder: encoder)
                try gpu.encode("resample", on: encoder, textures: [output, target],
                               params: ResampleParams(dstOriginX: 0, dstOriginY: 0, dstWidth: Int32(target.width),
                                                      dstHeight: Int32(target.height), mirror: 0, fill: 0))
            }
        } catch {
            encoder.endEncoding()
            return
        }
        encoder.endEncoding()
        lastDrawn = key
        commands.present(drawable)
        commands.addCompletedHandler { _ in _ = keepAlive }
        commands.commit()
    }
}

#if os(iOS)
typealias PlatformViewRepresentable = UIViewRepresentable
#else
typealias PlatformViewRepresentable = NSViewRepresentable
#endif

/// SwiftUI wrapper around the MTKView that shows the camera.
struct CameraPreview: PlatformViewRepresentable {
    let renderer: FilmPreviewRenderer

    private func makeView() -> MTKView {
        let view = MTKView(frame: .zero, device: renderer.gpu.device)
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = false          // the film kernels write straight into the screen texture
        view.preferredFramesPerSecond = 30
        view.delegate = renderer
        #if os(iOS)
        view.backgroundColor = .black
        #endif
        return view
    }

    #if os(iOS)
    func makeUIView(context: Context) -> MTKView { makeView() }
    func updateUIView(_ view: MTKView, context: Context) {}
    #else
    func makeNSView(context: Context) -> MTKView { makeView() }
    func updateNSView(_ view: MTKView, context: Context) {}
    #endif
}

/// Shared state for the camera screens on iPhone and Mac.
@MainActor @Observable
final class CameraModel {
    let camera: CameraController
    let renderer: FilmPreviewRenderer?
    var stock: FilmStock = .default {
        didSet { renderer?.look = stock.look }
    }
    var showsGrid = false {
        didSet { updateRendererGrid() }
    }
    /// 0 is the film page; 1 and 2 are the course operations in `CameraEffect.pages`.
    var page = 0 {
        didSet { updateRendererGrid() }
    }
    /// A course operation chosen from pages 1 and 2. It replaces the film in the viewfinder and in the shot.
    var effect: CameraEffect?
    /// Newest processed frame per effect id (plus `normalID` for the untouched frame).
    private(set) var effectFrames: [String: CGImage] = [:]
    nonisolated static let normalID = "normal"
    static let pageCount = CameraEffect.pages.count + 1
    var flash = false
    var cameraDenied = false
    /// Preview frame rate cap from the menu next to the shutter; 0 is "Máx" (every camera frame).
    var fps: Double = 0 {
        didSet { camera.setFrameRate(fps) }
    }
    static let fpsOptions: [Double] = [0, 15, 10, 5, 2, 1, 0.5]

    /// Name shown in the bar: the effect when one is on, otherwise the film.
    var title: String { effect?.name ?? stock.name }

    init() {
        let gpu = GPU.shared
        let camera = CameraController(gpu: gpu)
        self.camera = camera
        renderer = gpu.map { FilmPreviewRenderer(gpu: $0, camera: camera) }
    }

    private func updateRendererGrid() {
        // The effect pages cover the whole preview, so only the film page needs the Metal grid.
        renderer?.showsGrid = showsGrid && page == 0
    }

    func start() async {
        // UI tests run without a camera and must not hit the permission prompt.
        guard !UITestSupport.isActive else { return }
        cameraDenied = !(await camera.start())
        guard !cameraDenied else { return }
        await runEffects()
    }

    /// Keeps `effectFrames` fresh for whatever is on screen: a whole effect page, or the chosen effect.
    /// The ops are the CPU/GPU round-trip versions from Ferramentas, so frames are small.
    // ponytail: polls the newest camera frame in a loop; drive it from the camera callback if it ever lags.
    private func runEffects() async {
        var seed = 0
        var last: (frame: Int, ids: [String])?
        while !Task.isCancelled {
            let onPage = showsGrid && page > 0
            let wanted: [CameraEffect?] = onPage ? CameraEffect.pages[page - 1] : showsGrid ? [] : effect.map { [Optional($0)] } ?? []
            guard !wanted.isEmpty, let gpu = GPU.shared else {
                try? await Task.sleep(for: .milliseconds(100))
                continue
            }
            // A held low-fps frame with the same effects on screen: nothing new to compute.
            let ids = wanted.map { $0?.id ?? CameraModel.normalID }, cameraFrame = camera.frameNumber
            if let last, last.frame == cameraFrame, last.ids == ids {
                try? await Task.sleep(for: .milliseconds(15))
                continue
            }
            last = (cameraFrame, ids)
            seed += 1
            let camera = camera, maxSide = onPage ? 320 : 720, frameSeed = seed
            let frames: [String: CGImage] = await Task.detached(priority: .userInitiated) {
                guard let frame = camera.captureImage(maxSide: maxSide) else { return [:] }
                var out: [String: CGImage] = [:]
                for effect in wanted {
                    let image = effect == nil ? frame : try? effect!.apply(to: frame, gpu: gpu, seed: frameSeed)
                    out[effect?.id ?? CameraModel.normalID] = image?.makeCGImage()
                }
                return out
            }.value
            effectFrames.merge(frames) { $1 }
            try? await Task.sleep(for: .milliseconds(15))
        }
    }

    func shoot() {
        guard let image = camera.captureImage() else { return }
        if let effect, let gpu = GPU.shared {
            // The effect is baked into the saved PNG; the shot then has no film on top.
            Task {
                let result = await Task.detached { try? effect.apply(to: image, gpu: gpu, seed: Int.random(in: 0..<100)) }.value
                if let result { Volumen.shared.add(result, stock: .none) }
            }
        } else {
            Volumen.shared.add(image, stock: stock)
        }
        flash = true
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            flash = false
        }
    }

    func choose(_ stock: FilmStock) {
        self.stock = stock
        effect = nil
        showsGrid = false
    }

    /// `nil` is the centre cell, "Normal": no effect and no film.
    func choose(_ effect: CameraEffect?) {
        if effect == nil { stock = .none }
        self.effect = effect
        showsGrid = false
    }

    func turnPage(_ offset: Int) {
        page = (page + offset + Self.pageCount) % Self.pageCount
    }

    func step(_ offset: Int) {
        effect = nil
        let all = FilmStock.all
        guard let index = all.firstIndex(of: stock) else { return }
        stock = all[(index + offset + all.count) % all.count]
    }
}

/// Film names over the 3×3 live grid; tapping one picks that film.
struct FilmGridOverlay: View {
    let model: CameraModel

    var body: some View {
        Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(0..<3, id: \.self) { row in
                GridRow {
                    ForEach(0..<3, id: \.self) { column in
                        let stock = FilmStock.grid[row * 3 + column]
                        Button { model.choose(stock) } label: {
                            Text(stock.name.uppercased())
                                .font(.system(size: 11, weight: .semibold).width(.expanded))
                                .foregroundStyle(stock == model.stock && model.effect == nil ? Palette.lutea : .white)
                                .shadow(radius: 2)
                                .padding(.bottom, 8)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                                .contentShape(Rectangle())
                                .border(Color.black, width: 1)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("grid-\(stock.id)")
                    }
                }
            }
        }
    }
}
