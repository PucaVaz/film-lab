import Foundation

/// One slider the UI shows for an operation.
public struct Parameter: Identifiable, Sendable {
    public let id: String
    public let label: String
    public let range: ClosedRange<Double>
    public let defaultValue: Double
    public let step: Double

    public init(id: String, label: String, range: ClosedRange<Double>, defaultValue: Double, step: Double) {
        self.id = id
        self.label = label
        self.range = range
        self.defaultValue = defaultValue
        self.step = step
    }
}

/// The five families from the feature overview, used to group the Tools list.
public enum OperationFamily: String, CaseIterable, Sendable {
    case tone = "Tone"
    case colour = "Colour"
    case blurAndSharpen = "Blur and sharpen"
    case frequency = "Frequency"
    case noise = "Noise and repair"
}

/// Every one of the 17 course operations conforms to this. The Tools tab only talks to this
/// protocol, so adding an op means adding one file and one line in `Operations.all`.
public protocol Operation: Sendable {
    var id: String { get }
    var name: String { get }
    var family: OperationFamily { get }
    var parameters: [Parameter] { get }
    /// False for ops that need colour, like the RGB and HSV splits. The UI greys them out on gray images.
    var worksOnGray: Bool { get }

    /// `values` holds one number per entry in `parameters`, in the same order.
    func apply(to image: PDIImage, values: [Double], gpu: GPU) throws -> PDIImage
}

public extension Operation {
    var worksOnGray: Bool { true }
    var defaultValues: [Double] { parameters.map(\.defaultValue) }
}

public enum Operations {
    /// Order here is the order in the Tools list. See BUILD_PLAN.md for the remaining 15.
    public static let all: [any Operation] = [
        Threshold(),
        Gamma(),
    ]
}
