import Foundation
import ScannerKit
@testable import ScannerModels
import Testing

@MainActor
@Suite(.serialized)
struct SettingsStoreTests {
    @Test(.timeLimit(.minutes(1)))
    func savesABurstOfChangesOnceTheyStop() async throws {
        let fixture = try Fixture()
        let defaults = try #require(CountingDefaults(suiteName: fixture.suite))
        let settings = SettingsStore(defaults: defaults, saveDelay: .milliseconds(20))
        for typed in ["F", "Fe", "Fern", "Fernwood"] { settings.value.defaultOwner.name = typed }
        #expect(defaults.writes == 0)

        while defaults.writes == 0 { try await Task.sleep(for: .milliseconds(5)) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(defaults.writes == 1)
        #expect(SettingsStore(defaults: defaults).value.defaultOwner.name == "Fernwood")
    }

    @Test func keepsSettingsItCannotReadInsteadOfLosingThem() throws {
        let fixture = try Fixture()
        let unreadable = Data(#"{"autoCapture":"sometimes"}"#.utf8)
        fixture.defaults.set(unreadable, forKey: "settings")
        let settings = SettingsStore(defaults: fixture.defaults)
        #expect(settings.value.autoCapture)
        settings.value.autoCapture = false
        settings.save()
        #expect(fixture.defaults.data(forKey: SettingsStore.unreadableKey) == unreadable)
    }

    @Test func savingWithoutChangesWritesNothing() throws {
        let fixture = try Fixture()
        let defaults = try #require(CountingDefaults(suiteName: fixture.suite))
        let settings = SettingsStore(defaults: defaults, saveDelay: .seconds(3600))
        settings.save()
        #expect(defaults.writes == 0)
        settings.value.autoCapture = false
        settings.save()
        settings.save()
        #expect(defaults.writes == 1)
    }

    @Test func learnsCorrectionsByAnyKeyOfTheIssuerAndKeepsTheOthers() throws {
        let fixture = try Fixture()
        fixture.settings.learn(keys: ["lumen-energy.example", "lumen energie sas"]) { $0.issuer = "Lumen Energy" }
        #expect(fixture.settings.learnedIssuer(for: ["lumen energie sas"])?.issuer == "Lumen Energy")
        #expect(fixture.settings.learnedIssuer(for: ["other.example"]) == nil)
        #expect(fixture.settings.learnedIssuer(for: []) == nil)
        fixture.settings.learn(keys: ["lumen-energy.example"]) { $0.documentType = DocumentType("House") }
        #expect(fixture.settings.value.learnedIssuers.count == 1)
        fixture.settings.save()
        #expect(SettingsStore(defaults: fixture.defaults).learnedIssuer(for: ["lumen-energy.example"]) == LearnedIssuer(keys: ["lumen-energy.example"], issuer: "Lumen Energy", documentType: DocumentType("House")))
    }

    @Test func findsWhatWasLearnedForAnIssuerOfTheSameNameWhenNoKeyIsShared() throws {
        let fixture = try Fixture()
        fixture.settings.learn(keys: ["lumen-energy.example"]) { $0.issuer = "Lumen Énergie"; $0.documentType = .invoice }
        fixture.settings.learn(keys: ["lumen energy"]) { $0.documentType = .insurance }
        #expect(fixture.settings.learnedIssuer(for: ["lumen energie sas"], issuer: "LUMEN ENERGIE SAS")?.documentType == .invoice)
        #expect(fixture.settings.learnedIssuer(for: ["lumen energy"], issuer: "Lumen Énergie")?.documentType == .insurance)
        #expect(fixture.settings.learnedIssuer(for: ["lumen energie services"], issuer: "Lumen Énergie Services") == nil)
        #expect(fixture.settings.learnedIssuer(for: ["lumen energie"]) == nil)
    }

    @Test func addsTheKeysToWhatWasLearnedForAnIssuerOfTheSameName() throws {
        let fixture = try Fixture()
        fixture.settings.learn(keys: ["lumen-energy.example"]) { $0.issuer = "Lumen Énergie"; $0.documentType = .invoice }
        fixture.settings.learn(keys: ["lumen energie"], label: "Lumen Énergie") { $0.owner = fixture.settings.value.defaultOwnerID }
        #expect(fixture.settings.value.learnedIssuers == [
            LearnedIssuer(keys: ["lumen energie", "lumen-energy.example"], label: "Lumen Énergie", issuer: "Lumen Énergie", documentType: .invoice, owner: fixture.settings.value.defaultOwnerID),
        ])
    }

