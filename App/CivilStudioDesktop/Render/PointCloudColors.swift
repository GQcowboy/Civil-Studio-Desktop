import AppKit
import simd
import CivilCore

enum PointCloudColors {
    /// ACI colour as linear-ish RGBA for the shaders, adjusted for the canvas theme.
    static func aci(_ index: Int) -> SIMD4<Float> {
        let c = ThemeStore.shared.canvas.aci(index).usingColorSpace(.deviceRGB) ?? NSColor.white
        return SIMD4(Float(c.redComponent), Float(c.greenComponent), Float(c.blueComponent), 1)
    }
}

extension simd_double4x4 {
    init(_ m: simd_float4x4) { self.init(columns: (SIMD4<Double>(m.columns.0), SIMD4<Double>(m.columns.1), SIMD4<Double>(m.columns.2), SIMD4<Double>(m.columns.3))) }
}
