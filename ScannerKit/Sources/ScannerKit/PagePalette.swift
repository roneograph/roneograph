/// A color page as one index per pixel into 10 grays followed by up to 6 colors of the page, so a PDF stores it in 4 bits per pixel:
/// text, logos, stamps and colored ink keep sharp edges, and the indexes are small once compressed without loss.
struct PagePalette {
    static let grays = 10
    static let colors = 6
    /// A pixel keeps its color from this difference between its channels, of 255: a pale seal stays in color, the tint left on the paper does not.
    static let chroma = 12
    private static let refinements = 6

    /// Red, green and blue of each entry.
    let table: [UInt8]
    let indexes: [UInt8]

    /// `pixels` holds red, green, blue and a fourth byte for each pixel.
    init(pixels: UnsafePointer<UInt8>, width: Int, height: Int, bytesPerRow: Int) {
        var indexes = [UInt8](repeating: 0, count: width * height)
        var bins = [Bin](repeating: Bin(), count: 1 << 15)
        for y in 0..<height {
            let row = pixels + y * bytesPerRow
            for x in 0..<width {
                let r = Int(row[x * 4]), g = Int(row[x * 4 + 1]), b = Int(row[x * 4 + 2])
                if max(r, g, b) - min(r, g, b) < Self.chroma {
                    let luma = (r * 299 + g * 587 + b * 114 + 500) / 1000
                    indexes[y * width + x] = UInt8((luma * (Self.grays - 1) + 127) / 255)
                } else {
                    bins[Self.bin(r, g, b)].add(r, g, b)
                    indexes[y * width + x] = .max
                }
            }
        }

        let grays = (0..<Self.grays).map { Double($0 * 255 / (Self.grays - 1)) }.map { Color(red: $0, green: $0, blue: $0) }
        var entry = [UInt8](repeating: 0, count: bins.count)
        let used = bins.indices.filter { bins[$0].count > 0 }
        let colors = Self.colors(of: used.map { bins[$0] }, grays: grays)
        for (bin, nearest) in zip(used, Self.nearest(of: used.map { bins[$0] }, in: grays + colors)) {
            entry[bin] = UInt8(nearest)
        }
        self.table = (grays + colors).flatMap { [UInt8($0.red.rounded()), UInt8($0.green.rounded()), UInt8($0.blue.rounded())] }
        for y in 0..<height {
            let row = pixels + y * bytesPerRow
            for x in 0..<width where indexes[y * width + x] == .max {
                indexes[y * width + x] = entry[Self.bin(Int(row[x * 4]), Int(row[x * 4 + 1]), Int(row[x * 4 + 2]))]
            }
        }
        self.indexes = indexes
    }

    /// The pixels of colors that share their five high bits per channel.
    private struct Bin {
        var count = 0, red = 0, green = 0, blue = 0

        mutating func add(_ r: Int, _ g: Int, _ b: Int) {
            count += 1; red += r; green += g; blue += b
        }

        var mean: Color {
            Color(red: Double(red) / Double(count), green: Double(green) / Double(count), blue: Double(blue) / Double(count))
        }

        /// The pixels count more the more colorful they are, so the faint color fringes around black text do not take the entries of a logo or a stamp.
        var weight: Double {
            let color = mean
            return Double(count) * (max(color.red, color.green, color.blue) - min(color.red, color.green, color.blue))
        }
    }

    private struct Color {
        var red = 0.0, green = 0.0, blue = 0.0

        subscript(channel: Int) -> Double {
            channel == 0 ? red : channel == 1 ? green : blue
        }

        func distance(to other: Color) -> Double {
            (red - other.red) * (red - other.red) + (green - other.green) * (green - other.green) + (blue - other.blue) * (blue - other.blue)
        }
    }

    /// Bins that take the same color, with how far their weighted pixels spread around it on each channel.
    private struct Box {
        var bins: [Bin]
        var mean = Color()
        var spread = [0.0, 0.0, 0.0]

        init(_ bins: [Bin]) {
            self.bins = bins
            var total = 0.0
            for bin in bins {
                let color = bin.mean, weight = bin.weight
                total += weight
                mean.red += weight * color.red; mean.green += weight * color.green; mean.blue += weight * color.blue
            }
            if total > 0 { mean = Color(red: mean.red / total, green: mean.green / total, blue: mean.blue / total) }
            for bin in bins {
                let color = bin.mean
                for channel in 0..<3 { spread[channel] += bin.weight * (color[channel] - mean[channel]) * (color[channel] - mean[channel]) }
            }
        }

        var widest: Int { spread.indices.max { spread[$0] < spread[$1] }! }
    }

    private static func bin(_ r: Int, _ g: Int, _ b: Int) -> Int {
        (r >> 3) << 10 | (g >> 3) << 5 | b >> 3
    }

    private static func mean(of bins: [Bin]) -> Color {
        var sum = Bin()
        for bin in bins { sum.count += bin.count; sum.red += bin.red; sum.green += bin.green; sum.blue += bin.blue }
        return sum.count > 0 ? sum.mean : Color()
    }

    /// The colors that stay the closest to the pixels: the box whose pixels spread the most is split at its mean, on the channel where they spread the most,
    /// then each color moves to the mean of the pixels it is the nearest to; pixels nearer to a gray go to the gray, so they do not dull the colors.
    private static func colors(of bins: [Bin], grays: [Color]) -> [Color] {
        guard !bins.isEmpty else { return [] }
        var boxes = [Box(bins)]
        while boxes.count < colors, let index = boxes.indices.filter({ boxes[$0].bins.count > 1 }).max(by: { boxes[$0].spread.max()! < boxes[$1].spread.max()! }) {
            let box = boxes[index], channel = box.widest
            let low = box.bins.filter { $0.mean[channel] <= box.mean[channel] }, high = box.bins.filter { $0.mean[channel] > box.mean[channel] }
            guard !low.isEmpty, !high.isEmpty else { break }
            boxes[index] = Box(low)
            boxes.append(Box(high))
        }
        var colors = boxes.map(\.mean)
        for _ in 0..<refinements {
            var groups = [[Bin]](repeating: [], count: colors.count)
            for (bin, nearest) in zip(bins, nearest(of: bins, in: grays + colors)) where nearest >= grays.count {
                groups[nearest - grays.count].append(bin)
            }
            colors = zip(colors, groups).map { $1.isEmpty ? $0 : mean(of: $1) }
        }
        return colors
    }

    private static func nearest(of bins: [Bin], in colors: [Color]) -> [Int] {
        bins.map { bin in
            let color = bin.mean
            return colors.indices.min { color.distance(to: colors[$0]) < color.distance(to: colors[$1]) }!
        }
    }
}
