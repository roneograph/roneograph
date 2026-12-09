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
        ["Gulf Breeze Bakery", "418 Harbor Lane", "Pensacola, FL. 32501", "12/01/2026 07:24 PM", "Total 18.40"],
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

    @Test(arguments: [
        (["PALI EST", "AVENUE 22", "DELI", "Palm Avenue Deli", "1297 N Palm Ave", "Sarasota FL 34236", "941-536-9717", "Merch: 496411135802", "Server: Jordan", "Date: 12/01/2026", "Time: 13:39", "Mastercard", "NUMBER: XXXX-XXXX-XXXX-1209", "SUB- TOTAL: 104.00", "TIP:", "TOTAL:"], "2026-12-02", "2026-12-01"),
        (["PALM EST.", "AVENUE 2", "DELI", "Palm Avenue Deli", "1297 N Palm Ave", "Sarasota FL 34236", "941-536-9717", "Server: Jordan", "Term: PD - SERVER STATION 1", "Date: 12/01/2026", "Time: 13:26", "Table: PD-43", "Sub-Total 81.00", "Tax: 5.67", "TOTAL: 86.67"], "2026-12-02", "2026-12-01"),
        (["Drunken Poet Cafe", "1572 Main St", "Sarasota, FL 34286", "(941) 955-8404", "https://drunkenpoetcafesrq.com/", "Table 7 #17", "Server: Jade", "Check Number: 2026-12-0947/1", "Authorization", "Card Type: DEBIT MASTERCARD", "Status: APPROVED", "Card Number: 1209", "Txnid: 51796172606", "Date: 12/01/2026 07:50 PM", "Amount: 121.23", "Tip: 25.50", "Total: 146.23"], "2026-12-02", "2026-12-01"),
        (["First Match", "The Daytime Cafe", "1395 Main Street", "(941) 954-1395", "erver: Richar", "12/02/2026", "able 4/ 1:30 PM", "Guests: 4", "#30047", "Order Type: Dine In", "Coffee-Regular 3.99", "B&G with Eggs 13.79", "17.78 Subtotal", "Tax 1.25", "Total 19.03"], "2026-12-03", "2026-12-02"),
        (["WHOLE FOODS", "MARKET", "Sarasota SAR 941-316-4700", "1451 1st St", "sarasota, FL. 34236", "5709", "KIWI BERRY MANGO $8.51", "Go to: http://www.wfm.com/feedback", "ENTER FOR A CHANCE TO WIN A $250 GIFT CARD", "904 2774 12/02/2026 06:43 PM"], "2026-12-03", "2026-12-02"),
        (["Owen's Fish Camp-Downtown SRO", "516 BURNS LANE", "SARASOTA, FL 34236", "Server: Isabella C", "Check #78", "Table 43", "Guest Count: 4", "Ordered: 12/3/26 6:11 PM", "2 TROUT $91.90", "CATFISH $24.99", "Subtotal $109.2", "Tax $7. 6", "Total $116.95"], "2026-12-04", "2026-12-03"),
    ])
    func readsAnAmericanReceiptMonthFirstOnADayFirstDevice(texts: [String], scanned: String, expected: String) {
        #expect(date(texts, monthFirst: false, scanned: scanned) == expected)
    }

    @Test(arguments: [
        (["Recu 29.11.26", "HORODATEUR ACTIF", "TAXI PARISIEN", "Début : 29.11.26 20:20", "TOT COURSES EURO 56.00", "TVA 10.00%"], "2026-11-30", "2026-11-29"),
        (["TICKET CLIENT", "NOTE DE TAXI", "19/11/2026 23:56", "DEBUT: 19/11/2026 23:27", "TOT. EURO € 56.00", "DONT TVA 10.0% 5.09"], "2026-11-20", "2026-11-19"),
        (["BOUHAMZA TAXI", "N° Reçu: 1739", "Date: 23/10/2026", "Départ: 13:49", "TOTAL TTC 56.00 f", "Total TVA 10.00%"], "2026-10-24", "2026-10-23"),
        (["SERVEI TAXI", "DATA INICI: 19/11/2026", "HORA INICI: 11:17", "IMPORT TOTAL: 34.30", "* IVA INCLOS 10%"], "2026-11-20", "2026-11-19"),
        (["Boulangerie des Tilleuls", "Ticket du 05/12/2026 08:12", "Merci de votre visite et à bientôt dans notre boutique", "Total TTC 12,50 €"], "2026-12-05", "2026-12-05"),
    ])
    func readsAEuropeanReceiptDayFirstOnAMonthFirstDevice(texts: [String], scanned: String, expected: String) {
        #expect(date(texts, monthFirst: true, scanned: scanned) == expected)
    }

    @Test func readsAPageWithoutCluesInTheOrderThatDatesItShortlyBeforeTheScan() {
        let texts = ["Riverside Books", "Receipt", "Date: 12/01/2026", "Thank you for shopping with us", "Total 18.40"]
        #expect(date(texts, monthFirst: false, scanned: "2026-12-02") == "2026-12-01")
        #expect(date(texts, monthFirst: true, scanned: "2026-01-13") == "2026-01-12")
        #expect(date(texts, monthFirst: false, scanned: "2027-06-01") == "2026-01-12")
        #expect(date(texts, monthFirst: true, scanned: "2027-06-01") == "2026-12-01")
    }

    @Test func theTextOfThePageTellsTheOrderBeforeTheScanDate() {
        let texts = ["Boulangerie des Tilleuls", "Facture du 12/03/2026", "Merci de votre visite et à bientôt dans notre boutique", "Total TTC 12,50"]
        #expect(date(texts, monthFirst: true, scanned: "2026-12-04") == "2026-03-12")
    }

    @Test(arguments: [
        ["Date terme : 12/04/2041", "Épargne acquise au 31/12/2015 :"],
        ["Date de terme du contrat : 12/04/2041", "Épargne acquise au 31/12/2015 :"],
        ["Date théorique de liquidation : 12/04/2041", "Épargne acquise au 31/12/2015 :"],
        ["Maturity date: 12 April 2041", "Savings as of 31 December 2015"],
    ])
    func theEndDateOfAContractIsNotTheDateOfTheDocument(texts: [String]) {
        #expect(dates(texts) == ["2015-12-31", "2015-12-31"])
    }

    @Test func theTermDateNextToTheStartDateIsNotTheDateOfTheDocument() {
        let lines = [
            TextLine(text: "Plan Épargne Horizon", frame: CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.011)),
            TextLine(text: "Date effet :", frame: CGRect(x: 0.1, y: 0.14, width: 0.1, height: 0.011)),
            TextLine(text: "12/09/2011 Date terme : 12/04/2041", frame: CGRect(x: 0.22, y: 0.14, width: 0.3, height: 0.011)),
            TextLine(text: "ÉPARGNE ACQUISE DE VOTRE ADHÉSION AU 31/12/2015 :", frame: CGRect(x: 0.1, y: 0.35, width: 0.5, height: 0.011)),
        ]
        #expect(detector.detect(lines: lines).details.date.map(FileNamer.isoDate) == "2015-12-31")
    }

    @Test func aDateLongAfterTheScanIsNotTheDateOfTheDocument() {
        let texts = ["Plan Épargne Horizon", "12/04/2041", "Épargne acquise au 31/12/2015"]
        #expect(date(texts, monthFirst: false) == "2041-04-12")
        #expect(date(texts, monthFirst: false, scanned: "2016-02-10") == "2015-12-31")
    }

    @Test func aDateAFewDaysAfterTheScanStillDatesTheDocument() {
        #expect(date(["Date de facture : 12/02/2026", "Commande du 02/02/2026"], monthFirst: false, scanned: "2026-02-10") == "2026-02-12")
        #expect(date(["Billet", "Samedi 14 mars 2026"], monthFirst: false, scanned: "2026-01-10") == "2026-03-14")
    }

    @Test(arguments: [
        "Contrat régi par la loi n° 94-512 du 14 mai 1994 et par le Code des assurances",
        "Conformément à la loi Informatique et Libertés du 6 janvier 1998, vous disposez d'un droit d'accès",
        "En application du décret n° 2004-374 du 29 avril 2004 relatif aux contrats d'épargne",
        "Gemäß dem Gesetz vom 12.05.2004 über die Verarbeitung Ihrer Daten",
        "As required by the Consumer Credit Act of 3 May 2004",
        "Conforme a la Ley 15/1999, de 13 de diciembre de 1999, de protección de datos",
        "Ai sensi della legge n. 675 del 31 dicembre 1996 sulla tutela dei dati",
    ])
    func aDateInTheNameOfALawIsNotTheDateOfTheDocument(text: String) {
        #expect(dates(["Bulletin d'adhésion", text]) == [nil, nil])
    }

    @Test func readsTheDateOfAnOrderAfterALaw() {
        #expect(dates(["Arrêté n° 2026-118 du 12/03/2026", "Vu la loi n° 94-512 du 14 mai 1994"]) == ["2026-03-12", "2026-03-12"])
    }

    /// The date read on a device writing dates `monthFirst`, from the page scanned at 6 PM on the `scanned` day.
    private func date(_ texts: [String], monthFirst: Bool, scanned: String? = nil) -> String? {
        let lines = texts.enumerated().map { TextLine(text: $1, frame: CGRect(x: 0.1, y: 0.1 + Double($0) * 0.03, width: 0.5, height: 0.011)) }
        let scanDate = scanned.flatMap { day in
            let parts = day.split(separator: "-").compactMap { Int($0) }
            return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 18))
        }
        return DocumentDetector(monthFirst: monthFirst).detect(lines: lines, scanned: scanDate).details.date.map(FileNamer.isoDate)
    }

    /// The date read from the lines stacked from `top`, then from the same lines in reverse order.
    private func dates(_ texts: [String], top: Double = 0.1) -> [String?] {
        [texts, texts.reversed()].map { texts in
            let lines = texts.enumerated().map { TextLine(text: $1, frame: CGRect(x: 0.1, y: top + Double($0) * 0.03, width: 0.5, height: 0.011)) }
            return detector.detect(lines: lines).details.date.map(FileNamer.isoDate)
        }
    }
}
