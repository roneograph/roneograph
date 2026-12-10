import CoreGraphics
import CoreImage
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct PDFPageContent: Sendable {
    public var image: CIImage
    public var look: PageLook
    /// Median text line height as a share of the image's long side, to estimate the size of pages that are not A4 or Letter.
    public var textLineHeight: Double?
    /// Drawn as invisible text over the image, so the page can be searched, selected and read aloud.
    public var text: [TextLine]

    public init(image: CIImage, look: PageLook, textLineHeight: Double? = nil, text: [TextLine] = []) {
        self.image = image
        self.look = look
        self.textLineHeight = textLineHeight
        self.text = text
    }
}

public enum PDFWriterError: Error {
    case cannotCreateDocument
    case cannotEncodePage
}

/// Writes one image per page under the invisible text of the page, in 4 bits per pixel without loss or as a JPEG, whichever is smaller:
/// a gray page in 16 gray levels, a color page in 10 grays and up to 6 colors of the page.
public struct PDFWriter: Sendable {
    private let context: CIContext
    private let sizing = PageSizing()
    private let creator = "Roneograph"
    private let dpi: CGFloat = 150
    private let jpegQuality = 0.5

    public init(context: CIContext) {
        self.context = context
    }

    /// `details` go into the metadata: the issuer as the author, the document type, issuer and number as keywords, and the document date as the creation and modification dates.
    public func data(pages: [PDFPageContent], title: String, subject: String? = nil, details: DocumentDetails = DocumentDetails(), defaultPaper: Paper) throws -> Data {
        let document = try document(title: title, subject: subject, details: details, defaultPaper: defaultPaper)
        for page in pages {
            try document.add(page)
        }
        return document.close()
    }

    /// A PDF written one page at a time, so the image of a page can be released once it is added.
    public func document(title: String, subject: String? = nil, details: DocumentDetails = DocumentDetails(), defaultPaper: Paper) throws -> Document {
        try Document(writer: self, title: title, subject: subject, details: details, defaultPaper: defaultPaper)
    }

    public final class Document {
        private let writer: PDFWriter
        private let defaultPaper: Paper
        private let data = NSMutableData()
        private let pdf: CGContext
        /// One font for the whole document: the PDF embeds a font subset for each font object it is given.
        private let font: CTFont

        fileprivate init(writer: PDFWriter, title: String, subject: String?, details: DocumentDetails, defaultPaper: Paper) throws {
            guard let font = BlankFont.make(size: 12) else { throw PDFWriterError.cannotCreateDocument }
            self.writer = writer
            self.defaultPaper = defaultPaper
            self.font = font
            var info: [CFString: Any] = [kCGPDFContextTitle: title, kCGPDFContextCreator: writer.creator, kCGPDFContextCreatePDFA: true]
            if let subject { info[kCGPDFContextSubject] = subject }
            if let issuer = details.issuer { info[kCGPDFContextAuthor] = issuer }
            let keywords = [details.documentType == .other ? nil : details.documentType.rawValue, details.issuer, details.number].compactMap(\.self)
            if !keywords.isEmpty { info[kCGPDFContextKeywords] = keywords }
            // Not in the headers of Core Graphics, which otherwise dates a PDF when it is written.
            if let date = details.date { info["CGPDFContextDate" as CFString] = date }
            guard let consumer = CGDataConsumer(data: data as CFMutableData),
                  let pdf = CGContext(consumer: consumer, mediaBox: nil, info as CFDictionary) else {
                throw PDFWriterError.cannotCreateDocument
            }
            self.pdf = pdf
        }

        public func add(_ page: PDFPageContent) throws {
            let image = page.image.atOrigin
            var box = CGRect(origin: .zero, size: writer.sizing.pageSize(forImage: image.extent.size, textLineHeight: page.textLineHeight, defaultPaper: defaultPaper))
            let resized = writer.resample(image, to: CGSize(width: box.width / 72 * writer.dpi, height: box.height / 72 * writer.dpi))
            let encoded = try writer.encoded(resized, look: page.look)
            pdf.beginPDFPage([kCGPDFContextMediaBox: Data(bytes: &box, count: MemoryLayout<CGRect>.size)] as CFDictionary)
            pdf.draw(encoded, in: box)
            writer.drawInvisibly(page.text, in: pdf, font: font, pageSize: box.size)
            pdf.endPDFPage()
        }

        public func close() -> Data {
            pdf.closePDF()
            return data as Data
        }
    }

    /// Stretches each line over the place where it was read, so a selection covers the printed words.
    /// A line is written along the nearest of the four directions of the page, at its own height around its center: pdftotext, which Paperless reads the text with,
    /// cuts a leaning line into pieces and mixes the letters of lines whose boxes overlap, as the leaning lines of a stamp do.
    private func drawInvisibly(_ lines: [TextLine], in pdf: CGContext, font: CTFont, pageSize: CGSize) {
        let attributes = [NSAttributedString.Key(kCTFontAttributeName as String): font]
        pdf.saveGState()
        pdf.setTextDrawingMode(.invisible)
        for line in lines where !line.text.isEmpty {
            let corners = line.corners.corners.map { CGPoint(x: $0.x * pageSize.width, y: (1 - $0.y) * pageSize.height) }
            let topLeft = corners[0], bottomRight = corners[2], bottomLeft = corners[3]
            let quarterTurns = (atan2(bottomRight.y - bottomLeft.y, bottomRight.x - bottomLeft.x) / (.pi / 2)).rounded()
            let length = hypot(bottomRight.x - bottomLeft.x, bottomRight.y - bottomLeft.y), height = hypot(topLeft.x - bottomLeft.x, topLeft.y - bottomLeft.y)
            // Short of its ends, so a line that touches the next one on its row is not read as one word with it.
            let width = length - 2 * min(0.1 * height, 0.25 * length)
            let text = CTLineCreateWithAttributedString(NSAttributedString(string: line.text, attributes: attributes))
            var ascent: CGFloat = 0, descent: CGFloat = 0
            let natural = CTLineGetTypographicBounds(text, &ascent, &descent, nil)
            guard natural > 0, ascent + descent > 0, width > 0, height > 0 else { continue }
            let scaleY = height / (ascent + descent)
            pdf.saveGState()
            pdf.translateBy(x: corners.map(\.x).reduce(0, +) / 4, y: corners.map(\.y).reduce(0, +) / 4)
            pdf.rotate(by: quarterTurns * .pi / 2)
            pdf.translateBy(x: -width / 2, y: descent * scaleY - height / 2)
            pdf.scaleBy(x: width / natural, y: scaleY)
            pdf.textMatrix = .identity
            pdf.textPosition = .zero
            CTLineDraw(text, pdf)
            pdf.restoreGState()
        }
        pdf.restoreGState()
    }

