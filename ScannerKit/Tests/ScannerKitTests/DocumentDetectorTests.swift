import CoreGraphics
import Foundation
import ScannerKit
import ScannerKitTesting
import Testing

struct DocumentDetectorTests {
    let detector = DocumentDetector(monthFirst: false)

    // MARK: Corpus

    @Test func reportsHitRatesOnTheCorpus() {
        let report = CorpusReport(documents: DocumentCorpus.documents)
        let addressed = CorpusReport(documents: DocumentCorpus.documents, owners: DocumentCorpus.owners)
        let holdout = CorpusReport(documents: DocumentCorpus.holdout)
        print("First scans:\n\(report.table)\n\(report.misses.joined(separator: "\n"))")
        print("With the names and addresses of the owners set:\n\(addressed.table)")
        print("Holdout:\n\(holdout.table)\n\(holdout.misses.joined(separator: "\n"))")
        #expect(report.misses == [
            "other-fr issuer: got Fête des voisins",
            "other-de issuer: got Speiseplan",
            "other-es issuer: got Horario de clases",
            "other-it issuer: got Gita sociale ai colli",
        ])
        #expect(addressed.misses == report.misses)
        #expect(holdout.misses.isEmpty)
    }

    @Test func givesTheCorpusDocumentsThePersonTheyAreAddressedTo() {
        let owners = DocumentCorpus.owners
        let languages = ["en", "fr", "de", "es", "it"]
        let matcher = OwnerMatcher(owners: owners, defaultOwnerID: owners[0].id)
        var found = 0
        for document in DocumentCorpus.documents + DocumentCorpus.holdout {
            guard let owner = detector.detect(lines: document.lines, owners: matcher).owner else { continue }
            found += 1
            #expect(owner.id == owners[languages.firstIndex(of: String(document.language.prefix(2))) ?? 0].id, "\(document.name)")
        }
        #expect(found >= 50)
    }

    @Test(arguments: DocumentCorpus.documents + DocumentCorpus.holdout)
    func detectsTheDocumentTypeOfEveryCorpusDocument(document: CorpusDocument) {
        let detected = DocumentDetector(monthFirst: document.monthFirst).detect(lines: document.lines, aspectRatio: document.aspectRatio)
        #expect(detected.details.documentType == document.documentType)
    }

    @Test func theCorpusCoversEveryDocumentTypeInEveryLanguage() {
        for language in ["en", "fr", "de", "es", "it"] {
            let documentTypes = Set(DocumentCorpus.documents.filter { $0.language.hasPrefix(language) }.map(\.documentType))
            #expect(documentTypes == Set(DocumentType.builtIn), "\(language)")
        }
    }

    @Test func detectionIsDeterministic() {
        for document in DocumentCorpus.documents {
            #expect(detector.detect(lines: document.lines) == detector.detect(lines: document.lines.reversed()))
        }
    }

    // MARK: Document type

    @Test(arguments: [
        ("ATTESTATION D'ASSURANCE HABITATION", DocumentType.insurance),
        ("CERTIFICATE OF MOTOR INSURANCE", .insurance),
        ("Arbeitsunfähigkeitsbescheinigung", .medical),
        ("CERTIFICATO DI ASSICURAZIONE", .insurance),
        ("FACTURA SIMPLIFICADA", .receipt),
        ("Stromrechnung", .invoice),
    ])
    func aMoreSpecificPhraseWins(title: String, documentType: DocumentType) {
        #expect(detector.detect(lines: [line(title, y: 0.2, height: 0.02), line("Lorem ipsum", y: 0.3)]).details.documentType == documentType)
    }

    @Test(arguments: ["DIPLÔME", "Diploma", "Abschlusszeugnis"])
    func aDiplomaIsACertificate(title: String) {
        #expect(detector.detect(lines: [line(title, y: 0.2, height: 0.02), line("Lorem ipsum", y: 0.3)]).details.documentType == .certificate)
    }

    @Test func takesTheMinistryAndNotTheTitleOfADiplomaAsItsIssuer() {
        let lines = [
            TextLine(text: "MINISTÈRE DE L'ENSEIGNEMENT AGRICOLE", frame: CGRect(x: 0.31, y: 0.078, width: 0.38, height: 0.028)),
            TextLine(text: "ACADÉMIE DE RENNES", frame: CGRect(x: 0.41, y: 0.11, width: 0.19, height: 0.028)),
            TextLine(text: "DIPLÔME", frame: CGRect(x: 0.42, y: 0.154, width: 0.17, height: 0.05)),
            TextLine(text: "DU BREVET DE TECHNICIEN AGRICOLE", frame: CGRect(x: 0.23, y: 0.209, width: 0.54, height: 0.056)),
            TextLine(text: "Vu le procès-verbal de l'examen du BREVET DE TECHNICIEN AGRICOLE établi par le président de jury ;", frame: CGRect(x: 0.086, y: 0.302, width: 0.66, height: 0.033)),
            TextLine(text: "Le diplôme du BREVET DE TECHNICIEN AGRICOLE", frame: CGRect(x: 0.086, y: 0.343, width: 0.34, height: 0.026)),
            TextLine(text: "est délivré au titre de la session 2026", frame: CGRect(x: 0.086, y: 0.476, width: 0.26, height: 0.022)),
            TextLine(text: "Fait à QUIMPER, le 9 juillet 2026", frame: CGRect(x: 0.086, y: 0.65, width: 0.2, height: 0.024)),
            TextLine(text: "N° 20260917364028100042", frame: CGRect(x: 0.81, y: 0.9, width: 0.14, height: 0.014)),
            TextLine(text: "REPUBLIQUE FRANCAISE", frame: CGRect(x: 0.39, y: 0.936, width: 0.23, height: 0.014)),
        ]
        let details = detector.detect(lines: lines).details
        #expect(details.documentType == .certificate)
        #expect(details.issuer == "Ministère de l'Enseignement Agricole")
        #expect(details.number == "20260917364028100042")
    }

    @Test func aCallForFundsOfABuildingIsAnInvoiceNotAQuote() {
        let lines = [
            line("Syndic de copropriété Verdier", y: 0.05, height: 0.02),
            line("Copropriété : 12 rue des Lilas", y: 0.25),
            line("DÉTAIL DES QUOTES-PARTS", y: 0.33),
            TextLine(text: "Quote part", frame: CGRect(x: 0.72, y: 0.36, width: 0.1, height: 0.016)),
            line("Provisions sur charges 3e trimestre", y: 0.4),
        ]
        #expect(detector.detect(lines: lines).details.documentType == .invoice)
    }

    @Test func aLetterLosesToADocumentTypeWithEvidence() {
        let letter = [
            line("Objet : votre consommation", y: 0.3),
            line("Madame,", y: 0.35),
            line("Veuillez agréer, Madame, nos salutations distinguées.", y: 0.45),
        ]
        #expect(detector.detect(lines: letter).details.documentType == .letter)
        let invoice = letter + [line("FACTURE", y: 0.2, height: 0.02), line("Total TTC", y: 0.4)]
        #expect(detector.detect(lines: invoice).details.documentType == .invoice)
    }

    @Test func aTitleWordInASentenceIsNotATitle() {
        let lines = [line("Veuillez trouver ci-joint votre facture du mois de mars et une copie de votre contrat.", y: 0.3)]
        #expect(detector.detect(lines: lines).details.documentType == .other)
        #expect(detector.detect(lines: lines).parts.type == nil)
    }

    @Test func theEndOfAWrappedSentenceIsNotATitle() {
        let lines = [
            line("Objet : votre consommation", y: 0.25),
            line("Madame,", y: 0.3),
            line("Nous avons relevé votre compteur le 3 mars et ajusté votre consommation selon les", y: 0.4),
            line("conditions de votre contrat de fourniture.", y: 0.413),
            line("Veuillez agréer, Madame, nos salutations distinguées.", y: 0.5),
        ]
        #expect(detector.detect(lines: lines).details.documentType == .letter)
    }

    @Test func theNameOverAnAddressIsNotTheTypeOfTheDocument() {
        let lines = [
            line("Northwind Mutual", y: 0.04, height: 0.03),
            TextLine(text: "ASSURANCE SANTÉ DE LYON", frame: CGRect(x: 0.5, y: 0.12, width: 0.2, height: 0.012)),
            TextLine(text: "69003 LYON CEDEX 03", frame: CGRect(x: 0.5, y: 0.133, width: 0.15, height: 0.011)),
            line("Lorem ipsum", y: 0.5),
        ]
        let detected = detector.detect(lines: lines)
        #expect(detected.details.documentType == .insurance)
        #expect(detected.parts.type == nil)
    }

    @Test func theAnnualStatementOfARetirementContractIsInsurance() {
        let lines = [
            line("ORVALIS", y: 0.05, height: 0.03),
            line("Orvalis Retraite Plus", y: 0.11),
            line("Adhésion N° : 48120573", y: 0.13),
            line("Date effet : 12/04/2015", y: 0.145),
            line("ÉPARGNE ATTEINTE DE VOTRE ADHÉSION AU 31/12/2025 :", y: 0.34),
            line("Compte-tenu des opérations intervenues dans l'exercice", y: 0.356),
            line("Supports Unités de Compte", y: 0.42),
            line("Valeur de la part", y: 0.42),
            line("Nombre de parts", y: 0.42),
            line("Epargne atteinte", y: 0.42),
            line("Fonds Horizon Durable 118,42 € 63,2104 7 485,43 €", y: 0.445),
        ]
        #expect(detector.detect(lines: lines).details.documentType == .insurance)
    }

    @Test func theLetterSendingTheAnnualStatementOfARetirementContractIsInsurance() {
        let lines = [
            line("ORVALIS", y: 0.05, height: 0.03),
            line("Références", y: 0.14),
            line("Votre Contrat :", y: 0.158),
            line("Orvalis Retraite Plus", y: 0.173),
            line("Adhésion N° : 48120573", y: 0.189),
            line("Lyon, le 8 avril 2026", y: 0.35),
            line("Situation annuelle de votre adhésion", y: 0.38),
            line("Madame,", y: 0.41),
            line("Je vous prie de trouver ci-joint la valorisation de votre adhésion Orvalis Retraite Plus arrêtée au", y: 0.43),
            line("31 décembre 2025, ainsi que le récapitulatif des mouvements effectués au cours de l'année.", y: 0.443),
            line("Je vous prie d'agréer, Madame, l'expression de mes sentiments distingués.", y: 0.6),
        ]
        #expect(detector.detect(lines: lines).details.documentType == .insurance)
    }

    @Test(arguments: [
        ["Table 4", "2 couverts", "Serveur : Inès", "TOTAL TTC 42,00", "TVA 10% 3,82", "Merci et à bientôt"],
        ["Table 4", "Server: Dana", "2 covers", "Subtotal 38.00", "VAT 20% 7.60", "Thank you for dining with us"],
        ["Tisch 4", "Es bediente Sie: Jonas", "MwSt 19% 6,71", "Trinkgeld nicht enthalten"],
        ["Mesa 4", "Comensales: 2", "Le atendió: Lucía", "IVA 10% 3,82", "Propina no incluida"],
        ["Tavolo 4", "Coperti 2", "Cameriere: Marco", "IVA 10% 3,82", "Servizio incluso"],
    ])
    func aRestaurantBillIsAReceiptDespiteItsTaxes(texts: [String]) {
        let lines = texts.enumerated().map { line($1, y: 0.1 + Double($0) * 0.05) }
        #expect(detector.detect(lines: lines).details.documentType == .receipt)
    }

    @Test(arguments: [
        ["Folio No. 5521", "Room No. 214", "Arrival date 03/09/2026", "Departure date 03/11/2026", "Room charge 149.00", "City tax 6.00"],
        ["Chambre n° 214", "Date d'arrivée : 09/03/2026", "Date de départ : 11/03/2026", "Nuitées : 2", "Taxe de séjour 3,30"],
        ["Zimmer Nr. 214", "Anreise 09.03.2026", "Abreise 11.03.2026", "2 Übernachtungen", "Kurtaxe 4,00"],
        ["Habitación n.º 214", "Fecha de llegada: 09/03/2026", "Fecha de salida: 11/03/2026", "Alojamiento 2 noches", "Tasa turística 4,40"],
        ["Camera n. 214", "Data di arrivo: 09/03/2026", "Data di partenza: 11/03/2026", "2 pernottamenti", "Tassa di soggiorno 6,00"],
    ])
    func aHotelBillIsAnInvoice(texts: [String]) {
        let lines = texts.enumerated().map { line($1, y: 0.1 + Double($0) * 0.05) }
        #expect(detector.detect(lines: lines).details.documentType == .invoice)
    }

    @Test func narrowPagesLeanTowardsReceipts() {
        let lines = [line("PAIN DE CAMPAGNE 3,20", y: 0.1), line("CB SANS CONTACT 3,20", y: 0.2)]
        #expect(detector.detect(lines: lines).details.documentType == .other)
        #expect(detector.detect(lines: lines, aspectRatio: 0.7).details.documentType == .other)
        #expect(detector.detect(lines: lines, aspectRatio: 0.6).details.documentType == .receipt)
        #expect(detector.detect(lines: lines, aspectRatio: 0.35).details.documentType == .receipt)
        let card = [line("CB 3,20", y: 0.1)]
        #expect(detector.detect(lines: card, aspectRatio: 0.6).details.documentType == .other)
        #expect(detector.detect(lines: card, aspectRatio: 0.35).details.documentType == .receipt)
    }

    // MARK: Issuer

    @Test func neverTakesTheNameOfAnOwnerAsTheIssuer() {
        let lines = [line("Jordan Ellery", y: 0.04, height: 0.03), line("Northwind Analytics", y: 0.1, height: 0.012), line("Lorem ipsum", y: 0.5)]
        #expect(detector.detect(lines: lines).details.issuer == "Jordan Ellery")
        let owner = Owner(name: "Jordan Ellery", kind: .person)
        let detected = detector.detect(lines: lines, owners: OwnerMatcher(owners: [owner], defaultOwnerID: owner.id))
        #expect(detected.details.issuer == "Northwind Analytics")
        #expect(detected.owner == RecognizedOwner(id: owner.id, clue: .name))
    }

    @Test func neverTakesTheAddressOfAnOwnerAsTheIssuer() {
        let lines = [line("Glycines Résidence", y: 0.04, height: 0.03), line("Lumen Énergie", y: 0.1, height: 0.012), line("Lorem ipsum", y: 0.5)]
        #expect(detector.detect(lines: lines).details.issuer == "Glycines Résidence")
        var owner = Owner(name: "Camille Rouvière", kind: .person)
        owner.addresses = ["Glycines Résidence"]
        let holding = Owner(name: "Fernwood Holding")
        let detected = detector.detect(lines: lines, owners: OwnerMatcher(owners: [holding, owner], defaultOwnerID: holding.id))
        #expect(detected.details.issuer == "Lumen Énergie")
        #expect(detected.owner == RecognizedOwner(id: owner.id, clue: .address))
    }

    @Test func leavesTheRowsOfAReceiptOutOfTheIssuers() {
        let lines = [
            line("MAISON PERLIER", y: 0.03, height: 0.018),
            line("Pain aux noix", y: 0.12),
            TextLine(text: "4,10", frame: CGRect(x: 0.75, y: 0.12, width: 0.1, height: 0.011)),
            line("TOTAL", y: 0.21, height: 0.018),
            TextLine(text: "4,10 €", frame: CGRect(x: 0.7, y: 0.21, width: 0.15, height: 0.018)),
            line("Merci de votre visite", y: 0.34),
        ]
        #expect(detector.detect(lines: lines, aspectRatio: 0.36).details.issuer == "Maison Perlier")
        #expect(detector.detect(lines: Array(lines.dropFirst()), aspectRatio: 0.36).details.issuer == nil)
    }

    @Test func leavesTheLabelsOfATaxiMeterOutOfTheIssuers() {
        let left: [(String, Double, Double)] = [
            ("Recu", 0.03, 0.15), ("HORODATEUR ACTIF", 0.06, 0.53), ("Stationnement N°:", 0.08, 0.56), ("40871", 0.095, 0.18),
            ("Hor. N° :", 0.11, 0.24), ("TAXI N°:", 0.13, 0.27), ("IMMAT:", 0.15, 0.22), ("TAXI PARISIEN", 0.18, 0.45),
            ("Client:", 0.22, 0.2), ("Départ:", 0.24, 0.2), ("Arrivée:", 0.26, 0.2), ("Durée:", 0.28, 0.2),
        ]
        let right: [(String, Double, Double)] = [("14.03.26", 0.03, 0.29), ("140871", 0.105, 0.21), ("40871", 0.13, 0.18), ("FX-305-KD", 0.15, 0.32)]
        let lines = left.map { TextLine(text: $0, frame: CGRect(x: 0.09, y: $1, width: $2, height: 0.018)) }
            + right.map { TextLine(text: $0, frame: CGRect(x: 0.92 - $2, y: $1, width: $2, height: 0.018)) }
        #expect(detector.detect(lines: lines, aspectRatio: 0.4).details.issuer == "Taxi Parisien")
    }

    @Test func leavesTheAmountAndPlaceLabelsOfATaxiReceiptOutOfTheIssuers() {
        #expect(detector.detect(lines: cardTaxiReceipt, aspectRatio: 0.5).details.issuer == nil)
        #expect(detector.detect(lines: meterTaxiReceipt, aspectRatio: 0.5).details.issuer == "Kerdal Taxi")
    }

    private var cardTaxiReceipt: [TextLine] {
        let rows: [(String, Double, Double, Double, Float)] = [
            ("Dara Kem", 0.36, 0.068, 0.25, 0.5), ("18 Av des Tilleuls", 0.065, 0.083, 0.48, 1), ("Torcy-Village 77200", 0.05, 0.102, 0.6, 1),
            ("France", 0.05, 0.12, 0.17, 1), ("N° du reçu :", 0.05, 0.138, 0.33, 1), ("Date:", 0.05, 0.158, 0.14, 1),
            ("KQ7TRB52-3071", 0.56, 0.141, 0.36, 0.5), ("03/11/2026 17:42 CET", 0.37, 0.16, 0.54, 1), ("1x", 0.056, 0.196, 0.056, 0.5),
            ("Montant", 0.17, 0.195, 0.22, 1), ("personnalisé", 0.185, 0.215, 0.33, 1), ("38,50 € A", 0.67, 0.196, 0.25, 1),
            ("Sous-total", 0.05, 0.251, 0.28, 1), ("38,50 €", 0.73, 0.253, 0.19, 1), ("Total", 0.05, 0.289, 0.15, 1), ("38,50 €", 0.73, 0.289, 0.2, 1),
            ("Carte", 0.05, 0.33, 0.14, 1), ("38,50 €", 0.72, 0.328, 0.21, 1),
        ]
        return rows.map { TextLine(text: $0, frame: CGRect(x: $1, y: $2, width: $3, height: 0.017), confidence: $4) }
    }

    private var meterTaxiReceipt: [TextLine] {
        let left = ["N° Stat.:", "N° Immat.:", "N° Reçu:", "Date:", "Départ: 13:49", "Distance:", "Lieu départ:", "Lieu arrivée"]
        let right = ["30815", "GH-472-TS", "1652", "17/09/2026", "Arrivée: 14:12", "8,4 km", "Melun", "Vaux-le-Pénil"]
        return [TextLine(text: "KERDAL TAXI", frame: CGRect(x: 0.1, y: 0.03, width: 0.4, height: 0.02), confidence: 0.5)]
            + left.enumerated().map { TextLine(text: $1, frame: CGRect(x: 0.08, y: 0.1 + Double($0) * 0.02, width: 0.3, height: 0.015)) }
            + right.enumerated().map { TextLine(text: $1, frame: CGRect(x: 0.6, y: 0.1 + Double($0) * 0.02, width: 0.25, height: 0.015)) }
            + [
                TextLine(text: "Total TTC", frame: CGRect(x: 0.08, y: 0.3, width: 0.25, height: 0.015)),
                TextLine(text: "24,60 €", frame: CGRect(x: 0.7, y: 0.3, width: 0.15, height: 0.015)),
            ]
    }

    @Test func readsAParisTaxiMeterReceiptAsAReceipt() {
        #expect(detector.detect(lines: parisTaxiMeterReceipt, aspectRatio: 0.35).details.documentType == .receipt)
    }

    @Test func takesTheNameOfATaxiReadUncertainlyOverItsMeterReceipt() {
        #expect(detector.detect(lines: parisTaxiMeterReceipt, aspectRatio: 0.35).details.issuer == "Vorelle Taxis")
    }

    @Test func leavesALabelCutIntoWordsOnItsRowOutOfTheIssuers() {
        let labels = parisTaxiMeterReceipt.filter { !["VORELLE TAXIS", "MELUN"].contains($0.text) }
        #expect(detector.detect(lines: labels, aspectRatio: 0.35).details.issuer == nil)
    }

    /// A Paris taxi meter receipt in a monospaced font, its labels cut into words by wide spacing.
    private var parisTaxiMeterReceipt: [TextLine] {
        let rows: [(String, Double, Double, Double, Float)] = [
            ("VORELLE TAXIS", 0.33, 0.082, 0.33, 0.5), ("N° Stat.:", 0.09, 0.133, 0.27, 0.5), ("N° Immat", 0.09, 0.152, 0.24, 0.5),
            ("Commune", 0.09, 0.17, 0.2, 1), ("de", 0.33, 0.169, 0.06, 1), ("rattachement:", 0.415, 0.174, 0.38, 1), ("4127", 0.77, 0.129, 0.13, 1),
            ("KT-402-RV", 0.62, 0.154, 0.27, 0.5), ("MELUN", 0.416, 0.188, 0.15, 1), ("Date:", 0.087, 0.221, 0.15, 1),
            ("Départ: 08:05", 0.087, 0.238, 0.36, 1), ("02/10/2026", 0.59, 0.224, 0.3, 1), ("Arrivée: 08:31", 0.5, 0.235, 0.39, 1),
            ("Distance:", 0.087, 0.257, 0.26, 1), ("9.4", 0.68, 0.254, 0.12, 1), ("Lieu départ:", 0.088, 0.27, 0.35, 1),
            ("Lieu arrivée:", 0.083, 0.322, 0.38, 1), ("Tarif(s) appliqué(s)", 0.083, 0.391, 0.58, 0.5), ("Prise en", 0.083, 0.409, 0.24, 1),
            ("charge", 0.316, 0.41, 0.2, 1), ("3.00 €", 0.7, 0.406, 0.18, 1), ("TOTAL TTC", 0.07, 0.49, 0.28, 1), ("21.60 €", 0.65, 0.49, 0.22, 1),
            ("Total TVA 10.00%", 0.08, 0.523, 0.47, 0.5), ("1.96 €", 0.68, 0.525, 0.19, 1), ("Total HT", 0.075, 0.543, 0.24, 1),
            ("19.64 €", 0.66, 0.541, 0.21, 1), ("Adresse de réclamation:", 0.062, 0.677, 0.68, 1), ("14 rue des Glycines", 0.15, 0.762, 0.59, 1),
            ("77999 Melun", 0.15, 0.781, 0.4, 1), ("Nom client:", 0.054, 0.815, 0.33, 1), ("Exemplaire client", 0.2, 0.968, 0.5, 1),
        ]
        return rows.map { TextLine(text: $0, frame: CGRect(x: $1, y: $2, width: $3, height: $2 < 0.1 ? 0.022 : 0.017), confidence: $4) }
    }

    @Test(arguments: ["Tavolo 4", "Table 12", "Mesa 3"])
    func neverTakesALabelWithItsNumberAsTheIssuer(text: String) {
        let lines = [line(text, y: 0.12), line("Lorem ipsum", y: 0.5), line("Dolor sit amet", y: 0.52)]
        #expect(detector.detect(lines: lines, aspectRatio: 0.36).details.issuer == nil)
    }

    @Test func leavesTrademarkSignsOutOfTheIssuer() {
        #expect(detector.detect(lines: [line("Northwind® Suites", y: 0.04, height: 0.03), line("Lorem ipsum", y: 0.5)]).details.issuer == "Northwind Suites")
        #expect(detector.detect(lines: [line("Lumen ™ Énergie©", y: 0.04, height: 0.03), line("Lorem ipsum", y: 0.5)]).details.issuer == "Lumen Énergie")
        let footer = [line("Lorem ipsum", y: 0.5), line("Northwind® Suites ™ SAS au capital de 10 000 €", y: 0.95, height: 0.008)]
        #expect(detector.detect(lines: footer).parts.issuer == "Northwind Suites")
    }

    @Test func prefersANameWithALegalForm() {
        let lines = [line("Bright Ideas", y: 0.04, height: 0.018), line("LUMEN ÉNERGIE SAS", y: 0.08), line("Lorem ipsum", y: 0.5)]
        #expect(detector.detect(lines: lines).details.issuer == "Lumen Énergie")
    }

    @Test func capitalizesNamesWrittenInOneCase() {
        #expect(detector.detect(lines: [line("northfield power", y: 0.04, height: 0.03)]).details.issuer == "Northfield Power")
        #expect(detector.detect(lines: [line("CAISSE DES ÉCOLES DE LYON", y: 0.04, height: 0.03)]).details.issuer == "Caisse des Écoles de Lyon")
    }

    @Test(arguments: [
        ("Dr Pauline MARCHAL", "Dr Pauline Marchal"),
        ("Docteur MARCHAL PAULINE", "Docteur Marchal Pauline"),
        ("DR PAULINE MARCHAL", "Dr Pauline Marchal"),
        ("Maître Jean-Luc DE-SAINT-ROCH", "Maître Jean-Luc De-Saint-Roch"),
        ("Camille de LA FONTAINERIE", "Camille de La Fontainerie"),
        ("Banque Verdier SNCF", "Banque Verdier SNCF"),
        ("Atelier Verdier de BTP Services", "Atelier Verdier de BTP Services"),
    ])
    func calmsDownTheSurnameOfAPerson(text: String, issuer: String) {
        #expect(detector.detect(lines: [line(text, y: 0.04, height: 0.03), line("Lorem ipsum", y: 0.5)]).details.issuer == issuer)
    }

    @Test func readsANameWrappedOnSeveralLinesAsOne() {
        let lines = [
            line("Cabinet", y: 0.08, height: 0.02),
            line("d'Orthodontie", y: 0.101, height: 0.025),
            line("de la Butte", y: 0.127, height: 0.02),
            line("Lorem ipsum", y: 0.5),
        ]
        #expect(detector.detect(lines: lines).details.issuer == "Cabinet d'Orthodontie de la Butte")
    }

    @Test func readsACenteredNameWrappedOnSeveralLinesAsOne() {
        let lines = [
            TextLine(text: "Maison", frame: CGRect(x: 0.2, y: 0.05, width: 0.2, height: 0.02)),
            TextLine(text: "d'Horlogerie", frame: CGRect(x: 0.15, y: 0.071, width: 0.3, height: 0.02)),
            TextLine(text: "de Vence", frame: CGRect(x: 0.22, y: 0.092, width: 0.16, height: 0.02)),
            line("Lorem ipsum", y: 0.5),
        ]
        #expect(detector.detect(lines: lines).details.issuer == "Maison d'Horlogerie de Vence")
    }

    @Test func readsANameInCapitalsWrappedBeforeItsConnectorAsOne() {
        let lines = [
            TextLine(text: "BOULANGERIE", frame: CGRect(x: 0.45, y: 0.05, width: 0.11, height: 0.012)),
            TextLine(text: "DES ALOUETTES", frame: CGRect(x: 0.44, y: 0.066, width: 0.13, height: 0.012)),
            TextLine(text: "3 place du Marché", frame: CGRect(x: 0.42, y: 0.087, width: 0.16, height: 0.012)),
            line("Lorem ipsum", y: 0.2, height: 0.009),
            line("Dolor sit amet", y: 0.22, height: 0.009),
            line("Consectetur", y: 0.24, height: 0.009),
        ]
        #expect(detector.detect(lines: lines).details.issuer == "Boulangerie des Alouettes")
    }

    @Test func takesALogoReadUncertainlyWhenTheWebDomainConfirmsIt() {
        let lines = [
            TextLine(text: "VeRDaLiS", frame: CGRect(x: 0.08, y: 0.03, width: 0.2, height: 0.03), confidence: 0.5),
            TextLine(text: "Urgent", frame: CGRect(x: 0.75, y: 0.1, width: 0.12, height: 0.02)),
            line("Lorem ipsum", y: 0.5),
            line("www.verdalis.fr", y: 0.95),
        ]
        #expect(detector.detect(lines: lines).details.issuer == "Verdalis")
        #expect(detector.detect(lines: Array(lines.dropLast())).details.issuer != "Verdalis")
    }

    /// A shop's receipt whose lines at the top are set in the middle, one under the other.
    private func shopReceipt(_ header: [(text: String, height: Double, confidence: Float)], footer: String = "Merci de votre visite") -> [TextLine] {
        var y = 0.03
        let top = header.map { row in
            defer { y += row.height + 0.008 }
            return TextLine(text: row.text, frame: CGRect(x: 0.3, y: y, width: 0.4, height: row.height), confidence: row.confidence)
        }
        return top + [
            TextLine(text: "TOTAL TTC", frame: CGRect(x: 0.1, y: 0.5, width: 0.2, height: 0.018)),
            TextLine(text: "42,50 €", frame: CGRect(x: 0.7, y: 0.5, width: 0.2, height: 0.018)),
            TextLine(text: "TVA 10%", frame: CGRect(x: 0.1, y: 0.55, width: 0.2, height: 0.018)),
            TextLine(text: "3,86 €", frame: CGRect(x: 0.7, y: 0.55, width: 0.2, height: 0.018)),
            TextLine(text: footer, frame: CGRect(x: 0.2, y: 0.8, width: 0.5, height: 0.018)),
        ]
    }

    @Test func takesAShopReadUncertainlyRightOverItsStreetOnAReceipt() {
        let lines = shopReceipt([("KERDALIS", 0.022, 0.5), ("27 RUE DES GLYCINES", 0.02, 1), ("75999 PARIS", 0.02, 1)])
        #expect(detector.detect(lines: lines, aspectRatio: 0.35).details.issuer == "Kerdalis")
    }

    @Test func takesALogoReadUncertainlyWhenItsNameIsPrintedAgain() {
        let header: [(text: String, height: Double, confidence: Float)] = [("ORVANE par Tilio Brask", 0.018, 0.5), ("ORVANE", 0.06, 0.5), ("PAR", 0.018, 1), ("TILIO", 0.018, 0.5), ("BRASK", 0.018, 0.5), ("Tél 01 99 00 12 34", 0.018, 1)]
        #expect(detector.detect(lines: shopReceipt(header, footer: "Par ORVANE 2 EQUIPE"), aspectRatio: 0.5).details.issuer == "Orvane")
        #expect(detector.detect(lines: shopReceipt([("ORVANE", 0.06, 0.5), ("Tél 01 99 00 12 34", 0.018, 1)]), aspectRatio: 0.5).details.issuer == nil)
    }

    @Test(arguments: ["PAR", "By", "From"])
    func neverTakesTheWordBeforeANameAsTheIssuer(word: String) {
        #expect(detector.detect(lines: shopReceipt([(word, 0.03, 1), ("Tél 01 99 00 12 34", 0.018, 1)]), aspectRatio: 0.5).details.issuer == nil)
    }

    @Test(arguments: ["22 RUE DE KERDALIS", "contact.kerdalis@gmail.com"])
    func aNameInAnAddressDoesNotConfirmALogoReadUncertainly(other: String) {
        let lines = [
            TextLine(text: "KERDALIS", frame: CGRect(x: 0.1, y: 0.05, width: 0.2, height: 0.02), confidence: 0.5),
            line("Lorem ipsum", y: 0.5),
            line(other, y: 0.7),
        ]
        #expect(detector.detect(lines: lines).details.issuer == nil)
    }

    @Test(arguments: [
        ("tartelettes", CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.02), "tartelettes", CGRect(x: 0.1, y: 0.5, width: 0.2, height: 0.02)),
        ("Mile C", CGRect(x: 0.1, y: 0.2, width: 0.05, height: 0.01), "Mile D", CGRect(x: 0.65, y: 0.202, width: 0.05, height: 0.01)),
        ("/LOIRE", CGRect(x: 0.45, y: 0.25, width: 0.1, height: 0.018), "Fait à MELVILLE / LOIRE", CGRect(x: 0.1, y: 0.76, width: 0.25, height: 0.018)),
        ("SARL KERDALIS", CGRect(x: 0.49, y: 0.22, width: 0.1, height: 0.012), "SARL KERDALIS", CGRect(x: 0.05, y: 0.78, width: 0.1, height: 0.012)),
    ])
    func aWordFoundAgainIsNotAlwaysAnIssuer(text: String, frame: CGRect, other: String, otherFrame: CGRect) {
        let lines = [
            TextLine(text: text, frame: frame, confidence: 0.5),
            TextLine(text: other, frame: otherFrame, confidence: 0.5),
            line("lorem ipsum dolor sit amet", y: 0.6, height: 0.012),
        ]
        #expect(detector.detect(lines: lines).details.issuer == nil)
    }

    @Test func leavesTheReaderReadUncertainlyOverAStreetOutOfTheIssuersOfALetter() {
        let lines = [
            TextLine(text: "SCI KERDALIS", frame: CGRect(x: 0.1, y: 0.15, width: 0.2, height: 0.012), confidence: 0.5),
            TextLine(text: "27 RUE DES GLYCINES", frame: CGRect(x: 0.1, y: 0.165, width: 0.3, height: 0.012)),
            line("Madame, Monsieur,", y: 0.4),
        ]
        #expect(detector.detect(lines: lines).details.issuer == nil)
    }

    @Test func takesALogoWhoseLongWordIsInTheWebDomain() {
        let lines = [
            line("Bertrand de", y: 0.04, height: 0.012),
            TextLine(text: "LA FONTAINERIE", frame: CGRect(x: 0.1, y: 0.053, width: 0.3, height: 0.022), confidence: 0.5),
            line("GESTION DE PATRIMOINE", y: 0.08, height: 0.02),
            line("Lorem ipsum", y: 0.5),
            line("www.cabinet-delafontainerie.fr", y: 0.95),
        ]
        #expect(detector.detect(lines: lines).details.issuer == "Bertrand de La Fontainerie")
    }

    @Test func aDomainSharingOneWordDoesNotConfirmALogoReadUncertainly() {
        let lines = [
            line("CHAMBRE DES MÉTIERS", y: 0.04, height: 0.012),
            TextLine(text: "_ DE LA METROPOLE E", frame: CGRect(x: 0.1, y: 0.06, width: 0.2, height: 0.02), confidence: 0.5),
            line("Lorem ipsum", y: 0.5),
            line("contact@artisans-metropole.fr", y: 0.95),
        ]
        #expect(detector.detect(lines: lines).details.issuer == "Chambre des Métiers")
    }

    @Test func leavesOutTheLoneLettersOfALogo() {
        let lines = [
            TextLine(text: "Q Verdalis Énergie", frame: CGRect(x: 0.08, y: 0.03, width: 0.3, height: 0.03), confidence: 0.5),
            line("Lorem ipsum", y: 0.5),
            line("www.verdalis-energie.fr", y: 0.95),
        ]
        #expect(detector.detect(lines: lines).details.issuer == "Verdalis Énergie")
    }

    @Test func aShortenedIssuerNeverEndsWithDeOrOf() {
        #expect(detector.detect(lines: [line("Caisse Primaire d'Assurance Maladie de Lyon", y: 0.04, height: 0.03)]).details.issuer == "Caisse Primaire d'Assurance Maladie")
        #expect(detector.detect(lines: [line("Northfield County Water Board of Supply", y: 0.04, height: 0.03)]).details.issuer == "Northfield County Water Board")
    }

    @Test func dropsAPeriodEndingTheIssuerButNotAnAbbreviation() {
        #expect(detector.detect(lines: [line("Caisse des Retraites.", y: 0.04, height: 0.03)]).details.issuer == "Caisse des Retraites")
        #expect(detector.detect(lines: [line("Garage Leroy et Cie.", y: 0.04, height: 0.03)]).details.issuer == "Garage Leroy et Cie.")
    }

    @Test func takesANameStartingWithAnArticle() {
        let lines = [line("l'Atelier Verdier", y: 0.04, height: 0.03), line("Lorem ipsum", y: 0.5)]
        #expect(detector.detect(lines: lines).details.issuer == "l'Atelier Verdier")
    }

    @Test func readsANameSetOnTwoLargeLinesAsOne() {
        let lines = [
            line("Atelier", y: 0.04, height: 0.024),
            line("Brunel", y: 0.063, height: 0.026),
            line("Agir pour chacun", y: 0.09, height: 0.011),
            line("Lorem ipsum", y: 0.5),
            line("Dolor sit amet", y: 0.52),
        ]
        #expect(detector.detect(lines: lines).details.issuer == "Atelier Brunel")
    }

    @Test func readsALogoCutWithAHyphenAsOneName() {
        let lines = [
            TextLine(text: "KRAFTWERKE-", frame: CGRect(x: 0.7, y: 0.02, width: 0.2, height: 0.02)),
            TextLine(text: "lindau", frame: CGRect(x: 0.72, y: 0.042, width: 0.18, height: 0.028)),
            line("Lorem ipsum", y: 0.5),
        ]
        #expect(detector.detect(lines: lines).details.issuer == "Kraftwerke Lindau")
    }

    @Test func readsALogoOnTwoLinesAsOneNameWhenOnlyOneIsLarge() {
        let lines = [
            TextLine(text: "KRAFTWERKE", frame: CGRect(x: 0.6, y: 0.06, width: 0.15, height: 0.015)),
            TextLine(text: "LINDAU", frame: CGRect(x: 0.6, y: 0.077, width: 0.12, height: 0.018)),
        ] + (0..<6).map { line("Lorem ipsum", y: 0.5 + Double($0) * 0.02) }
        #expect(detector.detect(lines: lines).details.issuer == "Kraftwerke Lindau")
    }

    @Test(arguments: [("JUNIPFR", 0.03), ("JUNIPER", 0.02)])
    func takesThePrintedNameUnderThePiecesOfItsLogo(topPiece: String, nameHeight: Double) {
        let lines = [
            TextLine(text: topPiece, frame: CGRect(x: 0.37, y: 0.01, width: 0.27, height: 0.035)),
            TextLine(text: "EST", frame: CGRect(x: 0.2, y: 0.064, width: 0.08, height: 0.012)),
            TextLine(text: "AVENUE 19", frame: CGRect(x: 0.32, y: 0.05, width: 0.46, height: 0.036)),
            TextLine(text: "BAKERY", frame: CGRect(x: 0.37, y: 0.087, width: 0.26, height: 0.036)),
            TextLine(text: "Juniper Avenue Bakery", frame: CGRect(x: 0.2, y: 0.139, width: 0.6, height: nameHeight)),
            TextLine(text: "482 W Juniper Ave", frame: CGRect(x: 0.32, y: 0.17, width: 0.33, height: 0.018)),
            TextLine(text: "Lakeview OR 97630", frame: CGRect(x: 0.3, y: 0.19, width: 0.37, height: 0.018)),
            TextLine(text: "555-014-7700", frame: CGRect(x: 0.36, y: 0.21, width: 0.26, height: 0.016)),
        ] + (0..<8).map { line("Lorem ipsum \($0)", y: 0.3 + Double($0) * 0.02, height: 0.016) }
        #expect(detector.detect(lines: lines).details.issuer == "Juniper Avenue Bakery")
    }

    @Test func keepsALargeNameApartFromASmallerLineUnderIt() {
        let lines = [line("Northwind Power", y: 0.04, height: 0.03), line("Energy Services", y: 0.071, height: 0.016), line("Lorem ipsum", y: 0.5), line("Dolor sit amet", y: 0.52)]
        #expect(detector.detect(lines: lines).details.issuer == "Northwind Power")
    }

    @Test func takesAKnownIssuerOnTheRightAndNeverAStateEmblem() {
        let lines = [
            line("RÉPUBLIQUE", y: 0.05, height: 0.02),
            line("FRANÇAISE", y: 0.071, height: 0.02),
            line("Liberté", y: 0.092, height: 0.011),
            line("Égalité", y: 0.104, height: 0.011),
            TextLine(text: "FINANCES PUBLIQUES", frame: CGRect(x: 0.78, y: 0.07, width: 0.16, height: 0.013)),
            line("Lorem ipsum", y: 0.5),
            line("Dolor sit amet", y: 0.52),
        ]
        #expect(detector.detect(lines: lines).details.issuer == "Finances Publiques")
    }

    @Test func neverTakesTheTitlesUnderADoctorAsTheIssuer() {
        let lines = [
            line("Docteur Camille Arnaud", y: 0.18, height: 0.015),
            line("Ancien Chef de clinique des Hôpitaux", y: 0.196, height: 0.015),
            line("Ancien Interne des Hôpitaux de Lyon", y: 0.212, height: 0.017),
            line("RPPS 10000000001", y: 0.235, height: 0.011),
            line("Lorem ipsum", y: 0.5),
            line("Dolor sit amet", y: 0.52),
        ]
        #expect(detector.detect(lines: lines).details.issuer == "Docteur Camille Arnaud")
    }

    @Test func aSecondDoctorIsNotATitleOfTheFirst() {
        let lines = [
            line("Dr Pauline Marchal", y: 0.07, height: 0.012),
            line("Docteur Camille Arnaud", y: 0.083, height: 0.014),
            line("RPPS 10000000001", y: 0.1, height: 0.011),
            line("Lorem ipsum", y: 0.5),
            line("Dolor sit amet", y: 0.52),
        ]
        #expect(detector.detect(lines: lines).details.issuer == "Docteur Camille Arnaud")
    }

    @Test func neverTakesALineStartingWithDeAsTheIssuer() {
        let lines = [line("Cabinet", y: 0.08, height: 0.02), line("de la Butte", y: 0.2, height: 0.03), line("Lorem ipsum", y: 0.5)]
        #expect(detector.detect(lines: lines).details.issuer == "Cabinet")
    }

    @Test(arguments: ["Bonjour Camille ARNAUD,", "MERCI DE VOTRE VISITE", "À l'attention de Madame Camille Arnaud", "Mister Jordan Ellery"])
    func neverTakesAGreetingOrTheReaderAsTheIssuer(text: String) {
        let lines = [line(text, y: 0.1, height: 0.02), line("Lorem ipsum", y: 0.5)]
        #expect(detector.detect(lines: lines).details.issuer == nil)
    }

    @Test(arguments: [("Bonjour Camille ARNAUD,", 0.025), ("Merci et à bientôt", 0.011)])
    func neverTakesAGreetingEndingWithACommaOrSetInTheTextAsTheIssuer(text: String, height: Double) {
        let lines = [line(text, y: 0.1, height: height), line("Lorem ipsum", y: 0.5), line("Dolor sit amet", y: 0.52)]
        #expect(detector.detect(lines: lines).details.issuer == nil)
    }

    @Test func takesAShopNamedWithAGreetingSetInLargeLetters() {
        let lines = [
            line("CIAO LUMEN", y: 0.03, height: 0.025),
            line("Coperti 2", y: 0.2),
            line("Espresso", y: 0.25),
            TextLine(text: "2,10", frame: CGRect(x: 0.75, y: 0.25, width: 0.1, height: 0.011)),
            line("Lorem ipsum", y: 0.5),
        ]
        #expect(detector.detect(lines: lines, aspectRatio: 0.36).details.issuer == "Ciao Lumen")
    }

    @Test(arguments: ["MERCI POUR V0TRE ACHAT", "DANKE FÜR DEN BESUCH", "MERCI"])
    func neverTakesALargeThanksSentenceOverTheShopName(text: String) {
        let lines = [line("Café Lumen", y: 0.03, height: 0.015), line(text, y: 0.08, height: 0.025), line("Lorem ipsum", y: 0.5), line("Dolor sit amet", y: 0.52)]
        #expect(detector.detect(lines: lines, aspectRatio: 0.36).details.issuer == "Café Lumen")
    }

    @Test func neverTakesALargeThanksUnderTheAmountsOfAReceiptOverTheShopName() {
        let lines = [
            line("Café Lumen", y: 0.03, height: 0.015),
            line("Espresso", y: 0.1),
            TextLine(text: "2,10", frame: CGRect(x: 0.75, y: 0.1, width: 0.1, height: 0.011)),
            line("TOTAL", y: 0.15),
            TextLine(text: "2,10 €", frame: CGRect(x: 0.7, y: 0.15, width: 0.15, height: 0.011)),
            line("GRAZIE MILLE", y: 0.22, height: 0.025),
            line("Lorem ipsum", y: 0.5),
        ]
        #expect(detector.detect(lines: lines, aspectRatio: 0.36).details.issuer == "Café Lumen")
    }

    @Test(arguments: ["Your Account Summary", "Pour nous contacter", "Votre conseiller", "Ihre Ansprechpartnerin"])
    func neverTakesALineAddressingTheReaderAsTheIssuer(text: String) {
        let lines = [line(text, y: 0.05, height: 0.025), line("Corvane Analytics", y: 0.1), line("Lorem ipsum", y: 0.5)]
        #expect(detector.detect(lines: lines).details.issuer == "Corvane Analytics")
    }

    @Test func takesANameWithNotreDame() {
        #expect(detector.detect(lines: [line("Clinique Notre Dame", y: 0.05, height: 0.025), line("Lorem ipsum", y: 0.5)]).details.issuer == "Clinique Notre Dame")
    }

    @Test(arguments: ["FRANCE", "Assurances", "Avocats à la Cour", "Banque et Assurances", "Banque & Assurances"])
    func neverTakesAGenericWordOrACountryAloneAsTheIssuer(text: String) {
        let lines = [line(text, y: 0.05, height: 0.025), line("Corvane Analytics", y: 0.1), line("Lorem ipsum", y: 0.5)]
        #expect(detector.detect(lines: lines).details.issuer == "Corvane Analytics")
    }

    @Test(arguments: ["Banque de France", "Assurances Verdier", "Brasserie Lumen"])
    func takesAGenericWordWithAName(text: String) {
        let lines = [line(text, y: 0.05, height: 0.025), line("Corvane Analytics", y: 0.1), line("Lorem ipsum", y: 0.5)]
        #expect(detector.detect(lines: lines).details.issuer == text)
    }

    @Test(arguments: ["Compagnie Générale", "Hôtel Europa", "La Banque Suisse"])
    func takesGenericWordsSetSideBySideAsAName(text: String) {
        let lines = [line(text, y: 0.05, height: 0.025), line("Corvane Analytics", y: 0.1), line("Lorem ipsum", y: 0.5)]
        #expect(detector.detect(lines: lines).details.issuer == text)
    }

    @Test func prefersANameOfGenericWordsOverTheBranchUnderIt() {
        let lines = [line("COMPAGNIE GÉNÉRALE", y: 0.04, height: 0.025), line("Agence Lyon Bellecour", y: 0.07), line("Lorem ipsum", y: 0.5)]
        #expect(detector.detect(lines: lines).details.issuer == "Compagnie Générale")
        let footer = [line("Lorem ipsum", y: 0.5), line("Compagnie Générale SA au capital de 10 000 € · SIRET 123 456 789 00012", y: 0.94, height: 0.008)]
        #expect(detector.detect(lines: footer).details.issuer == "Compagnie Générale")
    }

    @Test func neverFallsBackOnAGenericLegalName() {
        let lines = [line("Lorem ipsum", y: 0.5), line("Société SA au capital de 10 000 € · SIRET 123 456 789 00012", y: 0.94, height: 0.008)]
        #expect(detector.detect(lines: lines).details.issuer == nil)
    }

    @Test(arguments: [
        "Patient Report", "Exemplaire adhérent", "Suivi de compte", "N° de ligne", "Départ / Arrivée", "Date", "Note d'information", "Montant",
        "Montant personnalisé", "Sous-total", "Amount", "Betrag", "Importe", "Lieu arrivée", "Lieu de départ", "Téléphone", "Telephone", "Phone",
        "Tél.", "Telefon",
    ])
    func neverTakesAHeadingOrALabelAsTheIssuer(text: String) {
        let lines = [line(text, y: 0.05, height: 0.025), line("Corvane Analytics", y: 0.1), line("Lorem ipsum", y: 0.5)]
        #expect(detector.detect(lines: lines).details.issuer == "Corvane Analytics")
    }

    @Test func takesANameWithAWordOfHeadingsInside() {
        let lines = [line("Corvane Price Solicitors", y: 0.05, height: 0.025), line("Northwind Analytics", y: 0.1), line("Lorem ipsum", y: 0.5)]
        #expect(detector.detect(lines: lines).details.issuer == "Corvane Price Solicitors")
    }

    @Test(arguments: ["Page & Fils SARL", "Page & Fils"])
    func takesACompanyNameStartingWithAWordOfHeadings(text: String) {
        let lines = [
            line("Northwind Suites", y: 0.02, height: 0.03),
            line(text, y: 0.06, height: 0.02),
            line("Lorem ipsum", y: 0.5),
            line("Page & Fils SARL au capital de 10 000 €", y: 0.95, height: 0.008),
        ]
        #expect(detector.detect(lines: lines).details.issuer == "Page & Fils")
    }

    @Test func neverTakesTheNamesUnderARecipientPrefixAsTheIssuer() {
        let lines = [
            line("Herrn und Frau", y: 0.2, height: 0.016),
            line("Dr. Jordan Ellery", y: 0.217, height: 0.018),
            line("Dr. Camille Ellery", y: 0.236, height: 0.018),
            line("Lindenweg 4", y: 0.255, height: 0.016),
            line("Lorem ipsum", y: 0.5),
        ]
        #expect(detector.detect(lines: lines).details.issuer == nil)
    }

    @Test(arguments: ["Monsieur", "M. et Mme", "Mr & Mrs"])
    func neverTakesTheNameUnderARecipientPrefixLineAsTheIssuer(prefix: String) {
        let lines = [line(prefix, y: 0.2, height: 0.016), line("Jordan Ellery", y: 0.217, height: 0.018), line("Lorem ipsum", y: 0.5)]
        #expect(detector.detect(lines: lines).details.issuer == nil)
    }

    @Test(arguments: ["E", "M", "A", "Y"])
    func takesTheNameUnderTheLetterOfALogo(letter: String) {
        let lines = [
            TextLine(text: letter, frame: CGRect(x: 0.1, y: 0.03, width: 0.03, height: 0.03)),
            line("Estrela Lumen", y: 0.065, height: 0.015),
            line("Lorem ipsum", y: 0.5),
            line("Dolor sit amet", y: 0.52),
        ]
        #expect(detector.detect(lines: lines).details.issuer == "Estrela Lumen")
    }

    @Test func neverTakesTheNameOfTheCustomerOrOfTheHandlerAsTheIssuer() {
        let lines = [
            line("Bill to", y: 0.16, height: 0.013),
            line("Jordan Ellery", y: 0.175, height: 0.013),
            TextLine(text: "Suivi par :", frame: CGRect(x: 0.1, y: 0.25, width: 0.1, height: 0.012)),
            TextLine(text: "CAMILLE ARNAUD", frame: CGRect(x: 0.25, y: 0.25, width: 0.15, height: 0.012)),
            line("Lorem ipsum", y: 0.5),
        ]
        #expect(detector.detect(lines: lines).details.issuer == nil)
    }

    @Test func neverTakesTheLegalNameOrTheIdentifiersOfTheCustomerAsTheIssuer() {
        let lines = [
            line("Invoice", y: 0.1, height: 0.016),
            line("Bill to", y: 0.16, height: 0.013),
            line("Brindlemoor Labs LLC", y: 0.175, height: 0.013),
            line("VAT Reg No. GB 987 6543 21", y: 0.19, height: 0.013),
            line("Lorem ipsum", y: 0.5),
            line("Quayside Gallery Ltd · Company No. 01234567", y: 0.94, height: 0.008),
        ]
        let detected = detector.detect(lines: lines)
        #expect(detected.details.issuer == "Quayside Gallery")
        #expect(detected.issuerEvidence == ["CRN01234567"])
    }

    @Test func neverTakesALineWithoutANameAsTheIssuer() {
        let lines = [line("(Bitte bei Rückfragen angeben)", y: 0.04, height: 0.03), line("Lorem ipsum", y: 0.5)]
        let detected = detector.detect(lines: lines)
        #expect(detected.details.issuer == nil)
        #expect(detected.issuerKeys.isEmpty)
    }

    @Test func neverTakesTheEndOfAWrappedSentenceAsTheIssuer() {
        let lines = [
            line("Objet : Relevé de vos consommations", y: 0.25, height: 0.012),
            line("d'électricité.", y: 0.265, height: 0.01),
            line("Madame,", y: 0.3),
        ]
        #expect(detector.detect(lines: lines).details.issuer == nil)
    }

    @Test func prefersTheNameOfTheWebDomain() {
        let lines = [line("Atelier Nord", y: 0.04), line("Maison Ferlac", y: 0.06), line("Lorem ipsum", y: 0.5), line("www.maison-ferlac.fr · contact@gmail.com", y: 0.95)]
        let detected = detector.detect(lines: lines)
        #expect(detected.details.issuer == "Maison Ferlac")
        #expect(detected.issuerKeys == ["maison-ferlac.fr", "maison ferlac"])
    }

    @Test func leavesOtherDomainsOutOfTheKeysNextToTheIssuersOwn() {
        let lines = [
            line("Trattoria Ombrina", y: 0.04, height: 0.02),
            line("www.trattoria-ombrina.fr", y: 0.07),
            line("Lorem ipsum", y: 0.5),
            line("SIRET 123 456 789 00012", y: 0.9),
            line("Caisse Tillmark · TILLMARKPOS.COM", y: 0.95),
        ]
        let detected = detector.detect(lines: lines)
        #expect(detected.details.issuer == "Trattoria Ombrina")
        #expect(detected.issuerEvidence == ["trattoria-ombrina.fr", "123456789"])
    }

    @Test func keepsADomainOfTheFooterThatIsNotTheIssuersWhenItIsTheOnlyOne() {
        let lines = [line("Atelier Nord", y: 0.04, height: 0.02), line("Lorem ipsum", y: 0.5), line("Une marque du groupe Ferlac · www.groupe-ferlac.fr", y: 0.95)]
        let detected = detector.detect(lines: lines)
        #expect(detected.details.issuer == "Atelier Nord")
        #expect(detected.issuerEvidence == ["groupe-ferlac.fr"])
    }

    @Test func leavesThePaymentTerminalsDomainOutOfTheKeysAndTheIssuers() {
        let lines = [
            line("Boulangerie Verlaine", y: 0.04, height: 0.02),
            line("12 rue des Glycines 75099 Paris", y: 0.07),
            line("Total 8,40", y: 0.5),
            line("Zettle", y: 0.85, height: 0.02),
            line("Payé avec Zettle · Visitez hi.zettle.com", y: 0.9),
        ]
        let detected = detector.detect(lines: lines)
        #expect(detected.details.issuer == "Boulangerie Verlaine")
        #expect(detected.issuerEvidence.isEmpty)
    }

    @Test func keepsTheSecondLevelOfADomain() {
        let lines = [line("Harbour Tea", y: 0.04, height: 0.02), line("Lorem ipsum", y: 0.5), line("www.shop.harbourtea.co.uk · orders@harbourtea.co.uk", y: 0.95)]
        #expect(detector.detect(lines: lines).issuerKeys == ["harbourtea.co.uk", "harbour tea"])
    }

    @Test func ignoresMailProviders() {
        let lines = ["jo@gmail.com", "info@orange.fr", "a.b@web.de", "x@hotmail.co.uk", "y@yahoo.it", "z@icloud.com", "w@free.fr", "v@laposte.net", "u@gmx.de", "t@outlook.es"]
            .enumerated().map { line($1, y: 0.05 + Double($0) * 0.02) }
        #expect(detector.detect(lines: lines).issuerEvidence.isEmpty)
    }

    @Test func leavesTheReadersEmailFilledInAFormOutOfTheKeysAndTheIssuers() {
        let lines = [
            line("PELVOUX ASSURANCES", y: 0.04, height: 0.03),
            line("Nom : DOE  Prénom : JANE", y: 0.22),
            TextLine(text: "e-mail :", frame: CGRect(x: 0.32, y: 0.275, width: 0.04, height: 0.008)),
            TextLine(text: "jane.doe@acme-consulting.com", frame: CGRect(x: 0.38, y: 0.27, width: 0.22, height: 0.011)),
            line("Société : Acme Consulting", y: 0.29),
            line("Lorem ipsum", y: 0.5),
        ]
        let detected = detector.detect(lines: lines)
        #expect(detected.details.issuer == "Pelvoux Assurances")
        #expect(detected.issuerEvidence.isEmpty)
    }

    @Test(arguments: ["Votre adresse e-mail : jane.doe@acme-consulting.com", "Mon e-mail: jane.doe@acme-consulting.com", "Your email address: jane.doe@acme-consulting.com"])
    func leavesTheReadersOwnEmailOutOfTheKeys(text: String) {
        let lines = [line("PELVOUX ASSURANCES", y: 0.04, height: 0.03), line(text, y: 0.2), line("Lorem ipsum", y: 0.5)]
        #expect(detector.detect(lines: lines).issuerEvidence.isEmpty)
    }

    @Test func leavesTheEmailUnderTheOwnersNameOutOfTheKeys() {
        let lines = [
            line("PELVOUX ASSURANCES", y: 0.04, height: 0.03),
            line("Jane Doe", y: 0.2),
            line("jane.doe@acme-consulting.com", y: 0.212),
            line("Lorem ipsum", y: 0.5),
        ]
        #expect(detector.detect(lines: lines).issuerEvidence == ["acme-consulting.com"])
        let owner = Owner(name: "Jane Doe", kind: .person)
        #expect(detector.detect(lines: lines, owners: OwnerMatcher(owners: [owner], defaultOwnerID: owner.id)).issuerEvidence.isEmpty)
    }

    @Test func keepsTheIssuersEmailAfterItsLabel() {
        let lines = [line("PELVOUX ASSURANCES", y: 0.04, height: 0.03), line("Tél. : 01 23 45 67 89 · Courriel : contact@pelvoux-assurances.fr", y: 0.08), line("Lorem ipsum", y: 0.5)]
        #expect(detector.detect(lines: lines).issuerEvidence == ["pelvoux-assurances.fr"])
    }

    @Test(arguments: [
        ("SIRET 123 456 789 00012", ["123456789"]),
        ("RCS Lyon 123 456 789", ["123456789"]),
        ("N° TVA intracommunautaire : FR 12 123 456 789", ["FR12123456789", "123456789"]),
        ("USt-IdNr. DE123456789 · Amtsgericht Leipzig HRB 12345", ["DE123456789", "HRB12345"]),
        ("VAT Reg No. GB 123 4567 89 · Company No. 01234567", ["GB123456789", "CRN01234567"]),
        ("C.F. e P.IVA 01234567890", ["IT01234567890"]),
        ("CIF: B12345678", ["ESB12345678"]),
        ("IBAN FR76 0000 0000 0000 0000 0000 000", []),
    ])
    func readsCompanyIdentifiers(text: String, identifiers: [String]) {
        #expect(detector.detect(lines: [line(text, y: 0.95)]).issuerEvidence == identifiers)
    }

    @Test func listsDomainsThenIdentifiersThenTheName() {
        let lines = [
            line("VOLTARIA ÉNERGIE", y: 0.04, height: 0.03),
            line("FACTURE", y: 0.2, height: 0.02),
            line("Voltaria Énergie SAS · SIRET 123 456 789 00012 · TVA FR12 123456789 · www.voltaria-energie.fr", y: 0.95, height: 0.008),
        ]
        let detected = detector.detect(lines: lines)
        #expect(detected.details.issuer == "Voltaria Énergie")
        #expect(detected.issuerKeys == ["voltaria-energie.fr", "123456789", "FR12123456789", "voltaria energie"])
        #expect(detected.issuerEvidence == ["voltaria-energie.fr", "123456789", "FR12123456789"])
    }

    @Test(arguments: [
        "Brightwater Broadband Ltd · Registered in England and Wales No. 01234567",
        "Brightwater Broadband, Société Anonyme au capital de 10 000 euros - Entreprise régie par le Code des assurances",
        "Brightwater Broadband, société par actions simplifiée au capital de 10 000 €",
        "Brightwater Broadband Aktiengesellschaft, Sitz Hamburg",
    ])
    func usesTheNameBeforeALegalFormWithoutAHeader(footer: String) {
        let lines = [
            line("Mr Jordan Ellery", y: 0.15),
            line("Your bill", y: 0.25, height: 0.02),
            line("Lorem ipsum", y: 0.5),
            line(footer, y: 0.94, height: 0.008),
        ]
        #expect(detector.detect(lines: lines).details.issuer == "Brightwater Broadband")
    }

    @Test func takesTheNameSharedByTheCompaniesOfAGroup() {
        let lines = [
            line("Lorem ipsum", y: 0.5),
            line("Brightwater Iard, SA au capital de 10 000 euros - Entreprise régie par le Code des assurances", y: 0.93, height: 0.008),
            line("Brightwater Vie, SA au capital de 20 000 euros - Entreprise régie par le Code des assurances", y: 0.94, height: 0.008),
        ]
        #expect(detector.detect(lines: lines).details.issuer == "Brightwater")
    }

    @Test func takesAHeaderNameTheLegalNameStartsWith() {
        let lines = [
            line("BRIGHTWATER", y: 0.08),
            line("Lorem ipsum", y: 0.5),
            line("Brightwater Vie, SA au capital de 20 000 euros - Entreprise régie par le Code des assurances", y: 0.94, height: 0.008),
        ]
        #expect(detector.detect(lines: lines).details.issuer == "Brightwater")
    }

    @Test func neverTakesTheProductUnderTheReferencesToQuoteAsTheIssuer() {
        let lines = [
            TextLine(text: "- Références à rappeler -", frame: CGRect(x: 0.7, y: 0.235, width: 0.2, height: 0.011)),
            line("Ornella Retraite Individuelle", y: 0.248),
            line("Adhérent : Monsieur Jordan Ellery", y: 0.262),
            line("Lorem ipsum", y: 0.5),
        ]
        #expect(detector.detect(lines: lines).details.issuer == nil)
    }

    @Test func takesTheLogoBesideTheReferencesAsTheIssuer() {
        let lines = [
            TextLine(text: "Vos références client", frame: CGRect(x: 0.7, y: 0.03, width: 0.2, height: 0.01)),
            TextLine(text: "Client n° : 1208663", frame: CGRect(x: 0.7, y: 0.043, width: 0.2, height: 0.01)),
            line("NORTHWIND", y: 0.038, height: 0.02),
            line("Lorem ipsum", y: 0.5),
        ]
        #expect(detector.detect(lines: lines).details.issuer == "Northwind")
    }

    @Test func neverTakesTheProductOverItsContractNumberAsTheIssuer() {
        let lines = [
            line("Ornella Retraite Individuelle", y: 0.12),
            line("Contrat n° 58260413", y: 0.133),
            line("Lorem ipsum", y: 0.5),
        ]
        #expect(detector.detect(lines: lines).details.issuer == nil)
    }

    @Test func repairsALogoMisreadWithTheNameOfTheGroupInTheFooter() {
        let lines = [
            line("BRIGHTWATE", y: 0.05, height: 0.025),
            line("d'assurances", y: 0.076, height: 0.025),
            line("Lorem ipsum", y: 0.5),
            line("Brightwater Iard, SA au capital de 10 000 euros", y: 0.93, height: 0.008),
            line("Brightwater Vie, SA au capital de 20 000 euros", y: 0.94, height: 0.008),
        ]
        #expect(detector.detect(lines: lines).details.issuer == "Brightwater")
    }

    @Test func keepsTheLogoOverALegalNameReadOnce() {
        let lines = [line("BRIGHTWATER", y: 0.05, height: 0.025), line("Lorem ipsum", y: 0.5), line("Brightwatel Vie, SA au capital de 20 000 euros", y: 0.94, height: 0.008)]
        #expect(detector.detect(lines: lines).details.issuer == "Brightwater")
    }

    @Test(arguments: ["SAS, société par actions simplifiée au capital de 10 000 €", "nwater Vie, Société Anonyme au capital de 10 000 euros"])
    func neverTakesALegalFormOrAnInsuranceLineAsTheName(legalMention: String) {
        let lines = [line("BRIGHTWATER", y: 0.08), line("Lorem ipsum", y: 0.5), line(legalMention, y: 0.94, height: 0.008)]
        #expect(detector.detect(lines: lines).details.issuer == "Brightwater")
    }

    @Test func keepsAnAmpersandInTheNameBeforeALegalForm() {
        let lines = [line("Lorem ipsum", y: 0.5), line("Martin & Fils SARL au capital de 10 000 € · SIRET 123 456 789 00012", y: 0.94, height: 0.008)]
        #expect(detector.detect(lines: lines).details.issuer == "Martin & Fils")
    }

    @Test func prefersANameWithEvidenceOverAPlainHeaderLine() {
        let lines = [
            line("Service clients", y: 0.04),
            line("Lorem ipsum", y: 0.5),
            line("Brightwater Broadband Ltd · Company No. 01234567", y: 0.94, height: 0.008),
        ]
        #expect(detector.detect(lines: lines).details.issuer == "Brightwater Broadband")
    }

    @Test func prefersTheNameUnderAnIssuerLabelOverTheLogoOfAForm() {
        let lines = [
            line("FORMCO", y: 0.03, height: 0.022),
            TextLine(text: "CERTIFICATE OF LIABILITY INSURANCE", frame: CGRect(x: 0.26, y: 0.036, width: 0.45, height: 0.018)),
            TextLine(text: "PRODUCER", frame: CGRect(x: 0.034, y: 0.156, width: 0.06, height: 0.007)),
            TextLine(text: "Corvane Insurance Agency", frame: CGRect(x: 0.039, y: 0.17, width: 0.21, height: 0.015)),
        ] + (0..<6).map { line("Lorem ipsum", y: 0.5 + Double($0) * 0.02) }
        #expect(detector.detect(lines: lines).details.issuer == "Corvane Insurance Agency")
    }

    @Test func prefersTheNameRightOfAnIssuerLabelOverTheLogoOfAForm() {
        let lines = [
            line("FORMCO", y: 0.03, height: 0.022),
            TextLine(text: "CERTIFICATE OF LIABILITY INSURANCE", frame: CGRect(x: 0.26, y: 0.036, width: 0.45, height: 0.018)),
            TextLine(text: "Issued by", frame: CGRect(x: 0.034, y: 0.17, width: 0.08, height: 0.011)),
            TextLine(text: "Corvane Insurance Agency", frame: CGRect(x: 0.2, y: 0.17, width: 0.21, height: 0.015)),
        ] + (0..<6).map { line("Lorem ipsum", y: 0.5 + Double($0) * 0.02) }
        #expect(detector.detect(lines: lines).details.issuer == "Corvane Insurance Agency")
    }

    @Test func breaksTiesWithOrganizationNames() {
        let header = [line("Jordan Ellery", y: 0.04), line("Corvane Analytics", y: 0.05)]
        #expect(detector.detect(lines: header + [line("Lorem ipsum", y: 0.5)]).details.issuer == "Jordan Ellery")
        #expect(detector.detect(lines: header + [line("Thank you for choosing Corvane Analytics.", y: 0.5)]).details.issuer == "Corvane Analytics")
    }

    // MARK: Parts

    @Test func keepsTheTypeIssuerAndNumberAsPrinted() {
        let lines = [
            line("Facture n° 2026FA0004711", y: 0.03, height: 0.012),
            line("OFFICE DU TOURISME DES", y: 0.12, height: 0.016),
            line("3, QUAI DES TILLEULS", y: 0.15, height: 0.008),
            line("Jeanne MARTIN", y: 0.2, height: 0.013),
            line("Lyon, le 6 octobre 2026,", y: 0.3, height: 0.013),
        ]
        let detected = detector.detect(lines: lines)
        #expect(detected.parts == SuggestedParts(type: "Facture", issuer: "Office du Tourisme", number: "2026FA0004711"))
        #expect(iso(detected.details.date) == "2026-10-06")
    }

    @Test func usesAHeadingAsTheTypeWithoutTheIssuer() {
        let lines = [line("RECEPISSE DE DECLARATION DE TRAVAUX", y: 0.2, height: 0.015), line("Adresse : 12 R DES LILAS", y: 0.25, height: 0.012)]
        #expect(detector.detect(lines: lines).parts == SuggestedParts(type: "Recepisse de declaration de travaux"))
    }

    @Test func ignoresUncertainTextRecipientsAndLabels() {
        let lines = [
            TextLine(text: "ORIZON MOBILIT", frame: CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.03), confidence: 0.3),
            TextLine(text: "Jeanne MARTIN", frame: CGRect(x: 0.6, y: 0.15, width: 0.3, height: 0.02)),
            line("Forme juridique : Société", y: 0.2, height: 0.02),
            line("Invoice 1234", y: 0.25, height: 0.01),
        ]
        #expect(detector.detect(lines: lines).parts == SuggestedParts(type: "Invoice", number: "1234"))
    }

    @Test(arguments: [("Lumen Energy", "Lumen Energy"), ("CAISSE D'ÉPARGNE", "Caisse d'Épargne"), ("L'ORÉAL FRANCE", "L'Oréal France"), ("BANCA DELL’ADRIATICO", "Banca dell’Adriatico")])
    func keepsElidedArticlesSmallInAnIssuerInCapitals(text: String, issuer: String) {
        let parts = detector.detect(lines: [line(text, y: 0.05, height: 0.03), line("12 rue des Lilas, 75011 Paris", y: 0.09, height: 0.01)]).parts
        #expect(parts.type == nil)
        #expect(parts.issuer == issuer)
    }

    @Test func keepsElidedArticlesSmallInAHeading() {
        let lines = [line("FACTURE D'ÉLECTRICITÉ", y: 0.2, height: 0.015), line("Adresse : 12 R DES LILAS", y: 0.25, height: 0.012)]
        #expect(detector.detect(lines: lines).parts.type == "Facture d'électricité")
    }

    // MARK: Date

    @Test(arguments: [
        ["Valable jusqu'au 30/04/2026", "Date d'échéance : 28/03/2026", "Période du 01/02/2026 au 28/02/2026", "Née le 12/06/1991", "Date de facture : 14/03/2026"],
        ["Due date: 28 March 2026", "Valid until 30 April 2026", "Date of birth: 04/11/1998", "Billing period 1 February 2026 to 28 February 2026", "Invoice date: 14 March 2026"],
        ["Zahlbar bis 28.03.2026", "Geburtsdatum 03.11.1992", "Leistungszeitraum 01.02.2026 bis 28.02.2026", "Rechnungsdatum 14.03.2026"],
        ["Vencimiento: 28/03/2026", "Fecha de nacimiento: 22/07/1993", "Periodo del 01/02/2026 al 28/02/2026", "Fecha de emisión: 14/03/2026"],
        ["Scadenza 28/03/2026", "Nata il 05/05/1990", "Periodo dal 01/02/2026 al 28/02/2026", "Data di emissione 14/03/2026"],
    ])
    func prefersTheIssueDateOverOtherDates(texts: [String]) {
        for texts in [texts, texts.reversed()] {
            let lines = texts.enumerated().map { line($1, y: 0.1 + Double($0) * 0.03) }
            #expect(iso(detector.detect(lines: lines).details.date) == "2026-03-14")
        }
    }

    @Test(arguments: ["2026-03-14", "14 mars 2026", "14. März 2026", "14 de marzo de 2026", "14 marzo 2026", "March 14th, 2026", "14 Mar. 2026", "14.03.26", "14/03/26", "Lyon, le 14 mars 2026", "Leipzig, den 14.03.2026"])
    func readsDates(text: String) {
        #expect(iso(detector.detect(lines: [line(text, y: 0.5)]).details.date) == "2026-03-14")
    }

    @Test func readsOrdinalDays() {
        #expect(iso(detector.detect(lines: [line("1er janvier 2027", y: 0.5)]).details.date) == "2027-01-01")
    }

    @Test func readsAmbiguousDatesMonthFirstWhenAsked() {
        let lines = [line("03/04/2026", y: 0.5)]
        #expect(iso(detector.detect(lines: lines).details.date) == "2026-04-03")
        #expect(iso(DocumentDetector(monthFirst: true).detect(lines: lines).details.date) == "2026-03-04")
    }

    @Test(arguments: ["２０２６-０３-１４", "١٤/٠٣/٢٠٢٦", "१४ March २०२६", "March १४, २०२६"])
    func ignoresDatesWrittenWithNonASCIIDigits(text: String) {
        #expect(detector.detect(lines: [line(text, y: 0.5)]).details.date == nil)
    }

    @Test(arguments: ["Pacific/Kiritimati", "Pacific/Auckland", "Europe/Paris", "Pacific/Pago_Pago"])
    func readsAPrintedDateAsThatDayInTheUserTimeZone(identifier: String) {
        let timeZone = TimeZone(identifier: identifier)!
        let date = DocumentDetector(monthFirst: false, timeZone: timeZone).detect(lines: [line("Invoice date: 12 November 2026", y: 0.2)]).details.date
        #expect(date?.formatted(Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day()) == "2026-11-12")
    }

    @Test func leavesTheDateEmptyWhenOnlyDueOrBirthDatesArePrinted() {
        let lines = [line("Date de naissance : 12/06/1991", y: 0.1), line("À payer avant le 28/03/2026", y: 0.2)]
        #expect(detector.detect(lines: lines).details.date == nil)
    }

    @Test func prefersTheDateOfTheLetterOverThePostmark() {
        let lines = [line("102345 100 Déposé le 17.03.26", y: 0.14), line("Le 14/03/2026", y: 0.31), line("Madame,", y: 0.35)]
        #expect(iso(detector.detect(lines: lines).details.date) == "2026-03-14")
    }

    @Test(arguments: [
        ["Facture n° 4471 du 08/07/2026", "Montant prélevé le 16/07/2026"],
        ["Appel de fonds du 08/07/2026", "À verser au plus tard le: 28/07/2026"],
        ["8 July 2026", "Next scheduled reading date: 5 August 2026"],
        ["Contrat signé le 08/07/2026", "Prend effet le 01/09/2026"],
        ["Version 5.17.16", "Jeudi 8 juillet 2026"],
        ["Ticket 2026-02-1-183", "08-07-2026 21:02:42"],
        ["Jeudi 8 juillet 2026", "Merci de virer les fonds pour le mercredi 22 juillet 2026 au plus tard sur le compte"],
    ])
    func prefersTheIssueDateOverDebitDueAndOtherDates(texts: [String]) {
        for texts in [texts, texts.reversed()] {
            let lines = texts.enumerated().map { line($1, y: 0.4 + Double($0) * 0.03) }
            #expect(iso(detector.detect(lines: lines).details.date) == "2026-07-08")
        }
    }

    @Test(arguments: ["08/07/2026, 21:33", "08-JUL-2026 10:30", "08- JUL-2026"])
    func readsMoreDateForms(text: String) {
        #expect(iso(detector.detect(lines: [line(text, y: 0.5)]).details.date) == "2026-07-08")
    }

    @Test func readsDottedDatesDayFirstEvenMonthFirst() {
        #expect(DocumentDetector(monthFirst: true).detect(lines: [line("5.17.16", y: 0.5)]).details.date == nil)
        #expect(iso(DocumentDetector(monthFirst: true).detect(lines: [line("08.07.2026", y: 0.5)]).details.date) == "2026-07-08")
    }

    @Test func theFirstRowOfATableOfDatesIsNotTheDateOfTheDocument() {
        let lines = [
            line("Relevé du 01/06/2026 au 30/06/2026", y: 0.2),
            TextLine(text: "Date", frame: CGRect(x: 0.08, y: 0.38, width: 0.05, height: 0.012)),
            TextLine(text: "01/06/2026", frame: CGRect(x: 0.08, y: 0.4, width: 0.08, height: 0.012)),
            TextLine(text: "03/06/2026", frame: CGRect(x: 0.08, y: 0.42, width: 0.08, height: 0.012)),
        ]
        #expect(iso(detector.detect(lines: lines).details.date) == "2026-06-30")
    }

    @Test func readsTheDateUnderADateColumnHeader() {
        let lines = [
            TextLine(text: "Date", frame: CGRect(x: 0.1, y: 0.27, width: 0.05, height: 0.012)),
            TextLine(text: "A-1042", frame: CGRect(x: 0.02, y: 0.29, width: 0.06, height: 0.012)),
            TextLine(text: "08/07/2026", frame: CGRect(x: 0.09, y: 0.29, width: 0.08, height: 0.012)),
            line("Le 22/07/2026, facture finale pour un montant de 1 162,80 €", y: 0.8),
        ]
        #expect(iso(detector.detect(lines: lines).details.date) == "2026-07-08")
    }

    @Test func usesTheEndOfThePeriodOfAStatement() {
        let lines = [line("Relevé de compte du 01/02/2026 au 28/02/2026", y: 0.25), line("05/02/2026 Prélèvement", y: 0.5)]
        #expect(iso(detector.detect(lines: lines).details.date) == "2026-02-28")
    }

    // MARK: Number

    @Test(arguments: [
        ("FACTURE", "N° de facture : FA-2026-00417", "FA-2026-00417"),
        ("INVOICE", "Invoice no. INV-104829", "INV-104829"),
        ("Rechnung", "Rechnungsnummer: RE-2026-1182", "RE-2026-1182"),
        ("EMPLOYMENT CONTRACT", "Contract number: CT-55120", "CT-55120"),
        ("ATTESTATION D'ASSURANCE", "Police n° HAB-4471209", "HAB-4471209"),
        ("PÓLIZA DE SEGURO", "Nº de póliza: 0045-778812", "0045-778812"),
        ("CONTRATTO DI FORNITURA", "Numero contratto: 7781-2026-03", "7781-2026-03"),
        ("DEVIS", "Devis n° D-2026-031 du 02/03/2026", "D-2026-031"),
        ("Madame,", "Référence client : 0042 1187", "0042 1187"),
        ("Sehr geehrte Frau Brückner,", "Unser Zeichen: KB-4471", "KB-4471"),
    ])
    func readsTheNumberNextToItsLabel(title: String, label: String, number: String) {
        let lines = [line(title, y: 0.2, height: 0.02), line(label, y: 0.25)]
        #expect(detector.detect(lines: lines).details.number == number)
    }

    @Test(arguments: [
        ("ATTESTATION FISCALE", "N° d'adhésion : 48120573", DocumentType.certificate),
        ("ATTESTATION D'ASSURANCE", "Adhésion N° : 48120573", .insurance),
        ("CONTRAT", "Numéro de l'Adhésion 48120573", .contract),
        ("POLICY SCHEDULE", "Membership number: 48120573", .insurance),
    ])
    func readsTheMembershipNumberOfAnInsuranceContract(title: String, label: String, documentType: DocumentType) {
        let details = detector.detect(lines: [line(title, y: 0.2, height: 0.02), line(label, y: 0.25)]).details
        #expect(details.documentType == documentType)
        #expect(details.number == "48120573")
    }

    @Test func readsTheMembershipNumberUnderItsLabel() {
        let lines = [line("ATTESTATION D'ASSURANCE", y: 0.05, height: 0.02), line("Adhésion N°:", y: 0.2), line("48120573", y: 0.215), line("Lorem ipsum dolor sit amet", y: 0.5)]
        #expect(detector.detect(lines: lines).details.number == "48120573")
    }

    @Test func readsTheNumberInTheNextColumn() {
        let lines = [line("INVOICE", y: 0.05, height: 0.02), TextLine(text: "Invoice no.", frame: CGRect(x: 0.6, y: 0.2, width: 0.15, height: 0.011)), TextLine(text: "INV-104829", frame: CGRect(x: 0.8, y: 0.2, width: 0.15, height: 0.011))]
        #expect(detector.detect(lines: lines).details.number == "INV-104829")
    }

    @Test func readsTheNumberUnderItsLabelInABox() {
        let lines = [line("FACTURE", y: 0.05, height: 0.02), line("Numéro de facture", y: 0.2), line("FA-2026-00417", y: 0.215), line("Montant", y: 0.3), line("90,82 €", y: 0.315)]
        #expect(detector.detect(lines: lines).details.number == "FA-2026-00417")
    }

    @Test func readsLabelsGluedToTheirValue() {
        let lines = [line("FACTURE", y: 0.05, height: 0.02), line("Facture N°:FA-2026-00417", y: 0.2), line("Date de facture:14/03/2026 à 18:42", y: 0.25)]
        let details = detector.detect(lines: lines).details
        #expect(details.number == "FA-2026-00417")
        #expect(iso(details.date) == "2026-03-14")
    }

    @Test func ignoresYearsAndAmountsAsNumbers() {
        #expect(detector.detect(lines: [line("Bescheid für 2025", y: 0.2, height: 0.02)]).details.number == nil)
        #expect(detector.detect(lines: [line("FACTURE", y: 0.2, height: 0.02), line("N° de facture : 1 234,50 €", y: 0.25)]).details.number == nil)
    }

    /// A restaurant receipt with `header` under its name, then its items and totals, each with its amount on the right.
    private func restaurantReceipt(header: [String], footer: [(String, String)] = []) -> [TextLine] {
        let rows = [("Soda", "4.00"), ("Pad Thai", "20.95"), ("Total:", "24.95"), ("Check Total:", "24.95")] + footer
        return [line("Harbor Lantern Cafe", y: 0.05, height: 0.02), line("Server: Dana", y: 0.1)]
            + header.enumerated().map { line($1, y: 0.12 + Double($0) * 0.02) }
            + rows.enumerated().flatMap { index, row in
                let y = 0.3 + Double(index) * 0.02
                return [TextLine(text: row.0, frame: CGRect(x: 0.1, y: y, width: 0.3, height: 0.011)), TextLine(text: row.1, frame: CGRect(x: 0.75, y: y, width: 0.1, height: 0.011))]
                    .filter { !$0.text.isEmpty }
            }
            + [line("Thank you for dining with us", y: 0.6)]
    }

    @Test(arguments: [
        ("Order: 5512089431", "5512089431"),
        ("Order: 2026-12-0947/1", "2026-12-0947/1"),
        ("Check Number: 2026-12-0947/1", "2026-12-0947/1"),
        ("Order #A-2291", "A-2291"),
        ("Check #4471", "4471"),
    ])
    func readsTheOrderOrCheckNumberOfARestaurantReceipt(label: String, number: String) {
        let detected = detector.detect(lines: restaurantReceipt(header: ["Table 12", label]))
        #expect(detected.details.documentType == .receipt)
        #expect(detected.details.number == number)
    }

    @Test func readsANumberAloneAfterAHashOnAReceipt() {
        let lines = restaurantReceipt(header: ["Table 4/1", "Guests: 4"]) + [line("#30047", y: 0.16)]
        #expect(detector.detect(lines: lines).details.number == "30047")
    }

    @Test func readsTheOrderNumberNextToAnEmptyCheckLabel() {
        let lines = restaurantReceipt(header: ["Table 12"]) + [
            TextLine(text: "Check:", frame: CGRect(x: 0.02, y: 0.16, width: 0.12, height: 0.011)),
            TextLine(text: "Order: 5512089431", frame: CGRect(x: 0.42, y: 0.16, width: 0.35, height: 0.011)),
        ]
        #expect(detector.detect(lines: lines).details.number == "5512089431")
    }

    @Test func prefersTheReceiptNumberToTheOrderNumber() {
        let lines = restaurantReceipt(header: ["Order: 5512089431", "Receipt no. R-88213"])
        #expect(detector.detect(lines: lines).details.number == "R-88213")
    }

    @Test func readsTheReceiptNumberOfATaxiInTheColumnOfValues() {
        #expect(detector.detect(lines: cardTaxiReceipt, aspectRatio: 0.5).details.number == "KQ7TRB52-3071")
        #expect(detector.detect(lines: meterTaxiReceipt, aspectRatio: 0.5).details.number == "1652")
    }

    @Test func ignoresAPaymentByCheckAsTheNumberOfAReceipt() {
        #expect(detector.detect(lines: restaurantReceipt(header: ["Table 12"], footer: [("Check #4471", "24.95")])).details.number == nil)
        #expect(detector.detect(lines: restaurantReceipt(header: ["Table 12"], footer: [("Paid by check no. 4471", "")])).details.number == nil)
        #expect(detector.detect(lines: restaurantReceipt(header: ["Table 12", "Check: 24.95"])).details.number == nil)
    }

    private func iso(_ date: Date?) -> String? {
        date.map { FileNamer.isoDate($0) }
    }

    // MARK: Known issuers

    /// A page whose most prominent line is not its issuer.
    private func statement(with lines: [TextLine]) -> [TextLine] {
        [line("Harbor Point Plaza", y: 0.03, height: 0.02), line("Monthly statement", y: 0.24), line("Lorem ipsum dolor sit amet", y: 0.5)] + lines
    }

    @Test(arguments: [("BRINDLEMOOR", "Brindlemoor"), ("BRINDLEMOOR PARIS 18", "Brindlemoor"), ("Brindle Moor", "Brindlemoor")])
    func takesAKnownIssuerShownInTheHeader(text: String, issuer: String) {
        let lines = statement(with: [line(text, y: 0.08)])
        #expect(detector.detect(lines: lines).details.issuer == "Harbor Point Plaza")
        let detected = detector.detect(lines: lines, knownIssuers: KnownIssuers(["Lumen", issuer]))
        #expect(detected.details.issuer == issuer)
        #expect(detected.issuerKeys == [issuer.lowercased(), "harbor point plaza"])
    }

    @Test(arguments: [["NorthwindLabs"], ["NorthwindLabs", "Quayside Gallery of Modern Art"]])
    func takesAKnownNameSplitInMoreWordsWhateverTheOtherKnownNames(names: [String]) {
        let lines = statement(with: [line("NORTH WIND LABS", y: 0.08)])
        #expect(detector.detect(lines: lines, knownIssuers: KnownIssuers(names)).details.issuer == "NorthwindLabs")
    }

    @Test func takesAKnownIssuerFollowedByALegalFormAnywhere() {
        let lines = statement(with: [line("Brindlemoor Labs SAS au capital de 10 000 € - RCS Lyon", y: 0.95)])
        #expect(detector.detect(lines: lines, knownIssuers: KnownIssuers(["Brindlemoor Labs"])).details.issuer == "Brindlemoor Labs")
    }

    @Test(arguments: [
        TextLine(text: "Payable to Harvest by bank transfer", frame: CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.011)),
        TextLine(text: "Harvest juice and croissant", frame: CGRect(x: 0.1, y: 0.5, width: 0.5, height: 0.011)),
        TextLine(text: "HARVEST", frame: CGRect(x: 0.1, y: 0.6, width: 0.2, height: 0.011)),
        TextLine(text: "Bank: Harvest Paris", frame: CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.011)),
        TextLine(text: "Harvest", frame: CGRect(x: 0.6, y: 0.18, width: 0.3, height: 0.011)),
        TextLine(text: "Paid to Harvest", frame: CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.011)),
        TextLine(text: "Harvest card: 4521", frame: CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.011)),
    ])
    func ignoresAKnownIssuerOnlyMentioned(mention: TextLine) {
        let lines = statement(with: [mention])
        #expect(detector.detect(lines: lines, knownIssuers: KnownIssuers(["Harvest"])).details.issuer == "Harbor Point Plaza")
    }

    @Test(arguments: [["La Poste"], ["La Poste", "Harbor"]])
    func ignoresThePostageMarkOfALetter(names: [String]) {
        let mark = TextLine(text: "LA POSTE", frame: CGRect(x: 0.48, y: 0.15, width: 0.09, height: 0.013))
        let expected = names.contains("Harbor") ? "Harbor" : "Harbor Point Plaza"
        #expect(detector.detect(lines: statement(with: [mark]), knownIssuers: KnownIssuers(names)).details.issuer == expected)
    }

    @Test func takesAPostalOperatorForTheIssuerOfItsOwnLetter() {
        let lines = [line("LA POSTE", y: 0.08), line("La Poste, siège social : 9 rue des Tilleuls, Paris", y: 0.95)]
        #expect(detector.detect(lines: statement(with: lines), knownIssuers: KnownIssuers(["La Poste"])).details.issuer == "La Poste")
        #expect(detector.detect(lines: [lines[0]], knownIssuers: KnownIssuers(["La Poste"])).details.issuer == "La Poste")
    }

    @Test(arguments: ["QX", "Group"])
    func ignoresKnownNamesTooShortOrGenericToTellApart(name: String) {
        let lines = statement(with: [line(name, y: 0.08)])
        #expect(detector.detect(lines: lines, knownIssuers: KnownIssuers([name])).details.issuer == "Harbor Point Plaza")
    }

    @Test(arguments: [("BRINDLEMOOR LABS", 0.08), ("Brindlemoor Labs SAS au capital de 10 000 €", 0.95)])
    func prefersTheWidestKnownName(text: String, y: Double) {
        let lines = statement(with: [line(text, y: y)])
        #expect(detector.detect(lines: lines, knownIssuers: KnownIssuers(["Brindlemoor", "Brindlemoor Labs"])).details.issuer == "Brindlemoor Labs")
    }

    @Test(arguments: [0.06, 0.6])
    func keepsTheBestEvidenceOfAKnownNameShownSeveralTimes(mentionY: Double) {
        let lines = statement(with: [
            line("QUILLFEATHER", y: 0.08),
            line("Paid to Quillfeather", y: mentionY),
            line("Brindlemoor SAS au capital de 10 000 €", y: 0.95),
        ])
        #expect(detector.detect(lines: lines, knownIssuers: KnownIssuers(["Brindlemoor", "Quillfeather"])).details.issuer == "Quillfeather")
    }

    @Test func prefersTheBestShownKnownName() {
        let lines = statement(with: [line("QUILLFEATHER", y: 0.08), line("Brindlemoor SAS au capital de 10 000 €", y: 0.95)])
        #expect(detector.detect(lines: lines, knownIssuers: KnownIssuers(["Brindlemoor", "Quillfeather"])).details.issuer == "Quillfeather")
    }

    @Test func keepsTheDetectedIssuerWhenKnownNamesAreShownAlike() {
        let lines = statement(with: [line("QUILLFEATHER", y: 0.08), line("BRINDLEMOOR", y: 0.11)])
        #expect(detector.detect(lines: lines, knownIssuers: KnownIssuers(["Brindlemoor", "Quillfeather"])).details.issuer == "Harbor Point Plaza")
    }

    @Test func neverTakesAKnownCustomerAsTheIssuer() {
        let lines = [
            line("Quayside Gallery", y: 0.04, height: 0.02),
            line("Invoice", y: 0.1, height: 0.016),
            line("Bill to", y: 0.16, height: 0.013),
            line("Brindlemoor Labs", y: 0.175, height: 0.013),
            line("Lorem ipsum", y: 0.5),
        ]
        #expect(detector.detect(lines: lines, knownIssuers: KnownIssuers(["Brindlemoor Labs"])).details.issuer == "Quayside Gallery")
    }

    @Test(arguments: ["2", "2 x 2,05", "0,500 kg", "2 × 2.05"])
    func neverTakesAKnownNameSoldOnAReceiptAsTheIssuer(quantity: String) {
        for name in ["Brindlemoor", "7V"] {
            let lines = [
                line("MAISON PERLIER", y: 0.03, height: 0.018),
                line(name, y: 0.12),
                TextLine(text: quantity, frame: CGRect(x: 0.63, y: 0.12, width: 0.1, height: 0.011)),
                TextLine(text: "4,10", frame: CGRect(x: 0.75, y: 0.12, width: 0.1, height: 0.011)),
                line("TOTAL", y: 0.21, height: 0.018),
                TextLine(text: "4,10 €", frame: CGRect(x: 0.7, y: 0.21, width: 0.15, height: 0.018)),
            ]
            #expect(detector.detect(lines: lines, aspectRatio: 0.36, knownIssuers: KnownIssuers([name])).details.issuer == "Maison Perlier")
        }
    }

    @Test func takesAKnownNameOnTheRowOfAnAmountInAnotherColumn() {
        let lines = [
            line("Harbor Point Plaza", y: 0.03, height: 0.02),
            TextLine(text: "Brindlemoor Labs", frame: CGRect(x: 0.06, y: 0.19, width: 0.12, height: 0.016)),
            TextLine(text: "Amount due", frame: CGRect(x: 0.65, y: 0.196, width: 0.08, height: 0.013)),
            TextLine(text: "120.00 €", frame: CGRect(x: 0.81, y: 0.198, width: 0.09, height: 0.012)),
            line("Lorem ipsum dolor sit amet", y: 0.5),
        ]
        #expect(detector.detect(lines: lines, knownIssuers: KnownIssuers(["Brindlemoor Labs"])).details.issuer == "Brindlemoor Labs")
    }

    @Test func recognizesAKnownClinicUnderTheDoctorsCredentials() {
        let lines = [
            line("Dr Clara Marven", y: 0.04, height: 0.02),
            line("Médecin généraliste", y: 0.063),
            line("Centre Médical Lumen", y: 0.077),
            line("Lorem ipsum", y: 0.5),
        ]
        #expect(detector.detect(lines: lines).details.issuer == "Dr Clara Marven")
        #expect(detector.detect(lines: lines, knownIssuers: KnownIssuers(["Centre Médical Lumen"])).details.issuer == "Centre Médical Lumen")
    }

    @Test func neverTakesAnOwnerAsAKnownIssuer() {
        let owner = Owner(name: "Jordan Ellery", kind: .person)
        let lines = statement(with: [line("Jordan Ellery", y: 0.08)])
        let detected = detector.detect(lines: lines, owners: OwnerMatcher(owners: [owner], defaultOwnerID: owner.id), knownIssuers: KnownIssuers(["Jordan Ellery"]))
        #expect(detected.details.issuer == "Harbor Point Plaza")
    }

    private func line(_ text: String, y: Double, height: Double = 0.011) -> TextLine {
        TextLine(text: text, frame: CGRect(x: 0.1, y: y, width: 0.5, height: height))
    }
}

