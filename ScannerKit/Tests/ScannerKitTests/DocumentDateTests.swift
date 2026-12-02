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
        ["Facture n° FA-1042 · Client n° C-0198 · Date : 08/07/2026", "Période du 01/06/2026 au 30/06/2026"],
        ["Invoice no. 1042 | Customer C-0198 | Invoice date: 8 July 2026", "Billing period 1 June 2026 to 30 June 2026"],
        ["Invoice no. 1042 | Customer C-0198 | Due date: 28 July 2026", "Date: 8 July 2026"],
    ])
    func readsTheDateFieldAfterOtherFieldsOnTheSameLine(texts: [String]) {
        #expect(dates(texts) == ["2026-07-08", "2026-07-08"])
    }

    @Test(arguments: [";", "|"])
    func aClauseAfterASeparatorIsNotADateField(separator: String) {
        let texts = ["08/07/2026", "Nous vous informons de la fin de votre abonnement\(separator) le 14/09/2026 votre espace sera fermé"]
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
        ["Paris, le 8 juillet 2026", "Nous vous demandons votre accord pour modifier les statuts du fonds en date du 1er juillet 2026"],
        ["Paris, le 8 juillet 2026", "L'assemblée générale a approuvé la modification des statuts du fonds en date du 1er juillet 2026"],
        ["Leipzig, den 8. Juli 2026", "Die Satzung des Fonds wurde wie folgt geändert, die neue Fassung ist ausgestellt am 01.07.2026"],
    ])
    func anIssueDateLabelFarIntoASentenceLosesToThePlaceAndDate(texts: [String]) {
        #expect(dates(texts) == ["2026-07-08", "2026-07-08"])
    }

    @Test(arguments: [
        ["Fait à Saint-Germain-en-Laye, le mercredi 8 juillet 2026", "Objet : votre demande du 01/07/2026"],
        ["Fait à Saint-Germain-en-Laye, le mercredi 8 juillet 2026", "Commande passée le 01/07/2026"],
    ])
    func aLongPlaceAndDateCountsAsAPlaceAndDate(texts: [String]) {
        #expect(dates(texts) == ["2026-07-08", "2026-07-08"])
    }

    @Test(arguments: [
        ["8 juillet 2026", "Objet : votre réclamation du 01/07/2026"],
        ["8. Juli 2026", "Betreff: Ihre Reklamation vom 01.07.2026"],
        ["8 juillet 2026", "Objet : votre courrier en date du 01/07/2026"],
        ["8 juillet 2026", "Suite à votre demande du 01/07/2026"],
        ["8. Juli 2026", "Betreff: Antrag vom 01.07.2026"],
    ])
    func aReferenceToAnEarlierLetterLosesToTheDateInTheHeader(texts: [String]) {
        #expect(dates(texts) == ["2026-07-08", "2026-07-08"])
    }

    @Test(arguments: [
        (["Kontoauszug vom 30.06.2026", "Alter Saldo per 31.05.2026"], "2026-06-30"),
        (["Facture n° FA-1042 du 08/07/2026", "15/09/2026"], "2026-07-08"),
        (["Votre facture du 08/07/2026", "15/09/2026"], "2026-07-08"),
        (["Votre facture en date du 08/07/2026", "Période du 01/06/2026 au 30/06/2026"], "2026-07-08"),
        (["Ihre Rechnung vom 08.07.2026", "15.09.2026"], "2026-07-08"),
        (["Ihr Kontoauszug vom 30.06.2026", "Alter Saldo per 31.05.2026"], "2026-06-30"),
        (["Votre relevé de compte du 08/07/2026", "15/09/2026"], "2026-07-08"),
    ])
    func aDateAfterDuOrVomBeatsADateAloneInTheHeader(texts: [String], expected: String) {
        #expect(dates(texts) == [expected, expected])
    }

    @Test(arguments: [
        ["Du 01/01/2026 au 30/06/2026", "03/02/2026"],
        ["Période du 01/06/2026 au 30/06/2026", "03/02/2026"],
    ])
    func keepsTheDateLabelOfAPeriod(texts: [String]) {
        #expect(dates(texts) == ["2026-06-30", "2026-06-30"])
    }

    @Test(arguments: [
        ["Facture n° 4471 du 08/07/2026", "Période : 01/06/2026 au 30/06/2026"],
        ["Rechnung Nr. 4471 vom 08.07.2026", "Leistungszeitraum 01.06.2026 bis 30.06.2026"],
    ])
    func aDateAfterDuOrVomBeatsTheEndOfAPeriod(texts: [String]) {
        #expect(dates(texts, top: 0.4) == ["2026-07-08", "2026-07-08"])
    }

    @Test(arguments: [
        ["Avis de prélèvement", "Date de prélèvement : 08/07/2026"],
        ["Avis de prélèvement", "Date de prélèvement : 08/07/2026", "Échéance le 28/07/2026"],
        ["Avis de prélèvement", "Date de prélèvement : 08/07/2026", "Prochain prélèvement le 08/08/2026"],
        ["Lastschrift", "Abgebucht am 08.07.2026", "Geburtsdatum 03.11.1992"],
        ["Direct debit notice", "Debited on 8 July 2026", "Next debit date: 8 August 2026"],
        ["Avviso di addebito", "Data addebito: 08/07/2026", "Scadenza 28/07/2026"],
        ["Facture acquittée", "PAYÉ le 8 juillet 2026"],
    ])
    func keepsTheOnlyDebitDateOfAPaymentDocument(texts: [String]) {
        #expect(dates(texts) == ["2026-07-08", "2026-07-08"])
    }

    @Test(arguments: [
        ["Facture n° 4471 du 08/07/2026", "Montant prélevé le 16/07/2026"],
        ["Date de facture : 08/07/2026", "Date de prélèvement : 16/07/2026"],
        ["8 juillet 2026", "Cette somme sera prélevée le 16/07/2026"],
        ["Rechnung vom 08.07.2026", "Der Betrag wird abgebucht am 16.07.2026"],
        ["1042 du 08/07/2026 - Ets 01", "PAYE le 16 JUILLET 2026"],
    ])
    func aDebitDateNeverDisplacesTheIssueDate(texts: [String]) {
        #expect(dates(texts) == ["2026-07-08", "2026-07-08"])
    }

    @Test(arguments: [
        ["Rechnung", "Wir buchen den offenen Betrag am 16.07.2026"],
        ["Facture", "Cette somme sera prélevée le 16/07/2026"],
    ])
    func neverTakesADebitTheProseMentionsAsTheDate(texts: [String]) {
        #expect(dates(texts) == [nil, nil])
    }

    @Test(arguments: [
        ["Jeudi 8 juillet 2026", "Période : 01/06/2026 au 30/06/2026"],
        ["Mittwoch, 8. Juli 2026", "Leistungszeitraum 01.06.2026 bis 30.06.2026"],
    ])
    func aDateAfterAWeekdayBeatsTheEndOfAPeriod(texts: [String]) {
        #expect(dates(texts, top: 0.4) == ["2026-07-08", "2026-07-08"])
    }

    @Test(arguments: [
        ["Paris, le mercredi 8 juillet 2026", "Commande passée le 01/07/2026"],
        ["Madrid, a miércoles 8 de julio de 2026", "Pedido del 01/07/2026"],
    ])
    func readsThePlaceAndDateLabelBeforeAWeekday(texts: [String]) {
        #expect(dates(texts) == ["2026-07-08", "2026-07-08"])
    }

    @Test(arguments: [
        ["Date d’échéance : 28/07/2026", "Période : 01/06/2026 au 08/07/2026"],
        ["Date d'échéance : 28/07/2026", "Période : 01/06/2026 au 08/07/2026"],
        ["Date d’émission : 08/07/2026", "Date : 01/07/2026"],
    ])
    func readsLabelsWithEitherApostrophe(texts: [String]) {
        #expect(dates(texts) == ["2026-07-08", "2026-07-08"])
    }

    @Test(arguments: [
        ["Date prepared: 8 July 2026", "Visit date: 1 July 2026"],
        ["Appel de fonds en date du 08/07/2026", "Commande passée le 01/07/2026"],
    ])
    func anIssueDateLabelBeatsAnotherDateLabel(texts: [String]) {
        #expect(dates(texts) == ["2026-07-08", "2026-07-08"])
    }

    @Test(arguments: ["Bulletin n° 3 - mars 2026", "Semaine 12 - mars 2026"])
    func neverReadsANumberBeforeAMonthAsTheDay(text: String) {
        #expect(dates([text]) == [nil, nil])
    }

    @Test(arguments: [
        ["Gulf Breeze Bakery", "418 Harbor Lane", "Pensacola, FL 32501", "(850) 555-0142", "12/01/2026 07:24 PM", "Total 18.40"],
        ["Gulf Breeze Bakery", "418 Harbor Lane", "PENSACOLA FL 32501", "12/01/2026 07:24 PM", "Total 18.40"],
        ["Gulf Breeze Bakery", "Call us 850-555-0142", "12/01/2026 07:24 PM", "Total 18.40"],
    ])
    func readsAnAmericanPageMonthFirstOnADayFirstDevice(texts: [String]) {
        #expect(date(texts, monthFirst: false) == "2026-12-01")
    }

    @Test(arguments: [
        ["Boulangerie des Tilleuls", "Facture du 03/04/2026", "Merci de votre visite et à bientôt dans notre boutique", "Total TTC 12,50"],
        ["Panadería del Puerto", "Factura con fecha 03/04/2026", "Gracias por su visita, esperamos verle pronto en nuestra tienda", "Total 12,50"],
        ["Riverside Books", "Receipt 03/04/2026", "Total 12.50 €"],
        ["Riverside Books", "14 Kingsway, London WC2B 6XF", "Receipt 03/04/2026", "Total 12.50"],
    ])
    func readsAPageFromADayFirstCountryDayFirstOnAMonthFirstDevice(texts: [String]) {
        #expect(date(texts, monthFirst: true) == "2026-04-03")
    }

    @Test func aDateReadOnlyOneWayTellsHowThePageWritesTheOthers() {
        #expect(date(["Invoice date: 03/04/2026", "Due date: 04/18/2026"], monthFirst: false) == "2026-03-04")
        #expect(date(["Invoice date: 03/04/2026", "Due date: 18/04/2026"], monthFirst: true) == "2026-04-03")
        #expect(date(["Pensacola, FL 32501", "(850) 555-0142", "Invoice date: 03/04/2026", "Due date: 18/04/2026"], monthFirst: true) == "2026-04-03")
    }

    @Test(arguments: [false, true])
    func keepsTheDeviceOrderOnAnEnglishPageWithoutClues(monthFirst: Bool) {
        let texts = ["Riverside Books", "Receipt", "Date: 03/04/2026", "Thank you for shopping with us", "Total 18.40"]
        #expect(date(texts, monthFirst: monthFirst) == (monthFirst ? "2026-03-04" : "2026-04-03"))
    }

    private func date(_ texts: [String], monthFirst: Bool) -> String? {
        let lines = texts.enumerated().map { TextLine(text: $1, frame: CGRect(x: 0.1, y: 0.1 + Double($0) * 0.03, width: 0.5, height: 0.011)) }
        return DocumentDetector(monthFirst: monthFirst).detect(lines: lines).details.date.map(FileNamer.isoDate)
    }

    /// The date read from the lines stacked from `top`, then from the same lines in reverse order.
    private func dates(_ texts: [String], top: Double = 0.1) -> [String?] {
        [texts, texts.reversed()].map { texts in
            let lines = texts.enumerated().map { TextLine(text: $1, frame: CGRect(x: 0.1, y: top + Double($0) * 0.03, width: 0.5, height: 0.011)) }
            return detector.detect(lines: lines).details.date.map(FileNamer.isoDate)
        }
    }
}
