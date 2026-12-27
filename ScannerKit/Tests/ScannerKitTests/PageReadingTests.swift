import CoreGraphics
import ScannerKit
import ScannerKitTesting
import Testing

struct PageReadingTests {
    /// A page with this share of it covered by marks and by pictures.
    private func analysis(marks: Double, picture: Double = 0) -> PageAnalysis {
        var analysis = PageAnalysis.sample
        analysis.markFraction = marks
        analysis.pictureFraction = picture
        return analysis
    }

    private func line(_ text: String, confidence: Float = 1) -> TextLine {
        TextLine(text: text, frame: CGRect(x: 0.1, y: 0.1, width: 0.4, height: 0.02), confidence: confidence)
    }

    @Test func tellsABlankPageFromAnUnreadableOneWithoutText() {
        #expect(PageReading(lines: [], analysis: analysis(marks: 0.004)) == .blank)
        #expect(PageReading(lines: [], analysis: analysis(marks: 0.09)) == .unreadable)
        #expect(PageReading(lines: [], analysis: analysis(marks: 0.9, picture: 0.8)) == .unreadable)
    }

    @Test func aScrapOfTextOnAPageFullOfMarksIsUnreadable() {
        #expect(PageReading(lines: [line("Lun Emgy 2")], analysis: analysis(marks: 0.09)) == .unreadable)
    }

    @Test func guessedLinesAndPunctuationCountForNothing() {
        let guesses = Array(repeating: line("Lumen Energy invoice", confidence: 0.3), count: 20)
        #expect(PageReading(lines: guesses, analysis: analysis(marks: 0.09)) == .unreadable)
        #expect(PageReading(lines: [line(String(repeating: ". - ", count: 40))], analysis: analysis(marks: 0.09)) == .unreadable)
    }

    @Test func aPageWithLittleOnItIsReadable() {
        #expect(PageReading(lines: [line("Annex 2")], analysis: analysis(marks: 0.004)) == .readable)
        #expect(PageReading(lines: [line("Lumen Parking"), line("Total 4.20 EUR")], analysis: analysis(marks: 0.05)) == .readable)
    }

    @Test func aLargePictureWithACaptionIsReadable() {
        #expect(PageReading(lines: [line("Lumen Energy 2026")], analysis: analysis(marks: 0.9, picture: 0.7)) == .readable)
    }

    @Test func onlyAPageKeptStaysSoOnceTurned() {
        var page = ScanPage(quad: nil, analysis: .sample)
        #expect(page.problem == nil)
        page.reading = .unreadable
        #expect(page.problem == .unreadable)
        page.rotate()
        #expect(page.reading == nil)
        page.reading = .kept
        page.rotate()
        #expect(page.reading == .kept)
        #expect(page.problem == nil)
    }
}
