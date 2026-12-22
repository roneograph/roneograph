import CoreGraphics
import CoreImage
import CoreText
import Foundation
import ImageIO
import ScannerKit
import ScannerKitTesting
import Testing

@Suite(.serialized)
struct PageCleanerTests {
    let context = CIContext()
    var cleaner: PageCleaner { PageCleaner(context: context) }

    @Test func suggestsGrayForTextEvenOnTintedPaper() async throws {
        for page in [SyntheticPage(), SyntheticPage(shadedHeader: true), SyntheticPage(paper: (0.86, 0.8, 0.62)), SyntheticPage(shadow: true), SyntheticPage(handShadow: true), SyntheticPage(paper: (0.86, 0.8, 0.62), shadow: true)] {
            let analysis = try await cleaner.analyze(page.render())
            #expect(analysis.suggestedLook == .gray)
            #expect(analysis.orientation == .up)
        }
    }

    @Test func measuresTheTextLineHeight() async throws {
        let height = try #require(try await cleaner.analyze(SyntheticPage().render()).textLineHeight)
        #expect((0.012...0.018).contains(height))
    }

    @Test(arguments: [4, 6])
    func measuresTheTextLineHeightOnlyWithEnoughLines(lines: Int) async throws {
        let height = try await cleaner.analyze(SyntheticPage(lines: lines).render()).textLineHeight
        #expect((height == nil) == (lines < 5))
    }

    @Test func takesAPageWhoseTextCannotBeReadForUpright() async throws {
        struct Failure: Error {}
        let cleaner = PageCleaner(context: context) { _ in throw Failure() }
        let analysis = try await cleaner.analyze(SyntheticPage(stamp: true).render().oriented(.down))
        #expect(analysis.orientation == .up)
        #expect(analysis.textLineHeight == nil)
        #expect(analysis.suggestedLook == .color)
    }

    @Test func stopsWhenCancelled() async {
        let cleaner = cleaner, page = SyntheticPage().render()
        await #expect(throws: (any Error).self) { try await inCancelledTask { try await cleaner.analyze(page) } }
        await #expect(throws: CancellationError.self) { try await PageCleaner(context: context) { _ in throw CancellationError() }.analyze(page) }
    }

