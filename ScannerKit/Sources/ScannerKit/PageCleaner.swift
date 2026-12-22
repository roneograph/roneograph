import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import Vision

public enum PageLook: String, Codable, Sendable, CaseIterable {
    case gray, color
}

/// How a page should be turned to be upright.
public enum PageOrientation: String, Codable, Sendable, CaseIterable {
    case up, right, down, left

    var imageOrientation: CGImagePropertyOrientation {
        switch self {
        case .up: .up
        case .right: .right
        case .down: .down
        case .left: .left
        }
    }

    /// The orientation a quarter turn clockwise further.
    public var turned: PageOrientation {
        switch self {
        case .up: .right
        case .right: .down
        case .down: .left
        case .left: .up
        }
    }
}

public struct PageAnalysis: Equatable, Codable, Sendable {
    public var orientation: PageOrientation
    /// Angle of the text lines once upright, counterclockwise.
    public var skewDegrees: Double
    public var suggestedLook: PageLook
    /// Share of the page covered by colored ink.
    public var colorFraction: Double
    /// Share of the page covered by large dark areas, such as pictures; 0 when they are a shadow.
    public var pictureFraction: Double
    /// Median height of the text lines as a share of the page's long side, nil without enough text.
    public var textLineHeight: Double?
    /// Share of the page, away from its edges, covered by marks darker than the paper, even faint or blurred ones.
    public var markFraction: Double

    public init(orientation: PageOrientation, skewDegrees: Double, suggestedLook: PageLook, colorFraction: Double, pictureFraction: Double, textLineHeight: Double?, markFraction: Double) {
        self.orientation = orientation
        self.skewDegrees = skewDegrees
        self.suggestedLook = suggestedLook
        self.colorFraction = colorFraction
        self.pictureFraction = pictureFraction
        self.textLineHeight = textLineHeight
        self.markFraction = markFraction
    }

    /// Whether something is on the page: false for a blank one, even with the text of the other side showing through faintly.
    public var hasMarks: Bool { markFraction >= 0.01 }
}

/// Turns a flattened page photo into a clean page: upright, straight, even lighting, white paper, the right look.
public struct PageCleaner: Sendable {
    private let backgroundSize: CGFloat = 512
    private let backgroundRadius: Double = 5
    private let backgroundBlur: Double = 1.5
    /// The background is never darker than this share of the page-wide paper, so large dark blocks stay ink.
    private let deepestShadow: Double = 0.3
    private let lightingSize: CGFloat = 128
    private let lightingRadius: Double = 12
    private let statisticsSize: CGFloat = 256
    /// Anything at least this bright relative to the paper becomes pure white, which hides leftover shadows and noise.
    private let paperKnee: Double = 0.8
    /// Darkens the ink below the knee, for faint pencil and thin strokes.
    private let inkGamma: Double = 1.4
    private let skewSize: CGFloat = 900
    private let skewEdgeBand: Double = 0.04
    private let inkDarkness: Float = 0.6
    private let colorChroma: Float = 0.12
    private let encodedColorChroma: Float = 0.13
    private let colorFractionForColor: Double = 0.002
    private let pictureDarkness: Float = 0.45
    /// Above this, shadow removal could wash out the pictures, so the page is only evened by its paper color.
    private let pictureFractionForPaperColor: Double = 0.15
    /// What a shadow covers at least of a side of the page, and at most of the page.
    private let shadowSide: Double = 0.75
    private let shadowFraction: Double = 0.5
    /// A shadow dims every color alike: most of its pixels are less saturated than a printed background.
    private let shadowSaturation: Float = 0.5
    private let saturatedFractionForPicture: Double = 0.5
    /// Once evened, a shadow is paper with some ink on it; a picture or the desk stays mostly dark.
    private let inkFractionForPicture: Double = 0.45
    /// Closer to 1, the darkest and lightest parts of the area are the same flat print.
    private let flatness: Float = 0.9
    private let minimumSkew: Double = 0.15
    /// Lighter than the ink of the skew, so text blurred into gray smudges still counts, while the other side showing through does not.
    private let markDarkness: Float = 0.85

