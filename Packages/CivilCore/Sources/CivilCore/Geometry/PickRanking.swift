import Foundation

/// Which of the objects under a click is meant. The nearest one is the wrong answer where a line ends on a
/// survey point: the line is exactly under the click (distance 0) wherever the point is, so the point could
/// never be picked. A point, a structure or any other object that is one spot of the drawing can only be
/// picked there, while a line can be picked anywhere along it: so within reach of its spot, the spot wins.
public enum PickRanking {
    public enum Kind: Sendable {
        /// An object that is one spot: a survey point, a structure, a point entity.
        case spot
        /// Linework and text: picked by how near the click is.
        case line
        /// What lies under the drawing (a reference, a PDF sheet, a point cloud): after everything of the drawing's.
        case underlay
    }

    public struct Candidate<Ref> {
        public var ref: Ref
        public var distance: Double
        public var kind: Kind
        public init(_ ref: Ref, distance: Double, kind: Kind) { self.ref = ref; self.distance = distance; self.kind = kind }
    }

    /// The share of the pick tolerance within which a spot wins over a line passing nearer.
    public static let spotReach = 0.75

    /// Everything within `tolerance`, the one a click means first: spots within reach by distance, then
    /// linework and the remaining spots by distance, then underlays. Equal candidates keep their order.
    public static func ranked<Ref>(_ candidates: [Candidate<Ref>], tolerance: Double) -> [Ref] {
        func tier(_ c: Candidate<Ref>) -> Int {
            switch c.kind {
            case .spot: return c.distance <= tolerance * spotReach ? 0 : 1
            case .line: return 1
            case .underlay: return 2
            }
        }
        return candidates.enumerated()
            .filter { $0.element.distance < tolerance }
            .sorted { a, b in
                let ta = tier(a.element), tb = tier(b.element)
                if ta != tb { return ta < tb }
                if a.element.distance != b.element.distance { return a.element.distance < b.element.distance }
                return a.offset < b.offset
            }
            .map(\.element.ref)
    }

    /// The nearest candidate within `tolerance`, the first of equals: what a command that asks for one
    /// object of a kind it names itself (a line to trim, a pipe to edit) is given.
    public static func nearest<Ref>(_ candidates: [Candidate<Ref>], tolerance: Double) -> Ref? {
        var best: Candidate<Ref>?
        for c in candidates where c.distance < tolerance && (best == nil || c.distance < best!.distance) { best = c }
        return best?.ref
    }
}
