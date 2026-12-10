@testable import ScannerKit
import Testing

struct PagePaletteTests {
    @Test func keepsPixelsWithoutColorInTenGrays() {
        let palette = palette(of: [(0, 0, 0), (255, 255, 255), (128, 128, 128), (250, 247, 240)])
        #expect(palette.indexes == [0, 9, 5, 9])
        #expect(palette.table.count == 10 * 3)
        #expect(Array(palette.table[15..<18]) == [141, 141, 141])
    }

    @Test func keepsTheColorOfAPaleMark() {
        let palette = palette(of: [(232, 240, 250), (240, 240, 250)])
        #expect(color(of: 0, in: palette) == [232, 240, 250])
        #expect(palette.indexes[1] < 16)
    }

    @Test func givesEachColorOfThePageItsOwnEntry() {
        let inks: [(UInt8, UInt8, UInt8)] = [(200, 30, 40), (20, 60, 180), (30, 140, 70), (240, 200, 20)]
        let palette = palette(of: (0..<400).map { inks[$0 % 4] } + [(255, 255, 255)])
        #expect(palette.table.count == (10 + 4) * 3)
        for (index, ink) in inks.enumerated() {
            #expect(color(of: index, in: palette) == [ink.0, ink.1, ink.2])
        }
    }

    @Test func staysCloseToThePixelsOfAPageWithManyColors() {
        var pixels: [(UInt8, UInt8, UInt8)] = []
        for row in 0..<64 {
            for column in 0..<64 { pixels.append((UInt8(100 + column * 2), UInt8(40 + row), UInt8(200 - column))) }
        }
        let palette = palette(of: pixels)
        #expect(palette.table.count == (10 + PagePalette.colors) * 3)
        var worst = 0
        for (index, pixel) in pixels.enumerated() {
            let shown = color(of: index, in: palette)
            worst = max(worst, abs(Int(shown[0]) - Int(pixel.0)), abs(Int(shown[1]) - Int(pixel.1)), abs(Int(shown[2]) - Int(pixel.2)))
        }
        #expect(worst <= 32, "worst \(worst)")
    }

    @Test func givesTheEntriesToTheInksRatherThanToTheFringesAroundText() {
        let inks: [(UInt8, UInt8, UInt8)] = [(200, 30, 40), (20, 60, 180), (30, 140, 70), (240, 200, 20)]
        var pixels = (0..<600).map { inks[$0 % inks.count] }
        for tint in [[24, 0, 4], [0, 4, 24], [16, 0, 20], [0, 16, 8], [20, 16, 0], [12, 0, 0]] {
            for level in stride(from: 20, through: 200, by: 8) {
                pixels += [(UInt8, UInt8, UInt8)](repeating: (UInt8(level + tint[0]), UInt8(level + tint[1]), UInt8(level + tint[2])), count: 100)
            }
        }
        let palette = palette(of: pixels)
        for (index, ink) in inks.enumerated() {
            let shown = color(of: index, in: palette)
            #expect(zip(shown, [ink.0, ink.1, ink.2]).allSatisfy { abs(Int($0) - Int($1)) <= 12 }, "ink \(ink) shown \(shown)")
        }
    }

    private func palette(of pixels: [(UInt8, UInt8, UInt8)]) -> PagePalette {
        let bytes: [UInt8] = pixels.flatMap { [$0.0, $0.1, $0.2, 255] }
        return PagePalette(pixels: bytes, width: pixels.count, height: 1, bytesPerRow: bytes.count)
    }

    private func color(of pixel: Int, in palette: PagePalette) -> [UInt8] {
        let entry = Int(palette.indexes[pixel]) * 3
        return Array(palette.table[entry..<(entry + 3)])
    }
}