    private let context: CIContext
    private let readOrientation: @Sendable (CIImage) async throws -> (PageOrientation, Double?)

    /// `readOrientation` tells how the page is turned and the median height of its text lines, nil without enough text.
    public init(context: CIContext, readOrientation: @escaping @Sendable (CIImage) async throws -> (PageOrientation, Double?) = PageCleaner.readOrientation) {
        self.context = context
        self.readOrientation = readOrientation
    }

    public func analyze(_ page: CIImage) async throws -> PageAnalysis {
        let page = page.atOrigin
        let (orientation, textLineHeight) = try await orientationAndTextLineHeight(of: page)
        let upright = page.oriented(orientation.imageOrientation)
        let paper = background(of: upright)
        let normalized = divide(upright, by: paper)
        let pictureFraction = pictureFraction(paper: Bitmap(paper, longSide: statisticsSize, context: context), normalized: Bitmap(normalized, longSide: statisticsSize, context: context))
        let colorFraction = colorFraction(normalized)
        let look: PageLook = colorFraction >= colorFractionForColor ? .color : .gray
        return PageAnalysis(orientation: orientation, skewDegrees: skew(of: normalized), suggestedLook: look, colorFraction: colorFraction, pictureFraction: pictureFraction, textLineHeight: textLineHeight, markFraction: markFraction(normalized))
    }

    public func render(_ page: CIImage, analysis: PageAnalysis, look: PageLook) -> CIImage {
        var image = page.atOrigin.oriented(analysis.orientation.imageOrientation).atOrigin
        let paper = analysis.pictureFraction >= pictureFractionForPaperColor ? paperColor(of: image) : background(of: image)
        image = whitePaper(divide(image, by: paper))
        if abs(analysis.skewDegrees) >= minimumSkew {
            image = rotated(image, degrees: -analysis.skewDegrees)
        }
        switch look {
        case .color:
            break
        case .gray:
            image = image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        }
        return image.applyingFilter("CIColorClamp")
    }

    // MARK: Lighting

