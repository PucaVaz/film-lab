import SwiftUI
import VelariumCore

/// A course operation used as a live camera effect: pages 2 and 3 of the Efeitos grid.
/// It runs the same `ImageOperation` as Ferramentas, with fixed values, on a small camera frame.
struct CameraEffect: Identifiable, Sendable {
    let name: String
    let operation: any ImageOperation
    var values: [String: Double] = [:]

    var id: String { name }

    /// Gray-only ops (equalisation) get the frame's luminance first. "seed" changes every frame,
    /// so the noise effects move like real grain.
    func apply(to frame: PDIImage, gpu: GPU, seed: Int) throws -> PDIImage {
        let input = operation.worksOnColour ? frame : grayscale(frame)
        let list = operation.parameters.map { p in
            p.id == "seed" ? Double(seed % 100) : values[p.id] ?? p.defaultValue
        }
        return try operation.apply(to: input, values: list, gpu: gpu)
    }

    /// Two 3×3 pages, same layout as the film page: `nil` in the centre is "Normal".
    static let pages: [[CameraEffect?]] = [
        [
            CameraEffect(name: "Limiar", operation: Threshold()),
            CameraEffect(name: "Log", operation: LogTransform()),
            CameraEffect(name: "Gama 0,5", operation: Gamma(), values: ["gamma": 0.5]),
            CameraEffect(name: "Equalização", operation: HistogramEqualization()),
            nil,
            CameraEffect(name: "Fatiamento", operation: IntensitySlicing()),
            CameraEffect(name: "Canal R", operation: RGBSplit()),
            CameraEffect(name: "Matiz H", operation: HSVSplit()),
            CameraEffect(name: "Ruído gaussiano", operation: GaussianNoise()),
        ],
        [
            CameraEffect(name: "Gaussiano", operation: GaussianBlur(), values: ["sigma": 3, "window": 13]),
            CameraEffect(name: "Mediana", operation: OrderStatisticFilter(kind: .median), values: ["window": 7]),
            CameraEffect(name: "Nitidez", operation: UnsharpMask(), values: ["k": 2]),
            CameraEffect(name: "Laplaciano", operation: Laplacian()),
            nil,
            CameraEffect(name: "Sobel", operation: Sobel()),
            CameraEffect(name: "Passa-alta", operation: FrequencyFilter(shape: .gaussian), values: ["type": 1, "d0": 10]),
            CameraEffect(name: "Butterworth", operation: FrequencyFilter(shape: .butterworth), values: ["d0": 20]),
            CameraEffect(name: "Sal e pimenta", operation: SaltAndPepperNoise()),
        ],
    ]
}

/// Luminance, Y = 0.299 R + 0.587 G + 0.114 B.
private func grayscale(_ image: PDIImage) -> PDIImage {
    guard image.kind == .rgb else { return image }
    let p = image.pixels
    let gray = (0..<(image.width * image.height)).map { i -> UInt8 in
        let r = 0.299 * Double(p[i * 4]), g = 0.587 * Double(p[i * 4 + 1]), b = 0.114 * Double(p[i * 4 + 2])
        return UInt8((r + g + b).rounded())
    }
    return PDIImage(width: image.width, height: image.height, kind: .gray, pixels: gray)
}

/// What sits over the Metal preview: the film grid, an effect page, or the chosen effect full size.
struct CameraOverlay: View {
    let model: CameraModel

    var body: some View {
        if model.showsGrid {
            if model.page == 0 {
                FilmGridOverlay(model: model)
            } else {
                EffectGridOverlay(model: model, effects: CameraEffect.pages[model.page - 1])
            }
        } else if let effect = model.effect, let frame = model.effectFrames[effect.id] {
            Image(decorative: frame, scale: 1).resizable().scaledToFill()
                .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                .allowsHitTesting(false)
        }
    }
}

/// One page of effects, each cell showing the live result of its operation.
struct EffectGridOverlay: View {
    let model: CameraModel
    let effects: [CameraEffect?]

    var body: some View {
        Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(0..<3, id: \.self) { row in
                GridRow {
                    ForEach(0..<3, id: \.self) { column in
                        cell(effects[row * 3 + column])
                    }
                }
            }
        }
        .background(Color.black)
    }

    private func cell(_ effect: CameraEffect?) -> some View {
        let id = effect?.id ?? CameraModel.normalID
        let selected = effect?.id == model.effect?.id && (effect != nil || model.stock == .none)
        return Button { model.choose(effect) } label: {
            Color.black
                .overlay {
                    if let frame = model.effectFrames[id] {
                        Image(decorative: frame, scale: 1).resizable().scaledToFill()
                    }
                }
                .clipped()
                .overlay(alignment: .bottom) {
                    Text((effect?.name ?? "Normal").uppercased())
                        .font(.system(size: 11, weight: .semibold).width(.expanded))
                        .foregroundStyle(selected ? Palette.lutea : .white)
                        .shadow(radius: 2)
                        .padding(.bottom, 8)
                }
                .contentShape(Rectangle())
                .border(Color.black, width: 1)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("effect-\(id)")
    }
}
