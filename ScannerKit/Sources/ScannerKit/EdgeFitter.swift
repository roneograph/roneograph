import CoreGraphics
import Foundation

/// Puts the corners of a detected page where the straight edges of its paper meet.
/// Vision places each corner on the paper it sees, so a torn or folded corner pulls its corner inward and the crop cuts across the page.
/// A side whose edge is not found, or curls, keeps the detected side.
struct EdgeFitter {
    /// The long side, in pixels, the distances below are measured on.
    static let longSide: CGFloat = 1600

    private let luminance: [Float]
    private let width: Int
    private let height: Int

    private let spacing = 6.0
    /// How far from the detected side an edge is looked for, as a fraction of the long side.
    private let band = 0.05
    private let inside = 4
    /// Wider than `inside`, so a thin printed line near the margin, with paper behind it, does not count as the paper's edge.
    private let outside = 12
    /// Up to there the background must stay darker than the paper too, so a logo or a bold line on the paper does not count as its edge.
    private let farOutside = 30
    private let minimumStep: Float = 0.06
    private let inlierDistance = 1.5
    /// How many lines through two candidates, picked at random, are tried on each side.
    private let hypotheses = 300
    /// The share of the side's samples, but those where a piece of the paper is missing, that must have an edge on the line.
    private let minimumInliers = 0.6
    /// The share of all the side's samples that must have an edge on the line.
    private let minimumSupport = 0.4
    /// How far from the line, in pixels, the paper's edge must go right where a piece of paper is missing.
    private let tearDepth = 10.0
    /// One end of the side found must stay this close to the detected side: a line far from both ends is another object.
    private let maximumEndDistance = 15.0
    private let curlDistance = 3.0
    /// The longest run of samples whose paper goes beyond the line but not beyond the detected side, as a fraction of the side's samples:
    /// longer, the edge curls and the detected side keeps more paper.
    private let maximumCurl = 0.05
    /// The part of a side, at each end, where a slightly curled corner is ignored.
    private let cornerZone = 0.1

    /// `luminance` from 0 to 1, row 0 at the top.
    init(luminance: [Float], width: Int, height: Int) {
        precondition(luminance.count == width * height)
        self.luminance = luminance
        self.width = width
        self.height = height
    }

    func fit(_ quad: Quad) -> Quad {
        let size = Point(Double(width), Double(height))
        let corners = quad.corners.map { Point(Double($0.x), Double($0.y)) * size }
        let lines = (0..<4).map { i in
            let a = corners[i], b = corners[(i + 1) % 4]
            return edge(from: a, to: b) ?? Line(point: a, direction: normalized(b - a))
        }
        var fitted: [Point] = []
        for i in 0..<4 {
            guard let corner = lines[(i + 3) % 4].intersection(with: lines[i]),
                  corner.x >= -1, corner.y >= -1, corner.x <= size.x + 1, corner.y <= size.y + 1 else { return quad }
            fitted.append(corner / size)
        }
        let result = Quad(corners: fitted.map { CGPoint(x: $0.x, y: $0.y) })
        return result.isConvex ? result : quad
    }

    /// The line of the paper's edge along the detected side from `a` to `b`, corners turning clockwise.
    private func edge(from a: Point, to b: Point) -> Line? {
        let side = b - a
        let length = (side * side).sum().squareRoot()
        guard length > 4 * spacing else { return nil }
        let outward = Point(side.y, -side.x) / length
        let samples = edgeCandidates(from: a, along: side / length, length: length, outward: outward)
        guard let (line, inliers) = fitLine(samples), inliers >= 8, Double(inliers) >= minimumSupport * Double(samples.count) else { return nil }

        var normal = Point(-line.direction.y, line.direction.x)
        if dot(normal, outward) < 0 { normal = -normal }
        let torn = tornSamples(along: line, normal: normal, from: a, direction: side / length, samples: samples)
        guard Double(inliers) >= minimumInliers * Double(samples.count - torn) else { return nil }
        guard min(abs(dot(a - line.point, normal)), abs(dot(b - line.point, normal))) <= maximumEndDistance else { return nil }
        var curl = 0, run = 0
        for candidates in samples {
            let nearest = candidates.min { abs(dot($0 - line.point, normal)) < abs(dot($1 - line.point, normal)) }
            let curled = nearest.map { p in
                let along = dot(p - a, side) / (length * length)
                return along > cornerZone && along < 1 - cornerZone && dot(p - line.point, normal) > curlDistance && dot(p - a, outward) <= curlDistance
            } ?? false
            run = curled ? run + 1 : 0
            curl = max(curl, run)
        }
        return Double(curl) <= maximumCurl * Double(samples.count) ? line : nil
    }

    /// The samples at one end of the side where the line runs over the background because a piece of the paper is missing:
    /// none has an edge on the line, and the paper's edge leaves the line steeply, unlike an edge that only bows or drifts away from it.
    private func tornSamples(along line: Line, normal: Point, from a: Point, direction: Point, samples: [[Point]]) -> Int {
        func mean(_ point: Point, _ offsets: ClosedRange<Int>) -> Float {
            offsets.reduce(0) { $0 + sample(point + normal * Double($1)) } / Float(offsets.count)
        }
        let rows = samples.enumerated().map { index, candidates in
            let base = a + direction * (spacing * Double(index + 1))
            let onLine = base - normal * dot(base - line.point, normal)
            let distances = candidates.map { dot($0 - line.point, normal) }
            return (
                supported: distances.contains { abs($0) < inlierDistance },
                inside: mean(onLine, -8 ... -2),
                outside: mean(onLine, 4 ... 12),
                depth: distances.filter { $0 < 0 }.map { -$0 }.min() ?? .infinity
            )
        }
        let supported = rows.filter(\.supported)
        guard supported.count >= 2 else { return 0 }
        let threshold = (median(supported.map(\.inside)) + median(supported.map(\.outside))) / 2
        func run(_ order: [Int]) -> Int {
            let missing = Array(order.prefix { !rows[$0].supported && rows[$0].inside < threshold })
            guard let deepest = missing.suffix(3).map({ rows[$0].depth }).max(), deepest >= tearDepth else { return 0 }
            return missing.count
        }
        return max(run(Array(rows.indices)), run(rows.indices.reversed()))
    }

