@testable import ScannerKit
import Testing

struct IssuerKeysTests {
    @Test func findsTheIssuerReadByItsEvidenceAndName() {
        let keys = IssuerKeys(evidence: ["brindlemoor.com", "123456789"], issuer: "Brindlemoor Care", isKnown: true)
        #expect(keys.own == ["brindlemoor.com", "123456789", "brindlemoor care"])
        #expect(keys.layoutKey == nil)
        #expect(keys.all == ["brindlemoor.com", "123456789", "brindlemoor care"])
    }

    @Test func aKnownIssuerShownWithAnotherOneOwnsOnlyTheDomainsOfItsName() {
        let keys = IssuerKeys(evidence: ["brindlemoor.com", "quaysidegallery.com", "123456789"], issuer: "Brindlemoor", layoutIssuer: "Quayside  Gallery", isKnown: true)
        #expect(keys.own == ["brindlemoor.com", "brindlemoor"])
        #expect(keys.layoutKey == "quayside gallery")
        #expect(keys.all == ["brindlemoor.com", "quaysidegallery.com", "123456789", "brindlemoor", "quayside gallery"])
    }

    @Test(arguments: ["Northwind Labs", "NORTHWIND LABS SAS", "northwindlabs"])
    func aKnownIssuerWrittenAnotherWayIsNotAnotherIssuer(layoutIssuer: String) {
        let keys = IssuerKeys(evidence: ["fernwood.com"], issuer: "NorthwindLabs", layoutIssuer: layoutIssuer, isKnown: true)
        #expect(keys.layoutKey == nil)
        #expect(keys.own == ["fernwood.com", "northwindlabs"])
        #expect(keys.learned(for: "Quayside Gallery").isEmpty)
    }

    @Test(arguments: ["Lumen Énergie", "LUMEN ENERGIE SAS", "Lumen Bank", nil])
    func learnsForTheKeysOfAnIssuerNotKnownWhenReadWhateverItBecomes(current: String?) {
        let keys = IssuerKeys(evidence: ["lumen-energie.fr"], issuer: "Lumen Energie")
        #expect(!keys.isReplaced(by: current))
        #expect(keys.learned(for: current) == ["lumen-energie.fr", "lumen energie"])
    }

    @Test(arguments: ["Brindlemoor", "BRINDLEMOOR SAS"])
    func learnsForTheKeysOfAKnownIssuerWhileTheScanKeepsIt(current: String) {
        let keys = IssuerKeys(evidence: ["brindlemoor.com"], issuer: "Brindlemoor", layoutIssuer: "Quayside Gallery", isKnown: true)
        #expect(!keys.isReplaced(by: current))
        #expect(keys.learned(for: current) == ["brindlemoor.com", "brindlemoor"])
    }

    @Test(arguments: ["Quayside Gallery", "Brindlemoor Gallery", "Northwind Arts", nil])
    func anotherIssuerThanTheKnownOneTakesOnlyTheOtherNameTheLayoutTold(current: String?) {
        let keys = IssuerKeys(evidence: ["brindlemoor.com", "quaysidegallery.com", "123456789"], issuer: "Brindlemoor", layoutIssuer: "Quayside Gallery", isKnown: true)
        #expect(keys.isReplaced(by: current))
        #expect(keys.learned(for: current) == ["quayside gallery"])
        #expect(IssuerKeys(evidence: ["brindlemoor.com"], issuer: "Brindlemoor", isKnown: true).learned(for: current).isEmpty)
    }
}