extension CorpusDocument: CustomTestStringConvertible {
    public var testDescription: String { name }
}

/// Hit rates per detail and language over made-up documents.
struct CorpusReport {
    struct Tally {
        var hits = 0
        var total = 0
        var rate: String { total == 0 ? "-" : "\(hits)/\(total)" }
    }

    static let details = ["documentType", "issuer", "date", "number"]
    var tallies: [String: [String: Tally]] = [:]
    var misses: [String] = []

    init(documents: [CorpusDocument], owners: [Owner] = []) {
        let matcher = OwnerMatcher(owners: owners, defaultOwnerID: owners.first?.id)
        for document in documents {
            let detected = DocumentDetector(monthFirst: document.monthFirst).detect(lines: document.lines, owners: matcher, aspectRatio: document.aspectRatio)
            let found = detected.details
            let checks: [(String, Bool, String)] = [
                ("documentType", found.documentType == document.documentType, found.documentType.rawValue),
                ("issuer", Self.sameIssuer(found.issuer, document.issuer), found.issuer ?? "nil"),
                ("date", found.date.map(Self.iso) == document.date, found.date.map(Self.iso) ?? "nil"),
                ("number", found.number == document.number, found.number ?? "nil"),
            ]
            for (detail, hit, value) in checks {
                for language in [document.language.prefix(2).description, "all"] {
                    tallies[detail, default: [:]][language, default: Tally()].total += 1
                    if hit { tallies[detail, default: [:]][language, default: Tally()].hits += 1 }
                }
                if !hit { misses.append("\(document.name) \(detail): got \(value)") }
            }
        }
    }

    var table: String {
        let languages = ["en", "fr", "de", "es", "it", "all"]
        let header = "detail    " + languages.map { $0.padding(toLength: 7, withPad: " ", startingAt: 0) }.joined()
        let rows = Self.details.map { detail in
            detail.padding(toLength: 10, withPad: " ", startingAt: 0) + languages.map { (tallies[detail]?[$0]?.rate ?? "-").padding(toLength: 7, withPad: " ", startingAt: 0) }.joined()
        }
        return ([header] + rows).joined(separator: "\n")
    }

    static func sameIssuer(_ found: String?, _ expected: String?) -> Bool {
        found.map(normalized) == expected.map(normalized)
    }

    private static let legalForms: Set<String> = ["sa", "sas", "sarl", "gmbh", "ag", "eg", "ltd", "plc", "inc", "llc", "sl", "spa", "srl", "bv"]

    private static func normalized(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacing(".", with: "")
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "&" })
            .filter { !legalForms.contains(String($0)) }
            .joined(separator: " ")
    }

    private static func iso(_ date: Date) -> String {
        FileNamer.isoDate(date)
    }
}
