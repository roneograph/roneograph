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
    private let minimumInliers = 0.6
    /// One end of the side found must stay this close to the detected side: a line far from both ends is another object.
    private let maximumEndDistance = 15.0
    private let curlDistance = 3.0
    /// The longest run of points beyond the line, as a fraction of the side's samples, that does not count as a curl.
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
        let (points, samples) = edgePoints(from: a, along: side / length, length: length, outward: outward)
        guard let (line, inliers) = fitLine(points), inliers >= 8, Double(inliers) >= minimumInliers * Double(samples) else { return nil }

        var normal = Point(-line.direction.y, line.direction.x)
        if dot(normal, outward) < 0 { normal = -normal }
        guard min(abs(dot(a - line.point, normal)), abs(dot(b - line.point, normal))) <= maximumEndDistance else { return nil }
        var curl = 0, run = 0
        for p in points {
            let along = dot(p - a, side) / (length * length)
            run = along > cornerZone && along < 1 - cornerZone && dot(p - line.point, normal) > curlDistance ? run + 1 : 0
            curl = max(curl, run)
        }
        return Double(curl) <= maximumCurl * Double(samples) ? line : nil
    }

    /// Across the side every `spacing` pixels, the drop from paper to background nearest to the side.
    private func edgePoints(from a: Point, along direction: Point, length: Double, outward: Point) -> (points: [Point], samples: Int) {
        let reach = band * Double(max(width, height))
        let offsets = Array(stride(from: -reach - Double(inside), to: reach + Double(farOutside) + 2, by: 1))
        var points: [Point] = []
        var samples = 0
        var prefix = [Float](repeating: 0, count: offsets.count + 1)
        for t in stride(from: spacing, to: length - spacing, by: spacing) {
            samples += 1
            let base = a + direction * t
            for (i, offset) in offsets.enumerated() {
                prefix[i + 1] = prefix[i] + sample(base + outward * offset)
            }
            let candidates = Array(inside..<(offsets.count - farOutside - 1))
            let steps = candidates.map { i in
                let paper = (prefix[i] - prefix[i - inside]) / Float(inside)
                let near = (prefix[i + 1 + outside] - prefix[i + 1]) / Float(outside)
                let far = (prefix[i + 1 + farOutside] - prefix[i + 1 + outside]) / Float(farOutside - outside)
                return paper - far >= minimumStep ? paper - near : 0
            }
            var nearest: Double?
            for (k, i) in candidates.enumerated() where steps[k] >= minimumStep
                && (k == 0 || steps[k] >= steps[k - 1]) && (k == steps.count - 1 || steps[k] >= steps[k + 1])
                && abs(offsets[i]) < abs(nearest ?? .infinity) {
                nearest = offsets[i]
            }
            if let nearest { points.append(base + outward * nearest) }
        }
        return (points, samples)
    }

    /// The line through the most points, refined on them.
    private func fitLine(_ points: [Point]) -> (Line, Int)? {
        guard points.count >= 2 else { return nil }
        func inliers(of line: Line) -> [Point] {
            let normal = Point(-line.direction.y, line.direction.x)
            return points.filter { abs(dot($0 - line.point, normal)) < inlierDistance }
        }
        let step = max(1, points.count / 40)
        var best: [Point] = []
        for i in stride(from: 0, to: points.count, by: step) {
            for j in stride(from: i + step, to: points.count, by: step) {
                let d = points[j] - points[i]
                guard dot(d, d) >= 100 else { continue }
                let fitting = inliers(of: Line(point: points[i], direction: normalized(d)))
                if fitting.count > best.count { best = fitting }
            }
        }
        guard best.count >= 2 else { return nil }
        var line = Line(through: best)
        for _ in 0..<2 {
            let fitting = inliers(of: line)
            guard fitting.count >= 2 else { break }
            line = Line(through: fitting)
        }
        return (line, inliers(of: line).count)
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
