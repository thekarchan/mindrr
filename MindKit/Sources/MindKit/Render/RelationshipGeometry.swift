import CoreGraphics

/// Holds the resolved path and editing points so every surface uses the same attachments.
public struct RelationshipGeometry {
    public let start: CGPoint
    public let end: CGPoint
    public let control1: CGPoint
    public let control2: CGPoint
    public let fromSide: RelationshipSide
    public let toSide: RelationshipSide
    let lineStyle: RelationshipLineStyle

    public var path: CGPath {
        let path = CGMutablePath()
        path.move(to: start)
        if lineStyle == .curve {
            path.addCurve(to: end, control1: control1, control2: control2)
        } else {
            path.addLine(to: end)
        }
        return path
    }

    public var midpoint: CGPoint { point(at: 0.5) }

    func point(at t: CGFloat) -> CGPoint {
        let u = 1 - t
        if lineStyle == .straight {
            return CGPoint(x: u * start.x + t * end.x, y: u * start.y + t * end.y)
        }
        let weights = (u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t)
        return CGPoint(x: weights.0 * start.x + weights.1 * control1.x + weights.2 * control2.x + weights.3 * end.x,
                       y: weights.0 * start.y + weights.1 * control1.y + weights.2 * control2.y + weights.3 * end.y)
    }

    /// Hit-tests a continuous curve so either a dash or a gap can select the connection.
    public func contains(_ point: CGPoint, tolerance: CGFloat) -> Bool {
        let path = path
        guard path.boundingBoxOfPath.insetBy(dx: -tolerance, dy: -tolerance).contains(point) else { return false }
        let hitArea = path.copy(strokingWithWidth: tolerance * 2, lineCap: .round, lineJoin: .round, miterLimit: 1)
        return hitArea.contains(point)
    }

    static func edgePoint(in frame: CGRect, side: RelationshipSide, fraction: CGFloat?) -> CGPoint {
        let fraction = min(max(fraction ?? 0.5, 0), 1)
        switch side {
        case .top: return CGPoint(x: frame.minX + frame.width * fraction, y: frame.minY)
        case .bottom: return CGPoint(x: frame.minX + frame.width * fraction, y: frame.maxY)
        case .left: return CGPoint(x: frame.minX, y: frame.minY + frame.height * fraction)
        case .right: return CGPoint(x: frame.maxX, y: frame.minY + frame.height * fraction)
        }
    }

    /// Projects a pointer onto the nearest edge and stores its proportion instead of an absolute position.
    public static func attachment(nearest point: CGPoint, in frame: CGRect, preferring currentSide: RelationshipSide) -> (side: RelationshipSide, fraction: CGFloat) {
        let distances: [(RelationshipSide, CGFloat)] = [
            (.top, abs(point.y - frame.minY)), (.bottom, abs(point.y - frame.maxY)),
            (.left, abs(point.x - frame.minX)), (.right, abs(point.x - frame.maxX))
        ]
        let side = distances.min { lhs, rhs in
            if lhs.1 == rhs.1 { return lhs.0 == currentSide && rhs.0 != currentSide }
            return lhs.1 < rhs.1
        }?.0 ?? currentSide
        let fraction = (side == .top || side == .bottom)
            ? (point.x - frame.minX) / max(frame.width, 1)
            : (point.y - frame.minY) / max(frame.height, 1)
        return (side, min(max(fraction, 0), 1))
    }

    public static func outwardDirection(for side: RelationshipSide) -> CGVector {
        switch side {
        case .top: return CGVector(dx: 0, dy: -1)
        case .bottom: return CGVector(dx: 0, dy: 1)
        case .left: return CGVector(dx: -1, dy: 0)
        case .right: return CGVector(dx: 1, dy: 0)
        }
    }
}
