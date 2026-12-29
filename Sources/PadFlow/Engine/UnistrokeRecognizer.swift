import CoreGraphics
import Foundation

/// Pure Swift implementation of the $1 Unistroke Recognizer (Wobbrock, Wilson, & Li, 2007).
/// Supports multi-sample enrollment (e.g., 3 drawings per shape), collision checks,
/// and strict confidence thresholding so unknown strokes do nothing rather than guess.
public struct ShapeTemplate: Codable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var actionID: String
    /// Each entry is a normalized N-point resampled stroke (3+ samples recommended).
    public var normalizedSamples: [[CGPoint]]

    public init(id: UUID = UUID(), name: String, actionID: String, normalizedSamples: [[CGPoint]]) {
        self.id = id
        self.name = name
        self.actionID = actionID
        self.normalizedSamples = normalizedSamples
    }
}

public struct RecognitionMatch: Sendable {
    public let template: ShapeTemplate
    public let score: Double  // 0.0 ... 1.0
}

public struct UnistrokeRecognizer: Sendable {
    public static let sampleCount = 64
    public static let squareSize: Double = 250.0
    public static let angleRange: Double = 45.0 * .pi / 180.0
    public static let anglePrecision: Double = 2.0 * .pi / 180.0
    private static let phi: Double = 0.5 * (-1.0 + sqrt(5.0)) // Golden Ratio

    public var minimumScore: Double
    public var collisionThreshold: Double

    public init(minimumScore: Double = 0.80, collisionThreshold: Double = 0.85) {
        self.minimumScore = minimumScore
        self.collisionThreshold = collisionThreshold
    }

    // MARK: - Public API

    /// Normalizes a raw stroke (in trackpad 0...1 coordinates) for storage or matching.
    public func normalize(_ rawPoints: [CGPoint]) -> [CGPoint]? {
        guard rawPoints.count >= 6, pathLength(rawPoints) >= 0.05 else { return nil }
        var pts = resample(rawPoints, n: Self.sampleCount)
        let radians = indicativeAngle(pts)
        pts = rotateBy(pts, radians: -radians)
        pts = scaleTo(pts, size: Self.squareSize)
        pts = translateTo(pts, target: .zero)
        return pts
    }

    /// Recognizes a drawn stroke against all templates. Returns nil if below minimumScore.
    public func recognize(_ rawPoints: [CGPoint], templates: [ShapeTemplate]) -> RecognitionMatch? {
        guard let candidate = normalize(rawPoints), !templates.isEmpty else { return nil }

        let halfDiagonal = 0.5 * sqrt(Self.squareSize * Self.squareSize * 2.0)
        var bestDistance = Double.infinity
        var bestTemplate: ShapeTemplate?

        for template in templates {
            for sample in template.normalizedSamples {
                let d = distanceAtBestAngle(
                    candidate,
                    template: sample,
                    fromAngle: -Self.angleRange,
                    toAngle: Self.angleRange,
                    threshold: Self.anglePrecision
                )
                if d < bestDistance {
                    bestDistance = d
                    bestTemplate = template
                }
            }
        }

        guard let winner = bestTemplate else { return nil }
        let score = max(0.0, 1.0 - (bestDistance / halfDiagonal))
        return score >= minimumScore ? RecognitionMatch(template: winner, score: score) : nil
    }

    /// Checks whether a newly trained set of 3 raw strokes collides with an existing template.
    public func detectCollision(
        newRawSamples: [[CGPoint]],
        existingTemplates: [ShapeTemplate]
    ) -> RecognitionMatch? {
        for raw in newRawSamples {
            if let match = recognize(raw, templates: existingTemplates),
               match.score >= collisionThreshold {
                return match
            }
        }
        return nil
    }

    // MARK: - $1 Geometry Steps

