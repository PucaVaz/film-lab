import Foundation
import VelariumCore

/// UI TEST HOOK. Only active when the app is launched with `-uitest` (VelariumUITests does this).
/// The simulator has no camera and the file picker can't be driven reliably, so the gallery is
/// filled with two generated images instead: an RGB one first, then an 8-bit gray one.
enum UITestSupport {
    static let launchArgument = "-uitest"
    static let isActive = ProcessInfo.processInfo.arguments.contains(launchArgument)

    private static let imageSize = 256
    private static let spotRadius = 18

    @MainActor
    static func seedVolumen() {
        let volumen = Volumen.shared
        for shot in volumen.shots { volumen.delete(shot) }
        volumen.add(grayImage(), stock: .none)
        volumen.add(colourImage(), stock: .none)
    }

    /// Upper half: hue gradient. Lower half: eight colour bars. A white spot in the middle for halation.
    private static func colourImage() -> PDIImage {
        let size = imageSize
        let bars: [(UInt8, UInt8, UInt8)] = [
            (255, 255, 255), (255, 255, 0), (0, 255, 255), (0, 255, 0),
            (255, 0, 255), (255, 0, 0), (0, 0, 255), (0, 0, 0),
        ]
        var pixels = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let colour: (UInt8, UInt8, UInt8)
                if isInsideSpot(x: x, y: y) {
                    colour = (255, 255, 255)
                } else if y < size / 2 {
                    colour = hueGradient(x: x, y: y)
                } else {
                    colour = bars[x * bars.count / size]
                }
                let index = (y * size + x) * 4
                pixels[index] = colour.0
                pixels[index + 1] = colour.1
                pixels[index + 2] = colour.2
            }
        }
        return PDIImage(width: size, height: size, kind: .rgb, pixels: pixels)
    }

    /// Diagonal ramp from black to white with the same bright spot, one channel only.
    private static func grayImage() -> PDIImage {
        let size = imageSize
        var pixels = [UInt8](repeating: 0, count: size * size)
        for y in 0..<size {
            for x in 0..<size {
                pixels[y * size + x] = isInsideSpot(x: x, y: y) ? 255 : UInt8((x + y) * 255 / (2 * (size - 1)))
            }
        }
        return PDIImage(width: size, height: size, kind: .gray, pixels: pixels)
    }

    private static func isInsideSpot(x: Int, y: Int) -> Bool {
        let dx = x - imageSize / 2, dy = y - imageSize / 2
        return dx * dx + dy * dy <= spotRadius * spotRadius
    }

    private static func hueGradient(x: Int, y: Int) -> (UInt8, UInt8, UInt8) {
        let hue = Double(x) / Double(imageSize) * 6
        let value = 1 - Double(y) / Double(imageSize)
        let fraction = hue - hue.rounded(.down)
        let rising = UInt8(fraction * value * 255), falling = UInt8((1 - fraction) * value * 255)
        let full = UInt8(value * 255)
        switch Int(hue) {
        case 0: return (full, rising, 0)
        case 1: return (falling, full, 0)
        case 2: return (0, full, rising)
        case 3: return (0, falling, full)
        case 4: return (rising, 0, full)
        default: return (full, 0, falling)
        }
    }
}
