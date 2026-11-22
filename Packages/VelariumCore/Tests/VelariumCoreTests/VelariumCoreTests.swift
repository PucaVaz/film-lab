import Foundation
import ImageIO
import Testing
@testable import VelariumCore

@Suite struct PNGTests {
    @Test func grayPNGStaysGray() throws {
        let image = PDIImage(width: 4, height: 1, kind: .gray, pixels: [0, 64, 128, 255])
        let data = try image.pngData()

        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let cgImage = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(cgImage.colorSpace?.model == .monochrome)
        #expect(cgImage.bitsPerComponent == 8)

        let reloaded = try PDIImage(cgImage: cgImage)
        #expect(reloaded.kind == .gray)
        #expect(reloaded.pixels == image.pixels)
    }

    @Test func rgbPNGRoundTrips() throws {
        let image = PDIImage(width: 2, height: 1, kind: .rgb, pixels: [255, 0, 0, 255, 10, 20, 30, 255])
        let source = try #require(CGImageSourceCreateWithData(try image.pngData() as CFData, nil))
        let reloaded = try PDIImage(cgImage: try #require(CGImageSourceCreateImageAtIndex(source, 0, nil)))
        #expect(reloaded.kind == .rgb)
        #expect(Array(reloaded.pixels[0..<3]) == [255, 0, 0])
        #expect(Array(reloaded.pixels[4..<7]) == [10, 20, 30])
    }
}

@Suite struct PointOpTests {
    let gpu = try! GPU()

    @Test func thresholdSplitsAtT() throws {
        let image = PDIImage(width: 4, height: 1, kind: .gray, pixels: [0, 127, 128, 255])
        let out = try Threshold().apply(to: image, values: [128], gpu: gpu)
        #expect(out.pixels == [0, 0, 255, 255])
    }

    @Test func thresholdUsesLuminanceOnColour() throws {
        // Pure blue has luminance 0.114 * 255 ≈ 29, so it falls below T = 128.
        let image = PDIImage(width: 1, height: 1, kind: .rgb, pixels: [0, 0, 255, 255])
        let out = try Threshold().apply(to: image, values: [128], gpu: gpu)
        #expect(Array(out.pixels[0..<3]) == [0, 0, 0])
    }

    @Test func gammaOneIsIdentity() throws {
        let image = PDIImage(width: 3, height: 1, kind: .gray, pixels: [0, 100, 255])
        let out = try Gamma().apply(to: image, values: [1, 1], gpu: gpu)
        #expect(out.pixels == image.pixels)
    }

    @Test func gammaHalfBrightensMidtones() throws {
        // 64/255 = 0.251, sqrt = 0.501, * 255 = 127.7 -> 128
        let image = PDIImage(width: 1, height: 1, kind: .gray, pixels: [64])
        let out = try Gamma().apply(to: image, values: [0.5, 1], gpu: gpu)
        #expect(abs(Int(out.pixels[0]) - 128) <= 1)
    }
}