    private func resample(_ points: [CGPoint], n: Int) -> [CGPoint] {
        let interval = pathLength(points) / Double(n - 1)
        var accumulated = 0.0
        var src = points
        var output = [src[0]]
        var i = 1

        while i < src.count {
            let d = distance(src[i - 1], src[i])
            if (accumulated + d) >= interval && d > 0 {
                let t = (interval - accumulated) / d
                let qx = src[i - 1].x + t * (src[i].x - src[i - 1].x)
                let qy = src[i - 1].y + t * (src[i].y - src[i - 1].y)
                let q = CGPoint(x: qx, y: qy)
                output.append(q)
                src.insert(q, at: i)
                accumulated = 0.0
            } else {
                accumulated += d
            }
            i += 1
        }

        while output.count < n {
            output.append(src.last!)
        }
        return output
    }

    private func indicativeAngle(_ points: [CGPoint]) -> Double {
        let c = centroid(points)
        return atan2(c.y - points[0].y, c.x - points[0].x)
    }

    private func rotateBy(_ points: [CGPoint], radians: Double) -> [CGPoint] {
        let c = centroid(points)
        let cosA = cos(radians)
        let sinA = sin(radians)
        return points.map { p in
            let dx = p.x - c.x
            let dy = p.y - c.y
            return CGPoint(
                x: dx * cosA - dy * sinA + c.x,
                y: dx * sinA + dy * cosA + c.y
            )
        }
    }

    private func scaleTo(_ points: [CGPoint], size: Double) -> [CGPoint] {
        let box = boundingBox(points)
        // Guard against 1D straight lines (e.g. swipe up/down/left/right) collapsing width or height to 0.
        let safeW = max(box.width, 1e-4)
        let safeH = max(box.height, 1e-4)
        return points.map { p in
            CGPoint(x: p.x * (size / safeW), y: p.y * (size / safeH))
        }
    }

    private func translateTo(_ points: [CGPoint], target: CGPoint) -> [CGPoint] {
        let c = centroid(points)
        return points.map { CGPoint(x: $0.x + target.x - c.x, y: $0.y + target.y - c.y) }
    }

    private func distanceAtBestAngle(
        _ points: [CGPoint],
        template: [CGPoint],
        fromAngle: Double,
        toAngle: Double,
        threshold: Double
    ) -> Double {
        var a = fromAngle
        var b = toAngle
        var x1 = Self.phi * a + (1.0 - Self.phi) * b
        var f1 = distanceAtAngle(points, template: template, radians: x1)
        var x2 = (1.0 - Self.phi) * a + Self.phi * b
        var f2 = distanceAtAngle(points, template: template, radians: x2)

        while abs(b - a) > threshold {
            if f1 < f2 {
                b = x2
                x2 = x1
                f2 = f1
                x1 = Self.phi * a + (1.0 - Self.phi) * b
                f1 = distanceAtAngle(points, template: template, radians: x1)
            } else {
                a = x1
                x1 = x2
                f1 = f2
                x2 = (1.0 - Self.phi) * a + Self.phi * b
                f2 = distanceAtAngle(points, template: template, radians: x2)
            }
        }
        return min(f1, f2)
    }

    private func distanceAtAngle(_ points: [CGPoint], template: [CGPoint], radians: Double) -> Double {
        let rotated = rotateBy(points, radians: radians)
        return pathDistance(rotated, template)
    }

    private func pathDistance(_ a: [CGPoint], _ b: [CGPoint]) -> Double {
        let count = min(a.count, b.count)
        guard count > 0 else { return .infinity }
        var total = 0.0
        for i in 0..<count {
            total += distance(a[i], b[i])
        }
        return total / Double(count)
    }

    private func pathLength(_ points: [CGPoint]) -> Double {
        guard points.count > 1 else { return 0 }
        var total = 0.0
        for i in 1..<points.count {
            total += distance(points[i - 1], points[i])
        }
        return total
    }

    private func centroid(_ points: [CGPoint]) -> CGPoint {
        var sx = 0.0, sy = 0.0
        for p in points { sx += p.x; sy += p.y }
        let n = Double(points.count)
        return CGPoint(x: sx / n, y: sy / n)
    }

    private func boundingBox(_ points: [CGPoint]) -> CGRect {
        var minX = Double.infinity, maxX = -Double.infinity
        var minY = Double.infinity, maxY = -Double.infinity
        for p in points {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
        hypot(a.x - b.x, a.y - b.y)
    }
}
