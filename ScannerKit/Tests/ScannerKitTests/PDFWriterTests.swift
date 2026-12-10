import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import PDFKit
@testable import ScannerKit
import ScannerKitTesting
import Testing

struct PDFWriterTests {
    let context = CIContext()

    @Test func writesOnePagePerImageAtTheRightSize() throws {
        let page = SyntheticPage().render()
        let data = try PDFWriter(context: context).data(pages: [PDFPageContent(image: page, look: .gray), PDFPageContent(image: page, look: .color)], title: "Invoice", defaultPaper: .a4)
        let document = try #require(PDFDocument(data: data))
        #expect(document.pageCount == 2)
        let box = try #require(document.page(at: 0)).bounds(for: .mediaBox)
        #expect(abs(box.width - Paper.a4.size.width) < 1 && abs(box.height - Paper.a4.size.height) < 1)
        #expect(document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == "Invoice")
        #expect(document.documentAttributes?[PDFDocumentAttribute.creatorAttribute] as? String == "Roneograph")
        #expect(document.documentAttributes?[PDFDocumentAttribute.subjectAttribute] == nil)
    }

    @Test func writesTheCommentAsTheSubject() throws {
        let comment = "Lunch with Ada & Linus <Café Nord>\nto plan the release"
        let data = try PDFWriter(context: context).data(pages: [PDFPageContent(image: SyntheticPage().render(), look: .gray)], title: "Receipt", subject: comment, defaultPaper: .a4)
        let document = try #require(PDFDocument(data: data))
        #expect(document.documentAttributes?[PDFDocumentAttribute.subjectAttribute] as? String == comment)
    }

