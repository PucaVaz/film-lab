import Foundation

/// One control the UI shows for an operation: a slider, or a segmented picker when `choices` is set.
public struct Parameter: Identifiable, Sendable {
    public let id: String
    public let label: String
    public let range: ClosedRange<Double>
    public let defaultValue: Double
    public let step: Double
    /// When set, the value is an index into this list and the UI shows a picker instead of a slider.
    public let choices: [String]?

    public init(id: String, label: String, range: ClosedRange<Double>, defaultValue: Double, step: Double) {
        self.id = id
        self.label = label
        self.range = range
        self.defaultValue = defaultValue
        self.step = step
        self.choices = nil
    }

    public init(id: String, label: String, choices: [String], defaultIndex: Int = 0) {
        self.id = id
        self.label = label
        self.range = 0...Double(max(choices.count - 1, 1))
        self.defaultValue = Double(defaultIndex)
        self.step = 1
        self.choices = choices
    }

    /// Window sizes are odd: 3, 5, 7, ...
    public static func window(defaultValue: Double = 3, max: Double = 31) -> Parameter {
        Parameter(id: "window", label: "Janela n×n", range: 3...max, defaultValue: defaultValue, step: 2)
    }
}

/// The families from the feature overview, used to group the Ferramentas list.
public enum OperationFamily: String, CaseIterable, Sendable {
    case tone = "Tom"
    case colour = "Cor"
    case spatial = "Suavização e realce"
    case frequency = "Domínio da frequência"
    case noise = "Ruído e restauração"
}

/// Every course operation conforms to this. The Ferramentas tab only talks to this protocol,
/// so adding an op means adding one file and one line in `Operations.all`.
public protocol ImageOperation: Sendable {
    var id: String { get }
    var name: String { get }
    /// One sentence on what the op does, shown under the name in the picker.
    var summary: String { get }
    /// Short hint of the math, shown in parentheses after the summary.
    var formula: String { get }
    var family: OperationFamily { get }
    var parameters: [Parameter] { get }
    /// False for ops that need colour, like the RGB and HSV splits. The UI disables them on gray images.
    var worksOnGray: Bool { get }
    /// False for gray-only ops, like histogram equalisation. The UI disables them on colour images.
    var worksOnColour: Bool { get }
    /// True when the UI should show the before and after histograms (histogram equalisation).
    var showsHistograms: Bool { get }

    /// `values` holds one number per entry in `parameters`, in the same order.
    func apply(to image: PDIImage, values: [Double], gpu: GPU) throws -> PDIImage

    /// Images shown under the result, each with a caption: the three channels of an RGB or HSV split,
    /// the scaled Laplacian next to the sharpened image. Empty for most ops.
    func extraImages(for image: PDIImage, values: [Double], gpu: GPU) throws -> [ExtraImage]
}

/// One captioned image from `extraImages`.
public struct ExtraImage: Sendable {
    public let title: String
    public let image: PDIImage

    public init(title: String, image: PDIImage) {
        self.title = title
        self.image = image
    }
}

public extension ImageOperation {
    var worksOnGray: Bool { true }
    var worksOnColour: Bool { true }
    var showsHistograms: Bool { false }
    var defaultValues: [Double] { parameters.map(\.defaultValue) }
    func extraImages(for image: PDIImage, values: [Double], gpu: GPU) throws -> [ExtraImage] { [] }
}

/// Converts a window size n (odd) into the radius the kernels use: n = 2r + 1.
func radius(fromWindow n: Double) -> Int32 {
    Int32(max(1, (Int(n.rounded()) - 1) / 2))
}

public enum Operations {
    /// Order here is the order in the Ferramentas list.
    public static let all: [any ImageOperation] = [
        // Tom
        Threshold(),
        LogTransform(),
        Gamma(),
        HistogramEqualization(),
        IntensitySlicing(),
        // Cor
        RGBSplit(),
        HSVSplit(),
        // Suavização e realce
        GaussianBlur(),
        OrderStatisticFilter(kind: .median),
        OrderStatisticFilter(kind: .minimum),
        OrderStatisticFilter(kind: .maximum),
        UnsharpMask(),
        Laplacian(),
        Sobel(),
        // Frequência
        FrequencyFilter(shape: .gaussian),
        FrequencyFilter(shape: .butterworth),
        // Ruído e restauração
        GaussianNoise(),
        SaltAndPepperNoise(),
        AdaptiveMedian(),
    ]
}
