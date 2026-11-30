@testable import ScannerKit
import Testing

struct IssuerKeysTests {
    @Test func findsTheIssuerReadByItsEvidenceAndName() {
        let keys = IssuerKeys(evidence: ["brindlemoor.com", "123456789"], issuer: "Brindlemoor Care", layoutIssuer: "Quayside  Gallery", isKnown: true)
        #expect(keys.own == ["brindlemoor.com", "123456789", "brindlemoor care"])
        #expect(keys.layoutKey == "quayside gallery")
        #expect(keys.all == ["brindlemoor.com", "123456789", "brindlemoor care", "quayside gallery"])
    }

    @Test(arguments: ["Lumen Énergie", "LUMEN ENERGIE SAS", "Lumen Bank", nil])
    func learnsForTheKeysOfAnIssuerNotKnownWhenReadWhateverItBecomes(current: String?) {
        let keys = IssuerKeys(evidence: ["lumen-energie.fr"], issuer: "Lumen Energie")
        #expect(keys.learned(for: current) == ["lumen-energie.fr", "lumen energie"])
    }

    @Test(arguments: ["Brindlemoor", "BRINDLEMOOR SAS"])
    func learnsForTheKeysOfAKnownIssuerWhileTheScanKeepsIt(current: String) {
        let keys = IssuerKeys(evidence: ["brindlemoor.com"], issuer: "Brindlemoor", layoutIssuer: "Quayside Gallery", isKnown: true)
        #expect(keys.learned(for: current) == ["brindlemoor.com", "brindlemoor"])
    }

    @Test func anotherIssuerThanTheKnownOneTakesOnlyTheNameTheLayoutToldAndTheDomainsOfItsOwnName() {
        let keys = IssuerKeys(evidence: ["brindlemoor.com", "quaysidegallery.com", "123456789"], issuer: "Brindlemoor", layoutIssuer: "Quayside Gallery", isKnown: true)
        #expect(keys.learned(for: "Quayside Gallery") == ["quayside gallery", "quaysidegallery.com"])
        #expect(keys.learned(for: "Brindlemoor Gallery") == ["quayside gallery"])
        #expect(keys.learned(for: "Northwind Arts") == ["quayside gallery"])
        #expect(keys.learned(for: nil) == ["quayside gallery"])
        #expect(IssuerKeys(evidence: ["brindlemoor.com"], issuer: "Brindlemoor", isKnown: true).learned(for: "Quayside Gallery").isEmpty)
    }
}