    @Test func writesTheDetailsAsAuthorKeywordsAndCreationDate() throws {
        let date = try #require(Calendar(identifier: .gregorian).date(from: DateComponents(timeZone: .current, year: 2026, month: 10, day: 12, hour: 12)))
        let details = DocumentDetails(documentType: .invoice, issuer: "Énergie Lumen", date: date, number: "2026-114")
        let data = try PDFWriter(context: context).data(pages: [PDFPageContent(image: SyntheticPage().render(), look: .gray)], title: "Facture", subject: "Café", details: details, defaultPaper: .a4)
        let attributes = try #require(PDFDocument(data: data)?.documentAttributes)
        #expect(attributes[PDFDocumentAttribute.authorAttribute] as? String == "Énergie Lumen")
        #expect(attributes[PDFDocumentAttribute.subjectAttribute] as? String == "Café")
        #expect(attributes[PDFDocumentAttribute.keywordsAttribute] as? [String] == ["Invoice", "Énergie Lumen", "2026-114"])
        #expect(attributes[PDFDocumentAttribute.creationDateAttribute] as? Date == date)
        #expect(attributes[PDFDocumentAttribute.modificationDateAttribute] as? Date == date)
        let stamp = date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day().time(includingFractionalSeconds: false).timeZone(separator: .colon))
        #expect(try xmp(of: data).contains("<xmp:CreateDate>\(stamp)</xmp:CreateDate>"))
        #expect(data.range(of: Data("/Prev".utf8)) == nil)
    }

    @Test func writesNoDetailNotFound() throws {
        let data = try PDFWriter(context: context).data(pages: [PDFPageContent(image: SyntheticPage().render(), look: .gray)], title: "Scan", details: DocumentDetails(documentType: .other), defaultPaper: .a4)
        let attributes = try #require(PDFDocument(data: data)?.documentAttributes)
        #expect(attributes[PDFDocumentAttribute.authorAttribute] == nil)
        #expect(attributes[PDFDocumentAttribute.keywordsAttribute] == nil)
        let created = try #require(attributes[PDFDocumentAttribute.creationDateAttribute] as? Date)
        #expect(abs(created.timeIntervalSinceNow) < 60)
    }

    @Test func writesEachPageInItsOrderAtItsOwnSize() throws {
        let landscape = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 1188, height: 840))
        let portrait = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 840, height: 1188))
        let document = try PDFWriter(context: context).document(title: "Invoice", defaultPaper: .a4)
        try document.add(PDFPageContent(image: landscape, look: .gray))
        try document.add(PDFPageContent(image: portrait, look: .gray))
        let data = document.close()

        let pdf = try #require(PDFDocument(data: data))
        #expect(pdf.pageCount == 2)
        let boxes = try (0..<2).map { try #require(pdf.page(at: $0)).bounds(for: .mediaBox).size }
        #expect(boxes[0].width > boxes[0].height && boxes[1].width < boxes[1].height)
        #expect(try pixels(ofPage: 1, of: data).allSatisfy { $0 == 255 })
        #expect(try pixels(ofPage: 2, of: data).allSatisfy { $0 == 0 })
    }

    @Test func declaresPDFAWithAnOutputIntent() throws {
        let data = try PDFWriter(context: context).data(pages: [PDFPageContent(image: SyntheticPage().render(), look: .color)], title: "Invoice", defaultPaper: .a4)
        let document = try #require(CGPDFDocument(CGDataProvider(data: data as CFData)!))
        let catalog = try #require(document.catalog)

        let xmp = try xmp(of: data)
        #expect(xmp.contains("<pdfaid:part>2</pdfaid:part>"))
        #expect(xmp.contains("<pdfaid:conformance>B</pdfaid:conformance>"))

        var intents: CGPDFArrayRef?, intent: CGPDFDictionaryRef?, subtype: UnsafePointer<CChar>?
        #expect(CGPDFDictionaryGetArray(catalog, "OutputIntents", &intents))
        #expect(intents.map { CGPDFArrayGetDictionary($0, 0, &intent) } == true)
        #expect(intent.map { CGPDFDictionaryGetName($0, "S", &subtype) } == true)
        #expect(subtype.map { String(cString: $0) } == "GTS_PDFA1")
    }

    @Test func writesAGrayPageOfTextInSixteenLosslessLevels() throws {
        let text = whitePaper(SyntheticPage().render())
        let levels = try PDFWriter(context: context).data(pages: [PDFPageContent(image: text, look: .gray)], title: "", defaultPaper: .a4)
        #expect(levels.range(of: Data("/BitsPerComponent 4".utf8)) != nil)
        #expect(levels.range(of: Data("/DCTDecode".utf8)) == nil)
    }

    @Test func writesAColorPageOfTextInItsGraysAndColorsWithoutLoss() throws {
        let page = PageCleaner(context: context).render(SyntheticPage(stamp: true).render(), analysis: .sample, look: .color)
        let data = try PDFWriter(context: context).data(pages: [PDFPageContent(image: page, look: .color)], title: "", defaultPaper: .a4)
        #expect(data.range(of: Data("/Indexed".utf8)) != nil)
        #expect(data.range(of: Data("/DCTDecode".utf8)) == nil)
        #expect(data.range(of: Data("/BitsPerComponent 4".utf8)) != nil)

        let size = Paper.a4.size, source = SyntheticPage.size
        let rendered = try colorPixels(ofFirstPageOf: data)
        func pixel(_ x: CGFloat, _ y: CGFloat) -> [UInt8] {
            let offset = (Int((1 - y / source.height) * size.height) * Int(size.width) + Int(x / source.width * size.width)) * 4
            return Array(rendered[offset..<(offset + 3)])
        }
        let stamp = pixel(520, 165), paper = pixel(630, 165), ink = pixel(420, 80)
        #expect(stamp[0] > 170 && stamp[1] < 90 && stamp[2] < 100, "stamp \(stamp)")
        #expect(paper == [255, 255, 255], "paper \(paper)")
        #expect(ink.allSatisfy { $0 < 40 }, "ink \(ink)")
    }

    @Test func keepsAYellowMarkInTheAutomaticallyChosenLook() async throws {
        let source = SyntheticPage.size
        let paper = CIImage(color: .white).cropped(to: CGRect(origin: .zero, size: source))
        let yellow = CIColor(red: 1, green: 1, blue: 100 / 255.0, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!
        let page = CIImage(color: yellow).cropped(to: CGRect(x: 100, y: 500, width: 600, height: 8)).composited(over: paper)
        let cleaner = PageCleaner(context: context) { _ in (.up, nil) }
        let analysis = try await cleaner.analyze(page)
        let clean = cleaner.render(page, analysis: analysis, look: analysis.suggestedLook)
        let data = try PDFWriter(context: context).data(pages: [PDFPageContent(image: clean, look: analysis.suggestedLook)], title: "Invoice", defaultPaper: .a4)

        let size = Paper.a4.size
        let pixels = try colorPixels(ofFirstPageOf: data)
        let offset = (Int((1 - 504 / source.height) * size.height) * Int(size.width) + Int(size.width / 2)) * 4
        #expect(pixels[offset] > 200 && pixels[offset + 1] > 200 && pixels[offset + 2] < 150)
    }

    @Test(arguments: [PageLook.gray, .color])
    func writesAPictureAsJPEG(look: PageLook) throws {
        let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!.applyingGaussianBlur(sigma: 6).cropped(to: CGRect(x: 0, y: 0, width: 1240, height: 1754))
        let picture = try PDFWriter(context: context).data(pages: [PDFPageContent(image: noise, look: look)], title: "", defaultPaper: .a4)
        #expect(picture.range(of: Data("/DCTDecode".utf8)) != nil)
        #expect(picture.range(of: Data("/BitsPerComponent 4".utf8)) == nil)
        #expect(picture.range(of: Data("/Indexed".utf8)) == nil)
    }

    @Test func keepsAFaintMarkOnAGrayPageOfText() throws {
        let faint: UInt8 = 230
        let width = 620, height = 877
        var gray = [UInt8](repeating: 255, count: width * height)
        for y in 400..<440 { for x in 100..<520 { gray[y * width + x] = faint } }
        for y in stride(from: 100, to: 300, by: 20) { for x in 100..<520 { gray[y * width + x] = 0 } }
        let space = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!
        let bitmap = try #require(CGContext(data: &gray, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue))
        let page = CIImage(cgImage: try #require(bitmap.makeImage()))
        let data = try PDFWriter(context: context).data(pages: [PDFPageContent(image: page, look: .gray)], title: "", defaultPaper: .a4)
        #expect(data.range(of: Data("/BitsPerComponent 4".utf8)) != nil)

        let rendered = try pixels(ofFirstPageOf: data)
        let size = Paper.a4.size
        let mark = rendered[Int(size.height) * 420 / height * Int(size.width) + Int(size.width) / 2]
        #expect(abs(Int(mark) - Int(faint)) <= 9)
        #expect(rendered[Int(size.height) * 700 / height * Int(size.width) + Int(size.width) / 2] == 255)
    }

    @Test func embedsAGrayProfileOfLessThanAKilobyte() throws {
        let text = try PDFWriter(context: context).data(pages: [PDFPageContent(image: whitePaper(SyntheticPage().render()), look: .gray)], title: "", defaultPaper: .a4)
        #expect(try #require(try profile(ofImageOnFirstPageOf: text)).count < 1000)

        let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!.applyingGaussianBlur(sigma: 6).cropped(to: CGRect(x: 0, y: 0, width: 1240, height: 1754))
        let picture = try PDFWriter(context: context).data(pages: [PDFPageContent(image: noise, look: .gray)], title: "", defaultPaper: .a4)
        #expect(try #require(try profile(ofImageOnFirstPageOf: picture)).count < 1000)
        #expect(picture.range(of: Data("Generic Gray Gamma 2.2 Profile".utf8)) == nil)
    }

    @Test func showsEachGrayLevelAsCoreGraphicsOwnGrayProfileDoes() throws {
        let width = 640, height = 960, band = height / 16
        var gray = [UInt8](repeating: 255, count: width * height)
        for y in 0..<height { for x in 0..<width { gray[y * width + x] = UInt8(y / band * 17) } }
        let bitmap = try #require(CGContext(data: &gray, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!, bitmapInfo: CGImageAlphaInfo.none.rawValue))
        let reference = try #require(bitmap.makeImage())
        let data = try PDFWriter(context: context).data(pages: [PDFPageContent(image: CIImage(cgImage: reference), look: .gray)], title: "", defaultPaper: .a4)
        #expect(data.range(of: Data("/BitsPerComponent 4".utf8)) != nil)

        let size = Paper.a4.size
        var expected = [UInt8](repeating: 0, count: Int(size.width) * Int(size.height))
        let screen = try #require(CGContext(data: &expected, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: Int(size.width), space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        screen.draw(reference, in: CGRect(origin: .zero, size: size))
        let rendered = try pixels(ofFirstPageOf: data)
        for level in 0..<16 {
            let offset = (Int(size.height) * (2 * level + 1) / 32) * Int(size.width) + Int(size.width) / 2
            #expect(rendered[offset] == expected[offset], "level \(level): \(rendered[offset]) instead of \(expected[offset])")
        }
    }

    @Test(arguments: [(PageLook.gray, 1), (.color, 3)])
    func writesEachLookWithItsColorComponents(look: PageLook, components: Int) throws {
        let data = try PDFWriter(context: context).data(pages: [PDFPageContent(image: SyntheticPage().render(), look: look)], title: "", defaultPaper: .a4)
        #expect(try componentCount(ofImageOnFirstPageOf: data) == components)
    }

    @Test func neverUpscalesASmallImage() throws {
        let tiny = SyntheticPage().render().transformed(by: CGAffineTransform(scaleX: 0.25, y: 0.25))
        let data = try PDFWriter(context: context).data(pages: [PDFPageContent(image: tiny, look: .gray)], title: "", defaultPaper: .a4)
        #expect(data.range(of: Data("/Width 210".utf8)) != nil)
    }

    @Test func makesTheTextSearchableOverTheWordsItWasReadFrom() throws {
        let line = TextLine(text: "Invoice 2026-114 Lumen Energy", frame: CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.02))
        let data = try PDFWriter(context: context).data(pages: [PDFPageContent(image: SyntheticPage().render(), look: .gray, text: [line])], title: "", defaultPaper: .a4)
        let document = try #require(PDFDocument(data: data))
        #expect(document.page(at: 0)?.string?.contains("Invoice 2026-114 Lumen Energy") == true)

        let found = try #require(document.findString("Invoice 2026-114 Lumen Energy", withOptions: []).first)
        let bounds = found.bounds(for: try #require(document.page(at: 0)))
        let size = Paper.a4.size
        let expected = CGRect(x: 0.1 * size.width, y: 0.78 * size.height, width: 0.5 * size.width, height: 0.02 * size.height)
        #expect(abs(bounds.minX - expected.minX) < 2 && abs(bounds.maxX - expected.maxX) < 2)
        #expect(abs(bounds.midY - expected.midY) < expected.height / 2)
    }

    @Test func writesALeaningLineLevelAtItsOwnHeightAroundItsCenter() throws {
        let size = Paper.a4.size, lean = 15.0 * .pi / 180, length = 240.0, height = 14.0
        let start = CGPoint(x: 120, y: 400), end = CGPoint(x: start.x + length * cos(lean), y: start.y - length * sin(lean))
        let up = CGPoint(x: -height * sin(lean), y: -height * cos(lean))
        func unit(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x / size.width, y: point.y / size.height) }
        let corners = Quad(topLeft: unit(CGPoint(x: start.x + up.x, y: start.y + up.y)), topRight: unit(CGPoint(x: end.x + up.x, y: end.y + up.y)), bottomRight: unit(end), bottomLeft: unit(start))
        let line = TextLine(text: "Paid on 12 October 2026", corners: corners)
        #expect(line.frame.height * size.height > 5 * height)

        let bounds = try bounds(of: line.text, in: [line])
        #expect(abs(bounds.height - height) < 3, "\(bounds)")
        #expect(abs(bounds.width - length) < 6, "\(bounds)")
        #expect(abs(bounds.midX - (start.x + end.x + up.x) / 2) < 2 && abs(bounds.midY - (size.height - (start.y + end.y + up.y) / 2)) < 2, "\(bounds)")
    }

    @Test func writesALineThatRunsUpThePageTurned() throws {
        let line = TextLine(text: "Reference 2026-114", corners: Quad(topLeft: CGPoint(x: 0.9, y: 0.6), topRight: CGPoint(x: 0.9, y: 0.3), bottomRight: CGPoint(x: 0.92, y: 0.3), bottomLeft: CGPoint(x: 0.92, y: 0.6)))
        let data = try PDFWriter(context: context).data(pages: [PDFPageContent(image: SyntheticPage().render(), look: .gray, text: [line])], title: "", defaultPaper: .a4)
        let page = try #require(PDFDocument(data: data)?.page(at: 0))
        let start = try #require(page.string?.range(of: line.text)).lowerBound.utf16Offset(in: page.string ?? "")
        let first = try #require(page.selection(for: NSRange(location: start, length: 1))).bounds(for: page)
        let last = try #require(page.selection(for: NSRange(location: start + line.text.utf16.count - 1, length: 1))).bounds(for: page)
        let size = Paper.a4.size
        #expect(abs(first.midX - 0.91 * size.width) < 3 && abs(last.midX - 0.91 * size.width) < 3, "\(first) \(last)")
        #expect(first.midY < 0.43 * size.height && last.midY > 0.67 * size.height, "\(first) \(last)")
    }

    @Test func keepsTwoLinesThatTouchOnARowApart() throws {
        let left = TextLine(text: "Amount due", frame: CGRect(x: 0.1, y: 0.2, width: 0.2, height: 0.02))
        let right = TextLine(text: "Quantity", frame: CGRect(x: 0.3, y: 0.2, width: 0.15, height: 0.02))
        let gap = try bounds(of: right.text, in: [left, right]).minX - bounds(of: left.text, in: [left, right]).maxX
        #expect(gap > 2, "\(gap)")
    }

    @Test func writesTheLettersOfALigatureOneByOne() throws {
        let line = TextLine(text: "office", frame: CGRect(x: 0.1, y: 0.2, width: 0.2, height: 0.02))
        let data = try PDFWriter(context: context).data(pages: [PDFPageContent(image: SyntheticPage().render(), look: .gray, text: [line])], title: "", defaultPaper: .a4)
        #expect(try shownText(onFirstPageOf: data).glyphs == 6)
    }

    @Test func writesALineOfTextAsOneString() throws {
        let line = TextLine(text: "The quick brown fox jumps over the lazy dog: 1 234,56 €", frame: CGRect(x: 0.1, y: 0.2, width: 0.6, height: 0.02))
        let data = try PDFWriter(context: context).data(pages: [PDFPageContent(image: SyntheticPage().render(), look: .gray, text: [line, line])], title: "", defaultPaper: .a4)
        #expect(try shownText(onFirstPageOf: data).strings == 2)
    }

    @Test func embedsNoShapeForTheLettersOfTheText() throws {
        let line = TextLine(text: "The quick brown fox jumps over the lazy dog: Zoë paid 1 234,56 € on 12/10/2026 (ÀÉÎÕÜ çñß)", frame: CGRect(x: 0.1, y: 0.2, width: 0.8, height: 0.02))
        let image = SyntheticPage().render()
        let writer = PDFWriter(context: context)
        let withText = try writer.data(pages: [PDFPageContent(image: image, look: .gray, text: [line])], title: "", defaultPaper: .a4)
        let withoutText = try writer.data(pages: [PDFPageContent(image: image, look: .gray)], title: "", defaultPaper: .a4)
        #expect(withText.count - withoutText.count < 2500, "\(withText.count - withoutText.count) bytes")
        #expect(try #require(PDFDocument(data: withText)).string?.contains(line.text) == true)
    }

    @Test func embedsOneFontForTextOfEverySizeOnEveryPage() throws {
        let lines = (0..<200).map { TextLine(text: "Line \($0) of the invoice", frame: CGRect(x: 0.1, y: 0.004 * Double($0), width: 0.5, height: 0.002 + 0.0001 * Double($0))) }
        let page = PDFPageContent(image: SyntheticPage().render(), look: .gray, text: lines)
        let data = try PDFWriter(context: context).data(pages: [page, page, page], title: "", defaultPaper: .a4)
        #expect(String(decoding: data, as: UTF8.self).components(separatedBy: "/FontFile").count - 1 == 1)
    }

    @Test(arguments: [(PageLook.gray, 1.0), (.gray, 2.0), (.color, 1.0), (.color, 2.0)])
    func keepsTheEdgesOfAWhitePageWhite(look: PageLook, scale: CGFloat) throws {
        let white = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 840 * scale, height: 1188 * scale))
        let data = try PDFWriter(context: context).data(pages: [PDFPageContent(image: white, look: look)], title: "", defaultPaper: .a4)
        let (pixels, width, height) = try grayImage(onFirstPageOf: data)
        #expect(width == (scale == 1 ? 840 : 1240))
        let edges = edgePixels(of: pixels, width: width, height: height)
        #expect(edges.allSatisfy { $0 == 255 }, "darkest edge pixel \(edges.min() ?? 0)")
    }

    @Test func keepsTheTextInvisible() throws {
        let image = SyntheticPage().render()
        let line = TextLine(text: "Invoice 2026-114 Lumen Energy", frame: CGRect(x: 0.1, y: 0.02, width: 0.5, height: 0.03))
        let writer = PDFWriter(context: context)
        let withText = try writer.data(pages: [PDFPageContent(image: image, look: .gray, text: [line])], title: "", defaultPaper: .a4)
        let withoutText = try writer.data(pages: [PDFPageContent(image: image, look: .gray)], title: "", defaultPaper: .a4)
        #expect(try pixels(ofFirstPageOf: withText) == pixels(ofFirstPageOf: withoutText))
    }

    /// Where a search finds `text` on a page written with `lines`, in points from the bottom left.
    private func bounds(of text: String, in lines: [TextLine]) throws -> CGRect {
        let data = try PDFWriter(context: context).data(pages: [PDFPageContent(image: SyntheticPage().render(), look: .gray, text: lines)], title: "", defaultPaper: .a4)
        let document = try #require(PDFDocument(data: data))
        let found = try #require(document.findString(text, withOptions: []).first)
        return found.bounds(for: try #require(document.page(at: 0)))
    }

    /// The strings shown by the text operators of the first page and their glyphs: readers other than Apple's cannot turn a ligature glyph back into its letters,
    /// and a line cut into a string per letter takes more room.
    private func shownText(onFirstPageOf data: Data) throws -> (strings: Int, glyphs: Int) {
        let document = try #require(CGPDFDocument(CGDataProvider(data: data as CFData)!))
        let page = try #require(document.page(at: 1))
        var counts = [0, 0]
        let table = try #require(CGPDFOperatorTableCreate())
        CGPDFOperatorTableSetCallback(table, "Tj") { scanner, info in
            var string: CGPDFStringRef?
            guard CGPDFScannerPopString(scanner, &string), let string, let counts = info?.assumingMemoryBound(to: Int.self) else { return }
            counts[0] += 1
            counts[1] += CGPDFStringGetLength(string)
        }
        CGPDFOperatorTableSetCallback(table, "TJ") { scanner, info in
            var array: CGPDFArrayRef?
            guard CGPDFScannerPopArray(scanner, &array), let array, let counts = info?.assumingMemoryBound(to: Int.self) else { return }
            for index in 0..<CGPDFArrayGetCount(array) {
                var string: CGPDFStringRef?
                guard CGPDFArrayGetString(array, index, &string), let string else { continue }
                counts[0] += 1
                counts[1] += CGPDFStringGetLength(string)
            }
        }
        let stream = CGPDFContentStreamCreateWithPage(page)
        let scanner = CGPDFScannerCreate(stream, table, &counts)
        #expect(CGPDFScannerScan(scanner))
        CGPDFScannerRelease(scanner)
        CGPDFContentStreamRelease(stream)
        CGPDFOperatorTableRelease(table)
        return (counts[0], counts[1])
    }

    /// The image of the first page in 8-bit gray, row 0 at the top.
    private func xmp(of data: Data) throws -> String {
        let document = try #require(CGPDFDocument(CGDataProvider(data: data as CFData)!))
        var metadata: CGPDFStreamRef?, format = CGPDFDataFormat.raw
        #expect(CGPDFDictionaryGetStream(try #require(document.catalog), "Metadata", &metadata))
        return try #require(metadata.flatMap { CGPDFStreamCopyData($0, &format) }.map { String(decoding: $0 as Data, as: UTF8.self) })
    }

    private func grayImage(onFirstPageOf data: Data) throws -> (pixels: [UInt8], width: Int, height: Int) {
        let document = try #require(CGPDFDocument(CGDataProvider(data: data as CFData)!))
        defer { withExtendedLifetime(document) {} }
        let page = try #require(document.page(at: 1)?.dictionary)
        var resources: CGPDFDictionaryRef?, images: CGPDFDictionaryRef?
        #expect(CGPDFDictionaryGetDictionary(page, "Resources", &resources))
        #expect(resources.map { CGPDFDictionaryGetDictionary($0, "XObject", &images) } == true)
        var stream: CGPDFStreamRef?
        CGPDFDictionaryApplyBlock(try #require(images), { _, object, _ in
            CGPDFObjectGetValue(object, .stream, &stream)
            return stream == nil
        }, nil)
        let image = try #require(stream)
        var format = CGPDFDataFormat.raw, width: CGPDFInteger = 0, height: CGPDFInteger = 0
        let bytes = try #require(CGPDFStreamCopyData(image, &format)) as Data
        let dictionary = try #require(CGPDFStreamGetDictionary(image))
        #expect(CGPDFDictionaryGetInteger(dictionary, "Width", &width) && CGPDFDictionaryGetInteger(dictionary, "Height", &height))
        var pixels = [UInt8](repeating: 0, count: width * height)
        if format == .raw {
            let packed = [UInt8](bytes), row = (width + 1) / 2
            var values = [UInt8](repeating: 0, count: width * height)
            for y in 0..<height {
                for x in 0..<width {
                    let byte = packed[y * row + x / 2]
                    values[y * width + x] = x.isMultiple(of: 2) ? byte >> 4 : byte & 15
                }
            }
            var space: CGPDFArrayRef?, table: CGPDFStringRef?
            if CGPDFDictionaryGetArray(dictionary, "ColorSpace", &space), space.map({ CGPDFArrayGetString($0, 3, &table) }) == true {
                let colors = try #require(table.flatMap { CGPDFStringGetBytePtr($0) })
                for index in pixels.indices {
                    let color = colors + Int(values[index]) * 3
                    pixels[index] = UInt8((Int(color[0]) * 299 + Int(color[1]) * 587 + Int(color[2]) * 114 + 500) / 1000)
                }
            } else {
                pixels = values.map { $0 * 17 }
            }
        } else {
            let decoded = try #require(CGImageSourceCreateWithData(bytes as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
            let bitmap = try #require(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            bitmap.draw(decoded, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return (pixels, width, height)
    }

    /// The ICC profile of the image on the first page, or of the colors it indexes.
    private func profile(ofImageOnFirstPageOf data: Data) throws -> Data? {
        try profileStream(ofImageOnFirstPageOf: data) { stream in
            var format = CGPDFDataFormat.raw
            return CGPDFStreamCopyData(stream, &format) as Data?
        }
    }

    /// Components of the ICC profile of the image on the first page, or of the colors it indexes.
    private func componentCount(ofImageOnFirstPageOf data: Data) throws -> Int? {
        try profileStream(ofImageOnFirstPageOf: data) { stream in
            var count: CGPDFInteger = 0
            return CGPDFDictionaryGetInteger(try #require(CGPDFStreamGetDictionary(stream)), "N", &count) ? count : nil
        }
    }

    private func profileStream<Value>(ofImageOnFirstPageOf data: Data, read: (CGPDFStreamRef) throws -> Value?) throws -> Value? {
        let document = try #require(CGPDFDocument(CGDataProvider(data: data as CFData)!))
        defer { withExtendedLifetime(document) {} }
        let page = try #require(document.page(at: 1)?.dictionary)
        var resources: CGPDFDictionaryRef?, images: CGPDFDictionaryRef?
        #expect(CGPDFDictionaryGetDictionary(page, "Resources", &resources))
        #expect(resources.map { CGPDFDictionaryGetDictionary($0, "XObject", &images) } == true)
        var colorSpace: CGPDFObjectRef?
        CGPDFDictionaryApplyBlock(try #require(images), { _, object, _ in
            var image: CGPDFStreamRef?
            if CGPDFObjectGetValue(object, .stream, &image), let image, let dictionary = CGPDFStreamGetDictionary(image) {
                CGPDFDictionaryGetObject(dictionary, "ColorSpace", &colorSpace)
            }
            return colorSpace == nil
        }, nil)

        var array: CGPDFArrayRef?, base: CGPDFArrayRef?, profile: CGPDFStreamRef?
        guard CGPDFObjectGetValue(try #require(colorSpace), .array, &array), var array else { return nil }
        if CGPDFArrayGetArray(array, 1, &base), let base { array = base }
        guard CGPDFArrayGetStream(array, 1, &profile), let profile else { return nil }
        return try read(profile)
    }

    /// The page as the cleanup leaves it: white where the paper is.
    private func whitePaper(_ page: CIImage) -> CIImage {
        PageCleaner(context: context).render(page, analysis: .sample, look: .gray)
    }

    /// Red, green, blue and an unused byte for each point of the first page, row 0 at the top.
    private func colorPixels(ofFirstPageOf data: Data) throws -> [UInt8] {
        let page = try #require(CGPDFDocument(CGDataProvider(data: data as CFData)!)?.page(at: 1))
        let box = page.getBoxRect(.mediaBox)
        let width = Int(box.width), height = Int(box.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let bitmap = try #require(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        bitmap.interpolationQuality = .none
        bitmap.drawPDFPage(page)
        return pixels
    }

    private func pixels(ofFirstPageOf data: Data) throws -> [UInt8] {
        try pixels(ofPage: 1, of: data)
    }

    private func pixels(ofPage number: Int, of data: Data) throws -> [UInt8] {
        let page = try #require(CGPDFDocument(CGDataProvider(data: data as CFData)!)?.page(at: number))
        let box = page.getBoxRect(.mediaBox)
        let width = Int(box.width), height = Int(box.height)
        var pixels = [UInt8](repeating: 0, count: width * height)
        let bitmap = try #require(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        bitmap.drawPDFPage(page)
        return pixels
    }
}
