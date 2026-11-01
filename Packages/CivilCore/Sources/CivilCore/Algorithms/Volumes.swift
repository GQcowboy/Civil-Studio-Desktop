import Foundation

/// Surface-to-surface volumes by grid sampling, the method behind Civil 3D's
/// Volumes Dashboard "grid volume surface" entries.
public struct VolumeResult: Sendable {
    public var cut: Double
    public var fill: Double
    public var net: Double { fill - cut }
    public var sampledArea: Double
    public var cellSize: Double
}

public enum VolumeCalculator {
    /// Compares `comparison` (proposed) against `base` (existing). Positive
    /// difference where the comparison is higher is fill.
    public static func gridVolume(base: TinSurface, comparison: TinSurface, cellSize requested: Double? = nil) -> VolumeResult? {
        guard let bb = base.bounds, let cb = comparison.bounds else { return nil }
        let minX = max(bb.minX, cb.minX), maxX = min(bb.maxX, cb.maxX)
        let minY = max(bb.minY, cb.minY), maxY = min(bb.maxY, cb.maxY)
        guard maxX > minX, maxY > minY else { return nil }
        let span = max(maxX - minX, maxY - minY)
        let cell = requested ?? max(span / 400, 0.1)
        let qb = SurfaceQuery(surface: base), qc = SurfaceQuery(surface: comparison)
        var cut = 0.0, fill = 0.0, area = 0.0
        var y = minY + cell / 2
        while y < maxY {
            var x = minX + cell / 2
            while x < maxX {
                let p = Point2D(x: x, y: y)
                if let zb = qb.elevation(at: p), let zc = qc.elevation(at: p) {
                    let dz = zc - zb
                    if dz > 0 { fill += dz * cell * cell } else { cut += -dz * cell * cell }
                    area += cell * cell
                }
                x += cell
            }
            y += cell
        }
        return VolumeResult(cut: cut, fill: fill, sampledArea: area, cellSize: cell)
    }
}
