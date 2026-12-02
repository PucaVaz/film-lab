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

@Suite struct MoreOpTests {
    let gpu = try! GPU()

    func gray(_ pixels: [UInt8], width: Int) -> PDIImage {
        PDIImage(width: width, height: pixels.count / width, kind: .gray, pixels: pixels)
    }

    @Test func everyOpRunsOnGrayAndColour() throws {
        let g = gray((0..<64).map { UInt8($0 * 4) }, width: 8)
        let c = g.toRGB()
        for op in Operations.all {
            if op.worksOnGray {
                let out = try op.apply(to: g, values: op.defaultValues, gpu: gpu)
                #expect(out.width == 8 && out.height == 8, "\(op.name) gray")
            }
            if op.worksOnColour {
                let out = try op.apply(to: c, values: op.defaultValues, gpu: gpu)
                #expect(out.width == 8 && out.height == 8, "\(op.name) colour")
            }
        }
    }

    @Test func everyOpExplainsItsMath() {
        for op in Operations.all {
            #expect(!op.summary.isEmpty && !op.formula.isEmpty, "\(op.name)")
        }
        #expect(Set(Operations.all.map(\.summary)).count == Operations.all.count)
    }

    @Test func equalizationIsGrayOnly() {
        #expect(!HistogramEqualization().worksOnColour)
        #expect(throws: PDIError.self) {
            try HistogramEqualization().apply(to: gray([1, 2], width: 2).toRGB(), values: [], gpu: gpu)
        }
    }

    @Test func logKeepsEnds() throws {
        let out = try LogTransform().apply(to: gray([0, 255], width: 2), values: [1], gpu: gpu)
        #expect(out.pixels == [0, 255])
    }

    @Test func slicingBinary() throws {
        let out = try IntensitySlicing().apply(to: gray([50, 120, 200], width: 3), values: [100, 180, 0], gpu: gpu)
        #expect(out.pixels == [0, 255, 0])
    }

    @Test func equalizationSpreadsTwoValues() throws {
        let out = try HistogramEqualization().apply(to: gray([100, 100, 101, 101], width: 2), values: [], gpu: gpu)
        #expect(out.pixels == [0, 0, 255, 255])
    }

    @Test func medianRemovesImpulse() throws {
        var pixels = [UInt8](repeating: 100, count: 25)
        pixels[12] = 255
        let out = try OrderStatisticFilter(kind: .median).apply(to: gray(pixels, width: 5), values: [3], gpu: gpu)
        #expect(out.pixels[12] == 100)
    }

    @Test func minAndMax() throws {
        let img = gray([10, 20, 30, 40, 50, 60, 70, 80, 90], width: 3)
        let low = try OrderStatisticFilter(kind: .minimum).apply(to: img, values: [3], gpu: gpu)
        let high = try OrderStatisticFilter(kind: .maximum).apply(to: img, values: [3], gpu: gpu)
        #expect(low.pixels[4] == 10)
        #expect(high.pixels[4] == 90)
    }

    @Test func adaptiveMedianRemovesImpulseKeepsRest() throws {
        var pixels = (0..<49).map { UInt8(80 + $0) }
        pixels[24] = 0
        let out = try AdaptiveMedian().apply(to: gray(pixels, width: 7), values: [7], gpu: gpu)
        #expect(out.pixels[24] != 0)
        #expect(out.pixels[0] == pixels[0] || out.pixels[0] > 0)
    }

    @Test func sobelWeights() {
        #expect(Sobel.weights(size: 3) == [-1, 0, 1, -2, 0, 2, -1, 0, 1])
    }

    @Test func sobelFlatImageHasNoEdges() throws {
        let out = try Sobel().apply(to: gray([UInt8](repeating: 128, count: 25), width: 5), values: [0, 3], gpu: gpu)
        #expect(out.pixels.allSatisfy { $0 == 0 })
    }

    @Test func rgbSplitGivesGray() throws {
        let img = PDIImage(width: 1, height: 1, kind: .rgb, pixels: [10, 20, 30, 255])
        let out = try RGBSplit().apply(to: img, values: [1], gpu: gpu)
        #expect(out.kind == .gray)
        #expect(out.pixels == [20])
    }

    @Test func lowPassKeepsFlatImage() throws {
        let img = gray([UInt8](repeating: 90, count: 12 * 10), width: 12)
        let out = try FrequencyFilter(shape: .butterworth).apply(to: img, values: [0, 20, 2], gpu: gpu)
        #expect(out.pixels.allSatisfy { abs(Int($0) - 90) <= 1 })
    }

    @Test func noiseIsRepeatableWithSameSeed() throws {
        let img = gray([UInt8](repeating: 128, count: 64), width: 8)
        let a = try SaltAndPepperNoise().apply(to: img, values: [20, 20, 3], gpu: gpu)
        let b = try SaltAndPepperNoise().apply(to: img, values: [20, 20, 3], gpu: gpu)
        #expect(a.pixels == b.pixels)
    }

    @Test func filmRendersEveryStock() throws {
        let renderer = FilmRenderer(gpu: gpu)
        let img = gray((0..<256).map { UInt8($0) }, width: 16)
        for stock in FilmStock.all {
            let out = try renderer.render(img, look: stock.look)
            #expect(out.width == 16, "\(stock.name)")
        }
    }
}
