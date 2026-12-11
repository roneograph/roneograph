import CoreGraphics
@testable import ScannerKit
import ScannerKitTesting
import Testing

struct EdgeFitterTests {
    let width = 1200, height = 1600
    /// The paper's corners in pixels: top left, top right, bottom right, bottom left.
    let sheet = [CGPoint(x: 200, y: 200), CGPoint(x: 1000, y: 200), CGPoint(x: 1000, y: 1400), CGPoint(x: 200, y: 1400)]

    @Test func putsATornCornerWhereTheEdgesOfThePaperMeet() {
        let torn = photo { x, y in inSheet(x, y) && x + y > 520 }
        let detected = quad([CGPoint(x: 200, y: 320), sheet[1], sheet[2], sheet[3]])
        let fitted = EdgeFitter(luminance: torn, width: width, height: height).fit(detected)
        #expect(fitted.maxCornerDistance(to: quad(sheet)) < 2 / CGFloat(height))
    }

    @Test func takesNoPrintedLineNearATornCornerForTheEdge() {
        let torn = photo { x, y in
            guard self.inSheet(x, y), (x - 200) / 200 + (y - 200) / 90 >= 1 else { return false }
            return !(x >= 420 && x <= 600 && y >= 248 && y <= 251)
        }
        let detected = quad([CGPoint(x: 200, y: 290), sheet[1], sheet[2], sheet[3]])
        let fitted = EdgeFitter(luminance: torn, width: width, height: height).fit(detected)
        #expect(fitted.maxCornerDistance(to: quad(sheet)) < 2 / CGFloat(height))
    }

    @Test func takesTheEdgeBehindALogoNearerToTheDetectedSide() {
        let torn = photo { x, y in
            self.inSheet(x, y) && (x - 200) / 120 + (y - 200) / 120 >= 1 && !(x >= 300 && x <= 700 && y >= 240 && y <= 290)
        }
        let detected = quad([CGPoint(x: 200, y: 320), sheet[1], sheet[2], sheet[3]])
        let fitted = EdgeFitter(luminance: torn, width: width, height: height).fit(detected)
        #expect(fitted.maxCornerDistance(to: quad(sheet)) < 2 / CGFloat(height))
    }

    @Test func takesARaggedEdgeForStraight() {
        let ragged = photo { x, y in
            self.inSheet(x, y) || (x >= 195 && x < 200 && y >= 200 && y <= 1400 && Int(y) % 20 < 4)
        }
        let detected = quad([CGPoint(x: 212, y: 191), sheet[1], sheet[2], CGPoint(x: 193, y: 1410)])
        let fitted = EdgeFitter(luminance: ragged, width: width, height: height).fit(detected)
        #expect(fitted.maxCornerDistance(to: quad(sheet)) < 2 / CGFloat(height))
    }

    @Test func putsCornersPlacedRoughlyOnThePaperEdges() {
        let detected = quad([CGPoint(x: 212, y: 191), CGPoint(x: 990, y: 209), CGPoint(x: 1011, y: 1392), CGPoint(x: 193, y: 1410)])
        let fitted = EdgeFitter(luminance: photo(), width: width, height: height).fit(detected)
        #expect(fitted.maxCornerDistance(to: quad(sheet)) < 2 / CGFloat(height))
    }

    @Test func keepsTheDetectedSideWhereTheEdgeCurls() {
        let curled = photo { x, y in x >= 200 && x <= 1000 && y >= 200 && y <= 1400 + (x > 700 ? 40 * pow((x - 700) / 300, 2) : 0) }
        let detected = quad([sheet[0], sheet[1], CGPoint(x: 1000, y: 1440), sheet[3]])
        let fitted = EdgeFitter(luminance: curled, width: width, height: height).fit(detected)
        #expect(fitted.maxCornerDistance(to: detected) < 2 / CGFloat(height))
    }

    @Test func takesNoEdgeBendingAwayForATear() {
        let bent = photo { x, y in x >= 200 && x <= 1000 && y >= 200 + (x < 560 ? (560 - x) * 0.08 : 0) && y <= 1400 }
        let detected = quad([CGPoint(x: 200, y: 230), sheet[1], sheet[2], sheet[3]])
        let fitted = EdgeFitter(luminance: bent, width: width, height: height).fit(detected)
        #expect(fitted.maxCornerDistance(to: detected) < 2 / CGFloat(height))
    }

    @Test func keepsTheDetectedPageWithoutEdges() {
        let blank = [Float](repeating: 0.9, count: width * height)
        let fitted = EdgeFitter(luminance: blank, width: width, height: height).fit(.tilted)
        #expect(fitted.maxCornerDistance(to: .tilted) < 1e-6)
    }

    private func inSheet(_ x: CGFloat, _ y: CGFloat) -> Bool {
        x >= 200 && x <= 1000 && y >= 200 && y <= 1400
    }

    /// White paper where `paper` is true, on a dark desk.
    private func photo(_ paper: ((CGFloat, CGFloat) -> Bool)? = nil) -> [Float] {
        let paper = paper ?? inSheet
        var pixels = [Float](repeating: 0.15, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let px = CGFloat(x) + 0.5, py = CGFloat(y) + 0.5
                if paper(px, py) {
                    pixels[y * width + x] = 0.9
                }
            }
        }
        return pixels
    }

    private func quad(_ corners: [CGPoint]) -> Quad {
        Quad(topLeft: scaled(corners[0]), topRight: scaled(corners[1]), bottomRight: scaled(corners[2]), bottomLeft: scaled(corners[3]))
    }

    private func scaled(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x / CGFloat(width), y: p.y / CGFloat(height))
    }
}