    /// Resamples to the target pixel size, or to the page proportions at the image's own resolution when it has fewer pixels.
    private func resample(_ image: CIImage, to target: CGSize) -> CIImage {
        let size = image.extent.size
        let k = min(1, max(size.width / target.width, size.height / target.height))
        let width = max(1, (target.width * k).rounded()), height = max(1, (target.height * k).rounded())
        let scaleY = height / size.height
        let scaled = image.clampedToExtent().applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scaleY, kCIInputAspectRatioKey: (width / size.width) / scaleY])
        return scaled.cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
    }

    /// Text on white paper is smaller in a few levels and colors, without the ringing of a JPEG around the letters; pictures are smaller as a JPEG.
    private func encoded(_ image: CIImage, look: PageLook) throws -> CGImage {
        let gray = look == .gray
        let space = gray ? PageGray.generic : CGColorSpace(name: CGColorSpace.sRGB)!
        guard let rendered = context.createCGImage(image, from: image.extent, format: gray ? .L8 : .RGBA8, colorSpace: space),
              let pixels = gray ? rendered.copy(colorSpace: PageGray.colorSpace) : rendered else {
            throw PDFWriterError.cannotEncodePage
        }
        let jpeg = try jpeg(pixels)
        guard let lossless = gray ? sixteenLevels(of: pixels) : paletted(pixels, space: space),
              embeddedSize(of: lossless) < embeddedSize(of: jpeg) else { return jpeg }
        return lossless
    }

    /// The color image as indexes into the palette of the page.
    private func paletted(_ pixels: CGImage, space: CGColorSpace) -> CGImage? {
        guard pixels.bitsPerPixel == 32, pixels.bitmapInfo.intersection(.byteOrderMask).isEmpty,
              [.premultipliedLast, .last, .noneSkipLast].contains(pixels.alphaInfo),
              let data = pixels.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return nil }
        let palette = PagePalette(pixels: bytes, width: pixels.width, height: pixels.height, bytesPerRow: pixels.bytesPerRow)
        guard let indexed = CGColorSpace(indexedBaseSpace: space, last: palette.table.count / 3 - 1, colorTable: palette.table) else { return nil }
        return fourBits(palette.indexes, width: pixels.width, height: pixels.height, space: indexed)
    }

    /// The gray image in 16 levels.
    private func sixteenLevels(of pixels: CGImage) -> CGImage? {
        guard pixels.bitsPerPixel == 8, let data = pixels.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return nil }
        let width = pixels.width, height = pixels.height, sourceRow = pixels.bytesPerRow
        var levels = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                levels[y * width + x] = UInt8((Int(bytes[y * sourceRow + x]) * 15 + 127) / 255)
            }
        }
        return fourBits(levels, width: width, height: height, space: PageGray.colorSpace)
    }

    /// An image of values below 16 given one per pixel, with 4 bits per pixel, which the PDF stores as it is, compressed without loss.
    private func fourBits(_ values: [UInt8], width: Int, height: Int, space: CGColorSpace) -> CGImage? {
        let row = (width + 1) / 2
        var packed = [UInt8](repeating: 0, count: row * height)
        for y in 0..<height {
            for x in 0..<width {
                let value = values[y * width + x]
                packed[y * row + x / 2] |= x.isMultiple(of: 2) ? value << 4 : value
            }
        }
        guard let provider = CGDataProvider(data: Data(packed) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 4, bitsPerPixel: 4, bytesPerRow: row, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// The size of a PDF with only this image, to compare two encodings of a page as the PDF stores them.
    private func embeddedSize(of image: CGImage) -> Int {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let consumer = CGDataConsumer(data: data as CFMutableData), let pdf = CGContext(consumer: consumer, mediaBox: &box, nil) else { return .max }
        pdf.beginPDFPage(nil)
        pdf.draw(image, in: box)
        pdf.endPDFPage()
        pdf.closePDF()
        return data.count
    }

    private func jpeg(_ pixels: CGImage) throws -> CGImage {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw PDFWriterError.cannotEncodePage
        }
        CGImageDestinationAddImage(destination, pixels, [kCGImageDestinationLossyCompressionQuality: jpegQuality] as CFDictionary)
        // A JPEG-backed image is embedded in the PDF as is, without being decoded and compressed again.
        guard CGImageDestinationFinalize(destination), let provider = CGDataProvider(data: data),
              let jpeg = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            throw PDFWriterError.cannotEncodePage
        }
        return jpeg
    }
}