    @Test func forgetsSomeCorrectionsWithoutChangingHowTheIssuerIsRecognized() throws {
        let fixture = try Fixture()
        fixture.settings.learn(keys: ["lumen-energy.example", "lumen energie"]) { $0.issuer = "Lumen Énergie"; $0.documentType = .invoice; $0.owner = fixture.settings.value.defaultOwnerID }
        fixture.settings.learn(keys: ["northwind"]) { $0.documentType = .insurance }

        fixture.settings.forget([.documentType], keys: ["lumen energie", "lumen energie sas"])
        #expect(fixture.settings.value.learnedIssuers == [
            LearnedIssuer(keys: ["northwind"], documentType: .insurance),
            LearnedIssuer(keys: ["lumen-energy.example", "lumen energie"], issuer: "Lumen Énergie", owner: fixture.settings.value.defaultOwnerID),
        ])
        fixture.settings.forget([.issuer, .owner], keys: ["lumen-energy.example"])
        #expect(fixture.settings.value.learnedIssuers.map(\.keys) == [["northwind"]])
        fixture.settings.forget([.documentType], keys: ["quillfeather"])
        #expect(fixture.settings.value.learnedIssuers.map(\.keys) == [["northwind"]])
    }

    @Test func keepsAPageContextApartFromTheIssuersOwnCorrections() throws {
        let fixture = try Fixture()
        fixture.settings.learn(keys: ["quayside gallery"]) { $0.issuer = "Quayside Arts"; $0.documentType = .certificate }
        fixture.settings.learn(keys: ["brindlemoor"]) { $0.issuer = "Brindlemoor"; $0.documentType = .medical }
        let page = IssuerKeys(issuer: "Brindlemoor", layoutIssuer: "Quayside Gallery", isKnown: true)
        let keys = page.learned(for: "Quayside Arts", correctingIssuer: true)
        fixture.settings.learn(keys: keys, label: "Quayside Arts") { $0.issuer = "Quayside Arts"; $0.documentType = .invoice }

        #expect(fixture.settings.value.learnedIssuers.count == 3)
        #expect(fixture.settings.learnedIssuer(for: page)?.documentType == .invoice)
        #expect(fixture.settings.learnedIssuer(for: ["quayside gallery"])?.documentType == .certificate)
        #expect(fixture.settings.learnedIssuer(for: ["another layout"], issuer: "Quayside Arts")?.documentType == .certificate)

        fixture.settings.learn(keys: keys, label: "Brindlemoor") { $0.issuer = "Brindlemoor" }
        #expect(fixture.settings.learnedIssuer(for: page)?.documentType == .medical)
        #expect(fixture.settings.learnedIssuer(for: ["quayside gallery"])?.issuer == "Quayside Arts")
        let other = IssuerKeys(issuer: "Northwind Arts", layoutIssuer: "Quayside Gallery", isKnown: true)
        #expect(fixture.settings.learnedIssuer(for: other)?.issuer == "Quayside Arts")
        fixture.settings.save()
        #expect(SettingsStore(defaults: fixture.defaults).value.learnedIssuers == fixture.settings.value.learnedIssuers)
    }

    @Test func neverUsesAPageContextAsANameFallback() throws {
        let fixture = try Fixture()
        let page = IssuerKeys(issuer: "Brindlemoor", layoutIssuer: "Quayside Gallery", isKnown: true)
        fixture.settings.learn(keys: page.learned(for: "Northwind Arts"), label: "Northwind Arts") { $0.issuer = "Northwind Arts"; $0.documentType = .medical }
        #expect(fixture.settings.learnedIssuer(for: page)?.issuer == "Northwind Arts")
        #expect(fixture.settings.learnedIssuer(for: ["northwind arts"], issuer: "Northwind Arts") == nil)
    }

    @Test func aKnownIssuerOnThePageTakesWhatWasLearnedForTheNameTheLayoutToldOnlyWhenItSetsAnIssuer() throws {
        let fixture = try Fixture()
        fixture.settings.learn(keys: ["quayside gallery"]) { $0.documentType = .medical }
        let page = IssuerKeys(issuer: "Brindlemoor", layoutIssuer: "Quayside Gallery", isKnown: true)
        #expect(fixture.settings.learnedIssuer(for: page) == nil)
        #expect(fixture.settings.learnedIssuer(for: IssuerKeys(issuer: "Quayside Gallery"))?.documentType == .medical)

        fixture.settings.learn(keys: ["brindlemoor"]) { $0.documentType = .invoice }
        #expect(fixture.settings.learnedIssuer(for: page)?.documentType == .invoice)

        fixture.settings.learn(keys: ["quayside gallery"]) { $0.issuer = "Quayside Arts" }
        #expect(fixture.settings.learnedIssuer(for: page) == LearnedIssuer(keys: ["quayside gallery"], issuer: "Quayside Arts", documentType: .medical))
    }

    @Test func forgetsAnIssuerWhenNothingIsLeftToReuse() throws {
        let fixture = try Fixture()
        fixture.settings.learn(keys: ["lumen"]) { $0.name = NamePattern(name: "Lumen bill", details: .init(), date: .now) }
        fixture.settings.learn(keys: ["lumen"]) { $0.name = nil }
        #expect(fixture.settings.value.learnedIssuers.isEmpty)
    }

    @Test func learnsNothingWithoutAKey() throws {
        let fixture = try Fixture()
        fixture.settings.learn(keys: []) { $0.issuer = "Lumen" }
        #expect(fixture.settings.value.learnedIssuers.isEmpty)
    }

    @Test func keepsALimitedNumberOfIssuersMostRecentFirst() throws {
        let fixture = try Fixture()
        for index in 0...SettingsStore.learnedIssuersLimit {
            fixture.settings.learn(keys: ["issuer \(index)"]) { $0.documentType = .invoice }
        }
        #expect(fixture.settings.value.learnedIssuers.count == SettingsStore.learnedIssuersLimit)
        #expect(fixture.settings.value.learnedIssuers.first?.keys == ["issuer \(SettingsStore.learnedIssuersLimit)"])
        #expect(fixture.settings.learnedIssuer(for: ["issuer 0"]) == nil)
    }

    @Test func forgetsSomeCorrectionsOfAnIssuerAndKeepsTheOthers() throws {
        let fixture = try Fixture()
        fixture.settings.learn(keys: ["lumen"], label: "Lumen") { $0.documentType = .invoice; $0.issuer = "Lumen Energy" }
        fixture.settings.forget([.issuer], keys: ["lumen"])
        #expect(fixture.settings.learnedIssuer(for: ["lumen"]) == LearnedIssuer(keys: ["lumen"], label: "Lumen", documentType: .invoice))
        fixture.settings.forget([.documentType], keys: ["lumen"])
        #expect(fixture.settings.learnedIssuer(for: ["lumen"]) == nil)
    }

    @Test func forgetsOneIssuer() throws {
        let fixture = try Fixture()
        fixture.settings.learn(keys: ["lumen"]) { $0.documentType = .invoice }
        fixture.settings.learn(keys: ["northwind"]) { $0.documentType = .insurance }
        fixture.settings.forget(try #require(fixture.settings.learnedIssuer(for: ["lumen"])))
        #expect(fixture.settings.value.learnedIssuers.map(\.keys) == [["northwind"]])
    }

    @Test func forgetsAllIssuers() throws {
        let fixture = try Fixture()
        fixture.settings.learn(keys: ["lumen"]) { $0.documentType = .invoice }
        fixture.settings.learn(keys: ["northwind"]) { $0.documentType = .insurance }
        fixture.settings.forgetAllIssuers()
        #expect(fixture.settings.value.learnedIssuers.isEmpty)
    }

    @Test func startsWithOneOwnerNamedMeThatIsTheDefault() throws {
        let fixture = try Fixture()
        let settings = fixture.settings.value
        #expect(settings.owners.map(\.name) == ["Me"])
        #expect(settings.defaultOwner.id == settings.owners[0].id)
        #expect(!settings.hasSeveralOwners)
    }

    @Test func addsOwnersOnceWithTheFormatOfTheDefaultOwner() throws {
        let fixture = try Fixture()
        fixture.settings.value.defaultOwner.fileNameFormat = FileNameFormat(separator: .dash)
        let holding = try #require(fixture.settings.addOwner(" Fernwood Holding "))
        #expect(holding.name == "Fernwood Holding")
        #expect(holding.fileNameFormat == FileNameFormat(separator: .dash))
        #expect(fixture.settings.addOwner("fernwood holding")?.id == holding.id)
        #expect(fixture.settings.addOwner("  ") == nil)
        fixture.settings.save()
        #expect(SettingsStore(defaults: fixture.defaults).value.owners.map(\.name) == ["Me", "Fernwood Holding"])
    }

    @Test func renamesOwnersOnlyToANameNoOtherOwnerHas() throws {
        let fixture = try Fixture()
        let holding = try #require(fixture.settings.addOwner("Fernwood Holding"))
        #expect(!fixture.settings.renameOwner(holding.id, to: "  "))
        #expect(!fixture.settings.renameOwner(holding.id, to: " me "))
        #expect(fixture.settings.value.owner(holding.id).name == "Fernwood Holding")
        #expect(fixture.settings.renameOwner(holding.id, to: " fernwood holding "))
        #expect(fixture.settings.value.owner(holding.id).name == "fernwood holding")
        #expect(fixture.settings.renameOwner(holding.id, to: "Fernwood"))
        #expect(fixture.settings.value.owner(holding.id).name == "Fernwood")
    }

    @Test func setsTheOtherNamesOfAnOwnerAsTyped() throws {
        let fixture = try Fixture()
        let owner = fixture.settings.value.defaultOwnerID
        fixture.settings.setName(" Camille Delmas ", of: owner)
        fixture.settings.setName("Camille Delmas", of: owner)
        fixture.settings.setName("  ", of: owner)
        fixture.settings.setName("Camille Arnaud", of: owner)
        #expect(fixture.settings.value.owner(owner).names == ["Camille Delmas", "Camille Arnaud"])
        fixture.settings.setName("C. Arnaud", at: 1, of: owner)
        #expect(fixture.settings.value.owner(owner).names == ["Camille Delmas", "C. Arnaud"])
        fixture.settings.setName("", at: 0, of: owner)
        #expect(fixture.settings.value.owner(owner).names == ["C. Arnaud"])
    }

    @Test func setsTheAddressesOfAnOwnerLineByLine() throws {
        let fixture = try Fixture()
        let owner = fixture.settings.value.defaultOwnerID
        fixture.settings.setAddress(" 8 rue des Glycines \n\n 69007 Lyon\n", of: owner)
        fixture.settings.setAddress("3 impasse des Tilleuls 38000 Grenoble", of: owner)
        #expect(fixture.settings.value.owner(owner).addresses == ["8 rue des Glycines\n69007 Lyon", "3 impasse des Tilleuls 38000 Grenoble"])
        fixture.settings.setAddress(" \n ", at: 1, of: owner)
        #expect(fixture.settings.value.owner(owner).addresses == ["8 rue des Glycines\n69007 Lyon"])
        fixture.settings.save()
        #expect(SettingsStore(defaults: fixture.defaults).value.owner(owner).addresses == ["8 rue des Glycines\n69007 Lyon"])
    }

    @Test func neverRemovesTheDefaultOwner() throws {
        let fixture = try Fixture()
        let personal = fixture.settings.value.defaultOwnerID
        let holding = try #require(fixture.settings.addOwner("Fernwood Holding"))
        fixture.settings.removeOwner(personal)
        #expect(fixture.settings.value.owners.count == 2)
        fixture.settings.value.defaultOwnerID = UUID()
        #expect(fixture.settings.value.defaultOwnerID == personal)
        fixture.settings.value.defaultOwnerID = holding.id
        fixture.settings.removeOwner(personal)
        #expect(fixture.settings.value.owners.map(\.id) == [holding.id])
    }

    @Test func removingAnOwnerForgetsWhatRecognizedIt() throws {
        let fixture = try Fixture()
        let holding = try #require(fixture.settings.addOwner("Fernwood Holding"))
        fixture.settings.learn(keys: ["print"]) { $0.owner = holding.id }
        fixture.settings.learn(keys: ["lumen"]) { $0.owner = holding.id; $0.documentType = .invoice }
        fixture.settings.removeOwner(holding.id)
        #expect(fixture.settings.learnedIssuer(for: ["print"]) == nil)
        #expect(fixture.settings.learnedIssuer(for: ["lumen"]) == LearnedIssuer(keys: ["lumen"], documentType: .invoice))
    }

    @Test func removingAnOwnerGivesWhatRecognizedItToTheOwnerOfItsScans() throws {
        let fixture = try Fixture()
        let holding = try #require(fixture.settings.addOwner("Fernwood Holding"))
        let employer = try #require(fixture.settings.addOwner("Halcyon Labs"))
        fixture.settings.learn(keys: ["print"]) { $0.owner = holding.id }
        fixture.settings.removeOwner(holding.id, movingTo: holding.id)
        #expect(fixture.settings.value.hasOwner(holding.id))

        fixture.settings.removeOwner(holding.id, movingTo: employer.id)
        #expect(fixture.settings.learnedIssuer(for: ["print"])?.owner == employer.id)
    }

    @Test func forgetsTheOwnersOfIssuersWhenOneOwnerIsLeft() throws {
        let fixture = try Fixture()
        let personal = fixture.settings.value.defaultOwnerID
        let holding = try #require(fixture.settings.addOwner("Fernwood Holding"))
        fixture.settings.learn(keys: ["print"]) { $0.owner = personal }
        fixture.settings.learn(keys: ["lumen"]) { $0.owner = personal; $0.documentType = .invoice }
        fixture.settings.learn(keys: ["bank"]) { $0.owner = holding.id }
        fixture.settings.removeOwner(holding.id, movingTo: personal)
        #expect(fixture.settings.value.learnedIssuers == [LearnedIssuer(keys: ["lumen"], documentType: .invoice)])
    }

    @Test func addsDocumentTypesOnceBeforeOther() throws {
        let fixture = try Fixture()
        let car = fixture.settings.addDocumentType(" Car ")
        #expect(car == DocumentType("Car"))
        #expect(fixture.settings.addDocumentType("car") == car)
        #expect(fixture.settings.addDocumentType("invoice") == .invoice)
        #expect(fixture.settings.addDocumentType("  ") == nil)
        fixture.settings.addDocumentType("Apartment")
        #expect(fixture.settings.value.allDocumentTypes.contains(DocumentType("Apartment")))
        #expect(fixture.settings.value.allDocumentTypes.last == .other)
        fixture.settings.removeDocumentType(DocumentType("Car"))
        fixture.settings.save()
        #expect(SettingsStore(defaults: fixture.defaults).value.documentTypes == [DocumentType("Apartment")])
    }
}

private final class CountingDefaults: UserDefaults, @unchecked Sendable {
    private(set) var writes = 0

    override func set(_ value: Any?, forKey key: String) {
        writes += 1
        super.set(value, forKey: key)
    }
}