    /// The paper without the ink: a closing removes dark details smaller than the radius while keeping the edges of shadows where they are.
    private func background(of image: CIImage) -> CIImage {
        let extent = image.extent
        let scale = image.scale(toLongSide: backgroundSize)
        let small = image.atOrigin.scaled(by: scale)
        let smallExtent = small.extent
        let paper = small.clampedToExtent()
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: backgroundRadius])
            .applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: backgroundRadius])
            .applyingGaussianBlur(sigma: backgroundBlur)
            .cropped(to: smallExtent)
        let floor = lighting(of: small).applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: deepestShadow, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: deepestShadow, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: deepestShadow, w: 0),
        ])
        return paper.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: floor])
            .cropped(to: smallExtent)
            .clampedToExtent()
            .scaled(by: 1 / scale)
            .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
            .cropped(to: extent)
    }

    /// The paper brightness at the scale of the whole page, ignoring shadows, blocks and pictures.
    private func lighting(of image: CIImage) -> CIImage {
        let scale = image.scale(toLongSide: lightingSize)
        return image.scaled(by: scale).clampedToExtent()
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: lightingRadius])
            .applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: lightingRadius / 2])
            .applyingGaussianBlur(sigma: lightingRadius)
            .scaled(by: 1 / scale)
            .cropped(to: image.extent)
    }

    private func divide(_ image: CIImage, by background: CIImage) -> CIImage {
        let filter = CIFilter.divideBlendMode()
        filter.inputImage = background
        filter.backgroundImage = image
        return (filter.outputImage ?? image).cropped(to: image.extent)
    }

    /// The paper color of the whole page, as a uniform image.
    private func paperColor(of image: CIImage) -> CIImage {
        let bitmap = Bitmap(image, longSide: statisticsSize, context: context)
        let channels = (0..<3).map { c in (0..<bitmap.count).map { bitmap.pixels[$0 * 4 + c] } }
        let paper = channels.map { CGFloat(max(0.05, Bitmap.percentile($0, 0.9))) }
        return CIImage(color: CIColor(red: paper[0], green: paper[1], blue: paper[2], colorSpace: CGColorSpace(name: CGColorSpace.linearSRGB)!)!).cropped(to: image.extent)
    }

    /// Pushes everything above the knee to white and darkens the ink below it.
    private func whitePaper(_ image: CIImage) -> CIImage {
        let gain = CGFloat(1 / paperKnee)
        let filter = CIFilter.colorMatrix()
        filter.inputImage = image
        filter.rVector = CIVector(x: gain, y: 0, z: 0, w: 0)
        filter.gVector = CIVector(x: 0, y: gain, z: 0, w: 0)
        filter.bVector = CIVector(x: 0, y: 0, z: gain, w: 0)
        return (filter.outputImage ?? image)
            .applyingFilter("CIColorClamp")
            .applyingFilter("CIGammaAdjust", parameters: ["inputPower": inkGamma])
    }

    // MARK: Content

    /// Share of the page covered by large dark areas, much darker than the paper, unless they are a shadow.
    private func pictureFraction(paper: Bitmap, normalized: Bitmap) -> Double {
        let luminances = (0..<paper.count).map(paper.luminance)
        let white = Bitmap.percentile(luminances, 0.9)
        let dark = luminances.indices.filter { luminances[$0] < white * pictureDarkness }
        let fraction = Double(dark.count) / Double(max(1, paper.count))
        return fraction < shadowFraction && isShadow(dark, paper: paper, luminances: luminances, normalized: normalized) ? 0 : fraction
    }

    /// Whether dark areas are the shadow of a hand or a phone over the paper: it comes in from a side of the page, without a color of its own, uneven, and with paper under it.
    private func isShadow(_ dark: [Int], paper: Bitmap, luminances: [Float], normalized: Bitmap) -> Bool {
        let (width, height) = (paper.width, paper.height)
        let sides = [
            Double(dark.count { $0 % width == 0 }) / Double(height),
            Double(dark.count { $0 % width == width - 1 }) / Double(height),
            Double(dark.count { $0 / width == 0 }) / Double(width),
            Double(dark.count { $0 / width == height - 1 }) / Double(width),
        ]
        guard sides.contains(where: { $0 >= shadowSide }) else { return false }

        let levels = dark.map { luminances[$0] }
        guard Bitmap.percentile(levels, 0.1) < Bitmap.percentile(levels, 0.9) * flatness else { return false }

        let white = (0..<3).map { channel in max(0.05, Bitmap.percentile((0..<paper.count).map { paper.pixels[$0 * 4 + channel] }, 0.9)) }
        let saturated = dark.count { i in
            let (r, g, b) = paper.rgb(i)
            let color = [r / white[0], g / white[1], b / white[2]]
            let lightest = max(color[0], color[1], color[2])
            return lightest - min(color[0], color[1], color[2]) > lightest * shadowSaturation
        }
        let ink = dark.count { normalized.luminance($0) < inkDarkness }
        return Double(saturated) < Double(dark.count) * saturatedFractionForPicture && Double(ink) < Double(dark.count) * inkFractionForPicture
    }

    private func colorFraction(_ image: CIImage) -> Double {
        let linear = Bitmap(image, longSide: statisticsSize, context: context)
        // Encoding before downsampling reveals dark ink and highlights; retain the linear test for light colors.
        let encoded = Bitmap(image.applyingFilter("CILinearToSRGBToneCurve"), longSide: statisticsSize, context: context)
        var colored = 0
        for i in 0..<linear.count {
            let (r, g, b) = linear.rgb(i)
            if max(r, g, b) - min(r, g, b) >= colorChroma, linear.luminance(i) < 0.85 {
                colored += 1
                continue
            }
            let (red, green, blue) = encoded.rgb(i)
            let lightest = min(1, max(0, max(red, green, blue)))
            let darkest = min(1, max(0, min(red, green, blue)))
            if lightest - darkest >= encodedColorChroma { colored += 1 }
        }
        return Double(colored) / Double(max(1, linear.count))
    }

    /// Away from the sides, where the desk or a shadow may remain.
    private func markFraction(_ normalized: CIImage) -> Double {
        let bitmap = Bitmap(normalized, longSide: statisticsSize, context: context)
        let (width, height) = (bitmap.width, bitmap.height)
        let band = Int(Double(min(width, height)) * skewEdgeBand)
        var inside = 0, marked = 0
        for i in 0..<bitmap.count {
            let (x, y) = (i % width, i / width)
            guard min(x, y, width - 1 - x, height - 1 - y) >= band else { continue }
            inside += 1
            if bitmap.luminance(i) < markDarkness { marked += 1 }
        }
        return Double(marked) / Double(max(1, inside))
    }

    // MARK: Text

    /// A page whose text cannot be read is taken for upright, which the user can still turn.
    private func orientationAndTextLineHeight(of page: CIImage) async throws -> (PageOrientation, Double?) {
        do {
            return try await readOrientation(page)
        } catch {
            if error is CancellationError || Task.isCancelled { throw error }
            return (.up, nil)
        }
    }

    /// The accurate recognizer reads text in any orientation; the direction of its lines says how the page is turned,
    /// and their median height, as a share of the page's long side, how big the text is.
    public static func readOrientation(of page: CIImage) async throws -> (PageOrientation, Double?) {
        let textSize: CGFloat = 1400, minimumLinesForSize = 5
        let extent = page.extent
        var request = RecognizeTextRequest.page()
        request.usesLanguageCorrection = false
        let lines = try await request.perform(on: page.scaled(by: page.scale(toLongSide: textSize)))

        var votes: [PageOrientation: Double] = [:]
        var heights: [Double] = []
        for line in lines {
            let dx = Double(line.topRight.x - line.topLeft.x) * extent.width
            let dy = Double(line.topRight.y - line.topLeft.y) * extent.height
            let orientation: PageOrientation = abs(dx) >= abs(dy) ? (dx > 0 ? .up : .down) : (dy > 0 ? .right : .left)
            votes[orientation, default: 0] += hypot(dx, dy)
            if (line.topCandidates(1).first?.string.count ?? 0) >= 4 {
                heights.append(hypot(Double(line.topLeft.x - line.bottomLeft.x) * extent.width, Double(line.topLeft.y - line.bottomLeft.y) * extent.height))
            }
        }
        let orientation = votes.max { $0.value < $1.value }?.key ?? .up
        guard heights.count >= minimumLinesForSize else { return (orientation, nil) }
        return (orientation, heights.sorted()[heights.count / 2] / max(extent.width, extent.height))
    }

    /// The angle of the text lines, from the ink away from the sides, where a strip of table or a shadow would outweigh the text.
    private func skew(of normalized: CIImage) -> Double {
        let bitmap = Bitmap(normalized, longSide: skewSize, context: context)
        let (width, height) = (bitmap.width, bitmap.height)
        let band = Int(Double(min(width, height)) * skewEdgeBand)
        let ink = (0..<bitmap.count).map { i in
            let (x, y) = (i % width, i / width)
            return min(x, y, width - 1 - x, height - 1 - y) >= band && bitmap.luminance(i) < inkDarkness
        }
        return SkewEstimator().skew(ink: ink, width: width, height: height)
    }

    // MARK: Geometry

    /// Rotates a clean page on white paper large enough to keep all of it.
    private func rotated(_ image: CIImage, degrees: Double) -> CIImage {
        let rotation = CGAffineTransform(rotationAngle: degrees * .pi / 180)
        let page = CIImage(color: .white).cropped(to: image.extent).transformed(by: rotation)
        let extent = page.extent.insetBy(dx: 0.5, dy: 0.5).integral
        let white = CIImage(color: .white).cropped(to: extent)
        return image.clampedToExtent().transformed(by: rotation)
            .applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: white, kCIInputMaskImageKey: page])
            .cropped(to: extent).atOrigin
    }
}
