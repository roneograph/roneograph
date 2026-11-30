import CoreGraphics
import Foundation
import ScannerKit
import Testing

/// Which of competing dates is the date of the document; each case is read in both line orders, so the first line never wins a tie.
struct DocumentDateTests {
    let detector = DocumentDetector(monthFirst: false)

    @Test(arguments: [
        ["Date d’émission de la présente facture rectificative : 08/07/2026", "Période du 01/06/2026 au 30/06/2026"],
        ["Ausstellungsdatum der vorliegenden korrigierten Rechnung Nr. 4471: 08.07.2026", "Leistungszeitraum 01.06.2026 bis 30.06.2026"],
        ["Invoice date of this corrected invoice, which replaces invoice 4471: 8 July 2026", "Billing period 1 June 2026 to 30 June 2026"],
    ])
    func anIssueDateLabelCountsEvenFarIntoALongLine(texts: [String]) {
        #expect(dates(texts) == ["2026-07-08", "2026-07-08"])
    }

    @Test(arguments: [
        ["8 juillet 2026", "Merci de nous retourner ce formulaire complété et signé le 22/07/2026"],
        ["8. Juli 2026", "Wir freuen uns, Sie zu unserem Tag der offenen Tür einzuladen, am Mittwoch, den 22.07.2026"],
    ])
    func aDateFarIntoASentenceLosesToTheDateInTheHeader(texts: [String]) {
        #expect(dates(texts) == ["2026-07-08", "2026-07-08"])
    }

    @Test(arguments: [
        ["8 juillet 2026", "Objet : votre réclamation du 01/07/2026"],
        ["8. Juli 2026", "Betreff: Ihre Reklamation vom 01.07.2026"],
    ])
    func aReferenceToAnEarlierLetterLosesToTheDateInTheHeader(texts: [String]) {
        #expect(dates(texts) == ["2026-07-08", "2026-07-08"])
    }

    @Test(arguments: [
        ["Facture n° 4471 du 08/07/2026", "Période du 01/06/2026 au 30/06/2026"],
        ["Rechnung Nr. 4471 vom 08.07.2026", "Leistungszeitraum 01.06.2026 bis 30.06.2026"],
    ])
    func aDateAfterDuOrVomBeatsTheEndOfAPeriod(texts: [String]) {
        #expect(dates(texts, top: 0.4) == ["2026-07-08", "2026-07-08"])
    }

    @Test(arguments: [
        ["Jeudi 8 juillet 2026", "Période du 01/06/2026 au 30/06/2026"],
        ["Mittwoch, 8. Juli 2026", "Leistungszeitraum 01.06.2026 bis 30.06.2026"],
    ])
    func aDateAfterAWeekdayBeatsTheEndOfAPeriod(texts: [String]) {
        #expect(dates(texts, top: 0.4) == ["2026-07-08", "2026-07-08"])
    }

    /// The date read from the lines stacked from `top`, then from the same lines in reverse order.
    private func dates(_ texts: [String], top: Double = 0.1) -> [String?] {
        [texts, texts.reversed()].map { texts in
            let lines = texts.enumerated().map { TextLine(text: $1, frame: CGRect(x: 0.1, y: top + Double($0) * 0.03, width: 0.5, height: 0.011)) }
            return detector.detect(lines: lines).details.date.map(FileNamer.isoDate)
        }
    }
}