    @Test func tellsABlankPageFromOneWithMarks() async throws {
        let cleaner = PageCleaner(context: context) { _ in (.up, nil) }
        let text = SyntheticPage().render()
        let paper = CIImage(color: CIColor(red: 0.95, green: 0.95, blue: 0.93)).cropped(to: text.extent)
        let shadow = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: text.extent.width, y: text.extent.height * 0.4),
            "inputColor0": CIColor(red: 0.45, green: 0.45, blue: 0.45), "inputColor1": CIColor(red: 1, green: 1, blue: 1),
        ])!.outputImage!.cropped(to: text.extent)
        let otherSide = text.transformed(by: CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -text.extent.width, y: 0))
            .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.2)])
            .composited(over: paper)
            .applyingGaussianBlur(sigma: 2).cropped(to: text.extent)
        let blurred = text.clampedToExtent().applyingGaussianBlur(sigma: 6).cropped(to: text.extent)

        #expect(try await !cleaner.analyze(paper).hasMarks)
        #expect(try await !cleaner.analyze(paper.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: shadow])).hasMarks)
        #expect(try await !cleaner.analyze(otherSide).hasMarks)
        #expect(try await cleaner.analyze(text).hasMarks)
        #expect(try await cleaner.analyze(blurred).hasMarks)
    }

    @Test func aColoredStampKeepsColor() async throws {
        #expect(try await cleaner.analyze(SyntheticPage(stamp: true).render()).suggestedLook == .color)
    }

    @Test(arguments: [(26.0, 26.0, 77.0), (26.0, 89.0, 38.0), (255.0, 255.0, 100.0), (30.0, 70.0, 210.0), (204.0, 219.0, 230.0)])
    func keepsColoredInkAndBrightHighlightsInColor(rgb: (Double, Double, Double)) async throws {
        let ink = CIColor(red: rgb.0 / 255, green: rgb.1 / 255, blue: rgb.2 / 255, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!
        let page = pageWithStrokes(ink)
        let cleaner = PageCleaner(context: context) { _ in (.up, nil) }
        let analysis = try await cleaner.analyze(page)
        #expect(analysis.suggestedLook == .color)
        let (r, g, b) = color(of: cleaner.render(page, analysis: analysis, look: analysis.suggestedLook), at: CGPoint(x: 0.5, y: 1 - 503 / SyntheticPage.size.height))
        #expect(max(r, g, b) - min(r, g, b) > 0.1)
    }

    @Test(arguments: [(26.0, 26.0, 77.0), (26.0, 77.0, 26.0), (255.0, 255.0, 100.0), (30.0, 70.0, 210.0)], [false, true])
    func recognizesThinColoredStamps(rgb: (Double, Double, Double), shadow: Bool) async throws {
        let stamp = (CGFloat(rgb.0 / 255), CGFloat(rgb.1 / 255), CGFloat(rgb.2 / 255))
        let page = SyntheticPage(stamp: true, stampColor: stamp, shadow: shadow).render()
        let cleaner = PageCleaner(context: context) { _ in (.up, nil) }
        #expect(try await cleaner.analyze(page).suggestedLook == .color)
    }

    @Test(arguments: [0.0, 0.1, 0.5, 0.9])
    func keepsNeutralStrokesGray(level: Double) async throws {
        let page = pageWithStrokes(CIColor(red: level, green: level, blue: level))
        let cleaner = PageCleaner(context: context) { _ in (.up, nil) }
        #expect(try await cleaner.analyze(page).suggestedLook == .gray)
    }

    @Test func keepsNoisyShadowedJPEGsGray() async throws {
        let page = SyntheticPage(paper: (1, 1, 1), shadow: true).render()
        let width = Int(page.extent.width), height = Int(page.extent.height)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        context.render(page, toBitmap: &pixels, rowBytes: width * 4, bounds: page.extent, format: .RGBA8, colorSpace: space)
        var seed: UInt32 = 0x12345678
        for index in stride(from: 0, to: pixels.count, by: 4) {
            for channel in 0..<3 {
                seed = seed &* 1664525 &+ 1013904223
                let noise = Int((seed >> 24) % 17) - 8
                pixels[index + channel] = UInt8(clamping: Int(pixels[index + channel]) + noise)
            }
        }
        let noisy = CIImage(bitmapData: Data(pixels), bytesPerRow: width * 4, size: page.extent.size, format: .RGBA8, colorSpace: space)
        let jpeg = try #require(context.jpegRepresentation(of: noisy, colorSpace: space, options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.3]))
        let decoded = try #require(CIImage(data: jpeg))
        let cleaner = PageCleaner(context: context) { _ in (.up, nil) }
        let analysis = try await cleaner.analyze(decoded)
        #expect(analysis.suggestedLook == .gray, "colored fraction \(analysis.colorFraction)")
    }

    @Test func aLargePictureStaysDark() async throws {
        let page = SyntheticPage(picture: true).render()
        let analysis = try await cleaner.analyze(page)
        let (r, _, _) = color(of: cleaner.render(page, analysis: analysis, look: analysis.suggestedLook), at: CGPoint(x: 0.5, y: 0.55))
        #expect(r < 0.4)
    }

    @Test func removesADeepShadowOverALargePartOfThePage() async throws {
        let page = SyntheticPage().render()
        let shadow = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: page.extent.width * 0.35, y: 0), "inputPoint1": CIVector(x: page.extent.width * 0.5, y: 0),
            "inputColor0": CIColor(red: 0.5, green: 0.46, blue: 0.4), "inputColor1": CIColor(red: 1, green: 1, blue: 1),
        ])!.outputImage!.cropped(to: page.extent)
        let photo = page.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: shadow])
        let clean = cleaner.render(photo, analysis: try await cleaner.analyze(photo), look: .color)
        for point in [CGPoint(x: 0.03, y: 0.3), CGPoint(x: 0.04, y: 0.7), CGPoint(x: 0.3, y: 0.05), CGPoint(x: 0.97, y: 0.5)] {
            let (r, g, b) = color(of: clean, at: point)
            #expect(min(r, g, b) > 0.93, "paper at \(point) is \(r), \(g), \(b)")
        }
    }

    @Test(arguments: [(0.6, 0.6, 0.6), (0.2, 0.3, 0.25), (0.7, 0.1, 0.2)])
    func keepsALargePrintedPanelAlongASide(rgb: (Double, Double, Double)) async throws {
        let page = SyntheticPage().render()
        let panel = CIImage(color: CIColor(red: rgb.0, green: rgb.1, blue: rgb.2)).cropped(to: CGRect(x: 0, y: 0, width: page.extent.width * 0.3, height: page.extent.height))
        let photo = panel.composited(over: page)
        let clean = cleaner.render(photo, analysis: try await cleaner.analyze(photo), look: .color)
        let (r, g, b) = color(of: clean, at: CGPoint(x: 0.15, y: 0.5))
        #expect(min(r, g, b) < 0.7, "panel is \(r), \(g), \(b)")
    }

    @Test(arguments: [(CGImagePropertyOrientation.down, PageOrientation.down), (.right, .left), (.left, .right)])
    func turnsAPageUpright(turned: CGImagePropertyOrientation, fix: PageOrientation) async throws {
        #expect(try await cleaner.analyze(SyntheticPage().render().oriented(turned)).orientation == fix)
    }

    @Test(arguments: [3.0, -2.0])
    func measuresAndRemovesTheSkew(degrees: Double) async throws {
        let page = SyntheticPage(rotation: degrees).render()
        let analysis = try await cleaner.analyze(page)
        #expect(abs(analysis.skewDegrees - degrees) < 0.3)

        let straight = cleaner.render(page, analysis: analysis, look: .gray)
        #expect(abs(try await cleaner.analyze(straight).skewDegrees) < 0.3)
    }

    @Test func keepsTheCornersOfATallPageItStraightens() throws {
        let size = CGSize(width: 300, height: 1200), mark: CGFloat = 30, inset: CGFloat = 12
        var page = CIImage(color: CIColor(red: 0.95, green: 0.95, blue: 0.93)).cropped(to: CGRect(origin: .zero, size: size))
        for corner in [CGPoint(x: inset, y: inset), CGPoint(x: size.width - inset - mark, y: inset), CGPoint(x: inset, y: size.height - inset - mark), CGPoint(x: size.width - inset - mark, y: size.height - inset - mark)] {
            page = CIImage(color: CIColor(red: 0.05, green: 0.05, blue: 0.05)).cropped(to: CGRect(origin: corner, size: CGSize(width: mark, height: mark))).composited(over: page)
        }
        var analysis = PageAnalysis.sample
        analysis.skewDegrees = 3

        let straight = cleaner.render(page, analysis: analysis, look: .gray)
        let width = Int(straight.extent.width), height = Int(straight.extent.height)
        var pixels = [UInt8](repeating: 0, count: width * height)
        context.render(straight, toBitmap: &pixels, rowBytes: width, bounds: straight.extent, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
        let ink = pixels.filter { $0 < 128 }.count
        #expect(abs(Double(ink) / Double(4 * mark * mark) - 1) < 0.1, "\(ink) dark pixels")
        let corners = [0, width - 1, (height - 1) * width, height * width - 1].map { pixels[$0] }
        #expect(corners.allSatisfy { $0 == 255 }, "corners \(corners)")
    }

    @Test func measuresTheSkewOfAPageWithADarkStripAlongASide() async throws {
        let page = SyntheticPage(rotation: 3).render()
        let strip = CIImage(color: CIColor(red: 0.1, green: 0.1, blue: 0.1)).cropped(to: CGRect(x: 0, y: page.extent.height * 0.99, width: page.extent.width, height: page.extent.height * 0.01))
        #expect(abs(try await cleaner.analyze(strip.composited(over: page)).skewDegrees - 3) < 0.3)
    }

    @Test func evensOutAShadowAndWhitensYellowPaper() async throws {
        let page = SyntheticPage(paper: (0.86, 0.8, 0.62), shadow: true).render()
        let clean = cleaner.render(page, analysis: try await cleaner.analyze(page), look: .color)
        for point in [CGPoint(x: 0.05, y: 0.5), CGPoint(x: 0.95, y: 0.5), CGPoint(x: 0.5, y: 0.97)] {
            let (r, g, b) = color(of: clean, at: point)
            #expect(min(r, g, b) > 0.93, "paper at \(point) is \(r), \(g), \(b)")
        }
    }

    @Test func removesASharpEdgedShadowWithoutAGhost() async throws {
        let page = SyntheticPage(handShadow: true).render()
        let clean = cleaner.render(page, analysis: try await cleaner.analyze(page), look: .gray)
        for x in stride(from: 0.30, through: 0.70, by: 0.02) {
            let (r, _, _) = color(of: clean, at: CGPoint(x: x, y: 0.07))
            #expect(r > 0.97, "paper at \(x) is \(r)")
        }
    }

    @Test func keepsMarksAtTheSideWhetherTheyReachInOrNot() async throws {
        let page = SyntheticPage().render()
        let width = page.extent.width, height = page.extent.height
        let sliver = CIImage(color: CIColor(red: 0.1, green: 0.1, blue: 0.1)).cropped(to: CGRect(x: 0, y: height * 0.7, width: width * 0.015, height: height * 0.2))
        let band = CIImage(color: CIColor(red: 0.15, green: 0.15, blue: 0.15)).cropped(to: CGRect(x: width * 0.985, y: height * 0.3, width: width * 0.015, height: height * 0.4))
            .composited(over: CIImage(color: CIColor(red: 0.15, green: 0.15, blue: 0.15)).cropped(to: CGRect(x: width * 0.85, y: height * 0.45, width: width * 0.15, height: height * 0.02)))
        let photo = sliver.composited(over: band).composited(over: page)
        let clean = cleaner.render(photo, analysis: try await cleaner.analyze(photo), look: .gray)
        #expect(color(of: clean, at: CGPoint(x: 0.007, y: 0.2)).0 < 0.4)
        #expect(color(of: clean, at: CGPoint(x: 0.993, y: 0.5)).0 < 0.4)
        #expect(color(of: clean, at: CGPoint(x: 0.9, y: 0.54)).0 < 0.4)
    }

    @Test(arguments: PageLook.allCases)
    func keepsDarkMarksTouchingEverySide(look: PageLook) {
        let size = SyntheticPage.size
        let marks = [CGRect(x: 0, y: 500, width: 12, height: 40), CGRect(x: size.width - 12, y: 500, width: 12, height: 40), CGRect(x: 400, y: 0, width: 40, height: 12), CGRect(x: 400, y: size.height - 12, width: 40, height: 12)]
        var page = CIImage(color: .white).cropped(to: CGRect(origin: .zero, size: size))
        for mark in marks { page = CIImage(color: .black).cropped(to: mark).composited(over: page) }
        let clean = cleaner.render(page, analysis: .sample, look: look)
        for mark in marks {
            let point = CGPoint(x: mark.midX / size.width, y: 1 - mark.midY / size.height)
            #expect(color(of: clean, at: point).0 < 0.2, "mark at \(point)")
        }
    }

    @Test func keepsInkJoinedToDarkPixelsAtTheSide() {
        let size = SyntheticPage.size
        let paper = CIImage(color: .white).cropped(to: CGRect(origin: .zero, size: size))
        let side = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 8, height: size.height))
        let stroke = CIImage(color: .black).cropped(to: CGRect(x: 8, y: 500, width: 22, height: 4))
        let clean = cleaner.render(stroke.composited(over: side).composited(over: paper), analysis: .sample, look: .gray)
        #expect(color(of: clean, at: CGPoint(x: 20 / size.width, y: 1 - 502 / size.height)).0 < 0.2)
    }

    @Test func keepsTheFirstGlyphOfATightlyCroppedLine() throws {
        let size = SyntheticPage.size
        let bitmap = try #require(CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        bitmap.setFillColor(gray: 1, alpha: 1)
        bitmap.fill(CGRect(origin: .zero, size: size))
        bitmap.textPosition = CGPoint(x: -4, y: 400)
        let text = NSAttributedString(string: "Paid 12.50", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 32, nil), NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)])
        CTLineDraw(CTLineCreateWithAttributedString(text), bitmap)
        let page = CIImage(cgImage: try #require(bitmap.makeImage()))
        let clean = cleaner.render(page, analysis: .sample, look: .gray)
        let bounds = CGRect(x: 0, y: 400, width: 16, height: 30)
        func ink(in image: CIImage) -> Int {
            var pixels = [UInt8](repeating: 0, count: 16 * 30)
            context.render(image, toBitmap: &pixels, rowBytes: 16, bounds: bounds, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
            return pixels.filter { $0 < 128 }.count
        }
        let original = ink(in: page)
        #expect(original > 30)
        #expect(Double(ink(in: clean)) >= Double(original) * 0.9)
    }

    @Test func keepsTheInkBlack() async throws {
        let page = SyntheticPage(paper: (0.86, 0.8, 0.62), shadow: true).render()
        let clean = cleaner.render(page, analysis: try await cleaner.analyze(page), look: .gray)
        let (r, _, _) = color(of: clean, at: SyntheticPage.blockCenter)
        #expect(r < 0.2)
    }

    private func pageWithStrokes(_ ink: CIColor) -> CIImage {
        let size = SyntheticPage.size
        var page = CIImage(color: .white).cropped(to: CGRect(origin: .zero, size: size))
        for y in [400, 500, 600] {
            page = CIImage(color: ink).cropped(to: CGRect(x: 100, y: y, width: 600, height: 6)).composited(over: page)
        }
        return page
    }

    /// sRGB color at a normalized point, origin at the top left.
    private func color(of image: CIImage, at point: CGPoint) -> (Double, Double, Double) {
        let x = image.extent.minX + point.x * image.extent.width
        let y = image.extent.maxY - point.y * image.extent.height
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(image, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: x.rounded(.down), y: y.rounded(.down) - 1, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return (Double(pixel[0]) / 255, Double(pixel[1]) / 255, Double(pixel[2]) / 255)
    }
}
