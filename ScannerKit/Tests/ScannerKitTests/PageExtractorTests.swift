import CoreGraphics
import CoreImage
import CoreVideo
import ScannerKit
import ScannerKitTesting
import Testing

struct PageExtractorTests {
    let extractor = PageExtractor(context: CIContext())
    let tilted = Quad.tilted

    @Test func findsATiltedPage() async throws {
        let photo = SyntheticPhoto.render(page: tilted)
        let quad = try #require(await extractor.detect(in: photo))
        #expect(quad.maxCornerDistance(to: tilted) < 0.003)
    }

    @Test func findsTheCornerATornPageWouldHave() async throws {
        let photo = SyntheticPhoto.render(page: tilted, tornCorner: 0.07)
        let quad = try #require(await extractor.detect(in: photo))
        #expect(quad.maxCornerDistance(to: tilted) < 0.003)
    }

    @Test func findsATiltedPageInALandscapeCameraFrame() async throws {
        let quad = try #require(await extractor.detect(in: try cameraFrame(of: SyntheticPhoto.render(page: tilted)), orientation: .right))
        #expect(quad.maxCornerDistance(to: tilted) < 0.003)
    }

    @Test func findsTheCornerATornPageWouldHaveInACameraFrame() async throws {
        let quad = try #require(await extractor.detect(in: try cameraFrame(of: SyntheticPhoto.render(page: tilted, tornCorner: 0.07)), orientation: .right))
        #expect(quad.maxCornerDistance(to: tilted) < 0.003)
    }

    @Test func findsNothingWithoutAPage() async {
        let photo = SyntheticPhoto.render(page: nil)
        #expect(await extractor.detect(in: photo) == nil)
    }

    @Test func correctionKeepsTheProportionsOfAFlatPage() {
        let a4 = Quad.rect(x: 0.2, y: 0.1, width: 0.6, height: 0.6 * 1.4142 * 1200 / 1600)
        let page = extractor.correct(SyntheticPhoto.render(page: a4), quad: a4)
        #expect(page.extent.origin == .zero)
        #expect(abs(page.extent.height / page.extent.width - 1.4142) < 0.01)
    }

    @Test func correctionKeepsTheEdgesOfAWhitePageWhite() throws {
        let white = CIImage(color: .white).cropped(to: CGRect(origin: .zero, size: SyntheticPhoto.size))
        let page = extractor.correct(white, quad: .tilted)
        let width = Int(page.extent.width), height = Int(page.extent.height)
        #expect(page.extent == CGRect(x: 0, y: 0, width: width, height: height))
        var pixels = [UInt8](repeating: 0, count: width * height)
        CIContext().render(page, toBitmap: &pixels, rowBytes: width, bounds: page.extent, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
        let rows: [UInt8] = (0..<width).flatMap { x in [pixels[x], pixels[(height - 1) * width + x]] }
        let columns: [UInt8] = (0..<height).flatMap { y in [pixels[y * width], pixels[y * width + width - 1]] }
        let edges = rows + columns
        #expect(edges.allSatisfy { $0 == 255 }, "darkest edge pixel \(edges.min() ?? 0)")
    }

    @Test func signatureOfAWhitePageIsEvenUpToItsEdges() throws {
        let white = CIImage(color: .white).cropped(to: CGRect(origin: .zero, size: SyntheticPhoto.size))
        let signature = try #require(extractor.signature(of: white, quad: .rect(x: 0, y: 0, width: 1, height: 1)))
        #expect(signature.values.allSatisfy { abs($0) < 0.001 }, "darkest cell \(signature.values.min() ?? 0)")
    }

    @Test func signatureIgnoresExposureButNotContent() throws {
        let photo = SyntheticPhoto.render(page: tilted)
        let darker = SyntheticPhoto.render(page: tilted, paper: 0.8)
        let other = SyntheticPhoto.render(page: tilted, contentAtTop: false)
        let reference = try #require(extractor.signature(of: photo, quad: tilted))
        #expect(try #require(extractor.signature(of: darker, quad: tilted)).distance(to: reference) < 0.03)

        var trigger = CaptureTrigger()
        _ = trigger.update(quad: tilted, signature: reference, at: 0)
        #expect(trigger.update(quad: tilted, signature: reference, at: 0.5) == .capture(tilted))
        #expect(trigger.update(quad: tilted, signature: extractor.signature(of: darker, quad: tilted), at: 0.6) == .waitingForNextPage)
        #expect(trigger.update(quad: tilted, signature: extractor.signature(of: other, quad: tilted), at: 0.7) == .steadying(progress: 0))
    }

    /// The frame the sensor gives for an upright photo: landscape, turned upright by `.right`.
    private func cameraFrame(of photo: CIImage) throws -> CVPixelBuffer {
        let landscape = photo.oriented(.left)
        let sensor = landscape.transformed(by: CGAffineTransform(translationX: -landscape.extent.minX, y: -landscape.extent.minY))
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, Int(sensor.extent.width), Int(sensor.extent.height), kCVPixelFormatType_32BGRA, nil, &buffer)
        let frame = try #require(buffer)
        CIContext().render(sensor, to: frame)
        return frame
    }
}
