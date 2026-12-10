import XCTest

@MainActor
final class ReviewUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testGoesBackToAllScans() throws {
        let roneograph = Roneograph(photos: try pagePhotos())
        let app = roneograph.app
        roneograph.tap(app.buttons["All Scans"])
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: Roneograph.timeout), "Home did not show")
        XCTAssertFalse(app.buttons["All Scans"].exists)
    }

    func testSwipesBackToAllScans() throws {
        let roneograph = Roneograph(photos: try pagePhotos())
        let app = roneograph.app
        XCTAssertTrue(app.buttons["All Scans"].waitForExistence(timeout: Roneograph.timeout))
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5)).press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: Roneograph.timeout), "Swiping from the edge did not go back")
    }
}
