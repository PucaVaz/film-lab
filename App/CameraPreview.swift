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
        didSet { renderer?.showsGrid = showsGrid }
    }
    var flash = false
    var cameraDenied = false

    init() {
        let gpu = GPU.shared
        let camera = CameraController(gpu: gpu)
        self.camera = camera
        renderer = gpu.map { FilmPreviewRenderer(gpu: $0, camera: camera) }
    }

    func start() async {
        // UI tests run without a camera and must not hit the permission prompt.
        guard !UITestSupport.isActive else { return }
        cameraDenied = !(await camera.start())
    }

    func shoot() {
        guard let image = camera.captureImage() else { return }
        Volumen.shared.add(image, stock: stock)
        flash = true
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            flash = false
        }
    }

    func choose(_ stock: FilmStock) {
        self.stock = stock
        showsGrid = false
    }

    func step(_ offset: Int) {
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
                                .foregroundStyle(stock == model.stock ? Palette.lutea : .white)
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