    /// Across the side every `spacing` pixels, every drop from paper to background.
    private func edgeCandidates(from a: Point, along direction: Point, length: Double, outward: Point) -> [[Point]] {
        let reach = band * Double(max(width, height))
        let offsets = Array(stride(from: -reach - Double(inside), to: reach + Double(farOutside) + 2, by: 1))
        let indices = Array(inside..<(offsets.count - farOutside - 1))
        var samples: [[Point]] = []
        var prefix = [Float](repeating: 0, count: offsets.count + 1)
        for t in stride(from: spacing, to: length - spacing, by: spacing) {
            let base = a + direction * t
            for (i, offset) in offsets.enumerated() {
                prefix[i + 1] = prefix[i] + sample(base + outward * offset)
            }
            let steps = indices.map { i in
                let paper = (prefix[i] - prefix[i - inside]) / Float(inside)
                let near = (prefix[i + 1 + outside] - prefix[i + 1]) / Float(outside)
                let far = (prefix[i + 1 + farOutside] - prefix[i + 1 + outside]) / Float(farOutside - outside)
                return paper - far >= minimumStep ? paper - near : 0
            }
            samples.append(indices.indices.compactMap { k in
                guard steps[k] >= minimumStep, k == 0 || steps[k] >= steps[k - 1], k == steps.count - 1 || steps[k] >= steps[k + 1] else { return nil }
                return base + outward * offsets[indices[k]]
            })
        }
        return samples
    }

    /// The line on which the most samples have a candidate, refined on those candidates, and their number.
    private func fitLine(_ samples: [[Point]]) -> (Line, Int)? {
        func support(of line: Line) -> [Point] {
            let normal = Point(-line.direction.y, line.direction.x)
            return samples.compactMap { candidates in
                candidates.map { (point: $0, distance: abs(dot($0 - line.point, normal))) }
                    .filter { $0.distance < inlierDistance }
                    .min { $0.distance < $1.distance }?.point
            }
        }
        let all = samples.enumerated().flatMap { index, candidates in candidates.map { (index, $0) } }
        guard all.count >= 2 else { return nil }
        var random = SplitMix(seed: 0)
        var best: [Point] = []
        for _ in 0..<hypotheses {
            let first = all[Int.random(in: 0..<all.count, using: &random)], second = all[Int.random(in: 0..<all.count, using: &random)]
            let d = second.1 - first.1
            guard first.0 != second.0, dot(d, d) >= 100 else { continue }
            let fitting = support(of: Line(point: first.1, direction: normalized(d)))
            if fitting.count > best.count { best = fitting }
        }
        guard best.count >= 2 else { return nil }
        var line = Line(through: best)
        for _ in 0..<2 {
            let fitting = support(of: line)
            guard fitting.count >= 2 else { break }
            line = Line(through: fitting)
        }
        return (line, support(of: line).count)
    }

    /// Bilinear, with pixel centers at half pixels and the edges repeated.
    private func sample(_ p: Point) -> Float {
        let x = min(max(p.x - 0.5, 0), Double(width - 1)), y = min(max(p.y - 0.5, 0), Double(height - 1))
        let x0 = Int(x), y0 = Int(y)
        let x1 = min(x0 + 1, width - 1), y1 = min(y0 + 1, height - 1)
        let fx = Float(x - Double(x0)), fy = Float(y - Double(y0))
        let top = luminance[y0 * width + x0] * (1 - fx) + luminance[y0 * width + x1] * fx
        let bottom = luminance[y1 * width + x0] * (1 - fx) + luminance[y1 * width + x1] * fx
        return top * (1 - fy) + bottom * fy
    }
}

private typealias Point = SIMD2<Double>

private func median(_ values: [Float]) -> Float {
    let sorted = values.sorted()
    return sorted.count % 2 == 1 ? sorted[sorted.count / 2] : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
}

private func dot(_ a: Point, _ b: Point) -> Double { (a * b).sum() }

private func normalized(_ v: Point) -> Point { v / dot(v, v).squareRoot() }

private struct Line {
    var point: Point
    var direction: Point

    init(point: Point, direction: Point) {
        self.point = point
        self.direction = direction
    }

    /// The total least squares line.
    init(through points: [Point]) {
        let center = points.reduce(Point.zero, +) / Double(points.count)
        var xx = 0.0, xy = 0.0, yy = 0.0
        for p in points {
            let d = p - center
            xx += d.x * d.x
            xy += d.x * d.y
            yy += d.y * d.y
        }
        let angle = 0.5 * atan2(2 * xy, xx - yy)
        self.init(point: center, direction: Point(cos(angle), sin(angle)))
    }

    func intersection(with other: Line) -> Point? {
        let cross = direction.x * other.direction.y - direction.y * other.direction.x
        guard abs(cross) > 1e-6 else { return nil }
        let d = other.point - point
        let t = (d.x * other.direction.y - d.y * other.direction.x) / cross
        return point + direction * t
    }
}

/// Random numbers that are the same on every run, so a page is always cropped the same way.
private struct SplitMix: RandomNumberGenerator {
    var seed: UInt64

    mutating func next() -> UInt64 {
        seed &+= 0x9E37_79B9_7F4A_7C15
        var z = seed
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
