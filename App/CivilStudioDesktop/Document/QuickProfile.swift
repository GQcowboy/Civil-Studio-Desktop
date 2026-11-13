import Foundation
import CivilCore

/// A quick profile (Civil 3D's CreateQuickProfile): surfaces and point cloud
/// points sampled along a drawn or picked path, shown in the profile view
/// until it is closed. Temporary: not saved with the drawing.
struct QuickProfile {
    struct SurfaceLine {
        var id: UUID
        var name: String
        /// Runs of (distance along the path, elevation), split where the surface has no data.
        var runs: [[SectionSample]]
    }
    struct CloudPoint {
        var offset: Double
        var z: Double
        var rgb: (UInt8, UInt8, UInt8)
        var cls: Int
    }

    var path: PolylinePath
    /// Slab thickness the cloud points were taken from (drawing units).
    var thickness: Double
    var surfaces: [SurfaceLine]
    var cloud: [CloudPoint]
    /// Cloud colour per point when the clouds colour by classification; nil = scan colour.
    var cloudByClass: Bool
    var created = Date()

    var length: Double { path.length }

    var elevationRange: ClosedRange<Double>? {
        var zs: [Double] = surfaces.flatMap { $0.runs.flatMap { $0.map(\.elevation) } }
        zs += cloud.map(\.z)
        guard let lo = zs.min(), let hi = zs.max() else { return nil }
        return lo...max(hi, lo + 0.01)
    }

    /// Elevation of each surface at a distance along the path (linear between samples).
    func elevations(at s: Double) -> [(String, Double)] {
        var out: [(String, Double)] = []
        for line in surfaces {
            for run in line.runs {
                guard let first = run.first, let last = run.last, s >= first.offset - 1e-9, s <= last.offset + 1e-9 else { continue }
                var i = 0
                while i < run.count - 2, run[i + 1].offset < s { i += 1 }
                let a = run[i], b = run[min(i + 1, run.count - 1)]
                let t = b.offset > a.offset ? (s - a.offset) / (b.offset - a.offset) : 0
                out.append((line.name, a.elevation + (b.elevation - a.elevation) * max(0, min(1, t))))
                break
            }
        }
        return out
    }
}

enum QuickProfileBuilder {
    /// Samples every surface (visible layers aside: all surfaces) every
    /// length/600 along the path and the loaded clouds in a slab of
    /// `thickness` either side of each leg.
    static func make(path: PolylinePath, thickness: Double, document: ProjectDocument) -> QuickProfile {
        let p = document.project
        let interval = max(path.length / 600, 0.05)
        var lines: [QuickProfile.SurfaceLine] = []
        for s in p.surfaces where !p.isHidden(s.id) {
            let runs = QuickProfileGeometry.samples(path: path, surface: document.cache.query(for: s), interval: interval)
            if !runs.isEmpty { lines.append(QuickProfile.SurfaceLine(id: s.id, name: s.name, runs: runs)) }
        }
        var cloud: [QuickProfile.CloudPoint] = []
        var byClass = false
        let hidden = document.hiddenRefs
        for (c, _) in document.pointClouds.visible() where !hidden.contains(.pointCloud(c.id)) {
            if c.style.colorMode == .classification { byClass = true }
            for i in 0..<(path.points.count - 1) {
                let a = path.points[i], b = path.points[i + 1]
                let base = path.stations[i]
                for pt in document.pointClouds.sectionPoints(in: c, from: a, to: b, halfWidth: thickness / 2, limit: 200_000) {
                    cloud.append(QuickProfile.CloudPoint(offset: base + pt.offset, z: pt.z, rgb: pt.rgb, cls: pt.cls))
                }
            }
        }
        return QuickProfile(path: path, thickness: thickness, surfaces: lines, cloud: cloud, cloudByClass: byClass)
    }
}
