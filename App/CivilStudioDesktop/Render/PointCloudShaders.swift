import Foundation

/// Metal shader source for the point cloud renderer, compiled at run time
/// (no Metal toolchain needed at build time). Keep in step with
/// PointCloudRenderer.swift's uniform structs.
enum PointCloudShaderSource {
    static let text = #"""
#include <metal_stdlib>
using namespace metal;

// Point cloud rendering: points are stored as the file's int32 coordinates
// and placed relative to their octree node, so every position stays exact
// until the last float step (see PointCloudRenderer.swift).

struct CloudUniforms {
    float4x4 viewProj;      // camera-relative render space → clip
    float3x3 toRender;      // file-space offset (scaled) → render-space offset
    float2x2 toDrawing2D;   // file-space xy offset (scaled) → drawing-space xy offset
    float3   fileScale;
    float    unitScale;
    float    projFactor;    // pixels per unit at distance 1 (perspective) or pixels per unit (ortho)
    int      colorMode;     // 0 scan, 1 intensity, 2 elevation, 3 classification, 4 single
    int      isOrtho;
    float4   singleColor;
    float2   intensityRange;
    float2   elevationRange;
    float    pointSize;
    float    maxPointSize;
    int      hasCrop;
    int      cropInverted;
    float2   cropOrigin;
    float2   cropSize;
    float2   cropZ;
    int      cropZEnabled;
    int      regionCount;   // manual classification regions in the table (0 = none)
    int      volumeOpCount; // volume operations (volume crops, volume regions, selection tint)
    float3x3 toDrawing3;    // file-space offset (scaled) → drawing-space offset (a tilted cloud mixes plan and elevation)
    float4   sightDepth;    // a parallel 3D view: xyz · render + w = depth along the line of sight, in view heights from what is looked at (xyz 0: looking straight down, depth is -z)
};

// A volume operation: pieces [pieceStart, pieceStart + pieceCount); inside when the last
// containing piece adds. kind 0 = crop (hide when inside == inverted), 1 = classify
// (fromClass or any when -1 → toClass), 2 = highlight (the live point selection).
struct VolumeOp {
    int pieceStart;
    int pieceCount;
    int kind;
    int inverted;
    int fromClass;
    int toClass;
    int pad0;
    int pad1;
};
// A convex piece: planes [planeStart, planeStart + planeCount), each (normal.xyz, offset)
// relative to the crop origin; inside when normal · p ≤ offset for all of them.
struct VolumePiece {
    int planeStart;
    int planeCount;
    int subtract;
    int pad;
};

// A manual classification region: points inside its mask index (and Z range),
// of fromClass (or any class when -1), show as toClass.
struct ClassRegion {
    float2 z;
    int    fromClass;
    int    toClass;
};

struct NodeUniforms {
    int3   originInt;       // file-space integer origin of the node (its cube minimum)
    float3 originRel;       // render-space position of that origin relative to the camera
    float2 originDrawing;   // drawing-space xy of the origin relative to the crop origin
    float  originZ;         // drawing-space elevation of the origin
    float  spacing;         // node point spacing in render units
};

struct PointIn {
    int3   position  [[attribute(0)]];
    uchar4 rgba      [[attribute(1)]];
    ushort intensity [[attribute(2)]];
    uchar  cls       [[attribute(3)]];
    uchar  pad       [[attribute(4)]];
};

struct PointOut {
    float4 position [[position]];
    float  size [[point_size]];
    float4 color;
    float  depth;          // linear view depth (render units)
    float2 cropUV;
    float  zDrawing;
};

static float3 rampColor(float t) {
    // Civil 3D-like elevation ramp: blue → cyan → green → yellow → red.
    t = clamp(t, 0.0, 1.0);
    float3 c0 = float3(0.10, 0.25, 0.85), c1 = float3(0.10, 0.80, 0.90), c2 = float3(0.20, 0.80, 0.25), c3 = float3(0.95, 0.90, 0.20), c4 = float3(0.90, 0.20, 0.15);
    if (t < 0.25) return mix(c0, c1, t / 0.25);
    if (t < 0.5)  return mix(c1, c2, (t - 0.25) / 0.25);
    if (t < 0.75) return mix(c2, c3, (t - 0.5) / 0.25);
    return mix(c3, c4, (t - 0.75) / 0.25);
}

vertex PointOut pointVertex(PointIn in [[stage_in]],
                            constant CloudUniforms &u [[buffer(2)]],
                            constant NodeUniforms &n [[buffer(3)]],
                            constant float4 *classColors [[buffer(4)]],
                            constant ClassRegion *regions [[buffer(5)]],
                            constant VolumeOp *volumeOps [[buffer(6)]],
                            constant VolumePiece *volumePieces [[buffer(7)]],
                            constant float4 *volumePlanes [[buffer(8)]],
                            texture2d<uint> regionMask [[texture(0)]]) {
    PointOut out;
    int3 d = in.position - n.originInt;                 // exact integer offset within the node
    float3 local = float3(d) * u.fileScale;             // file units, small numbers
    float3 inDrawing = u.toDrawing3 * local;            // the point's offset from its node's origin, in the drawing
    float2 cropUV = (n.originDrawing + inDrawing.xy) / u.cropSize;
    float zDrawing = n.originZ + inDrawing.z;
    // Manual classification regions override the file's class.
    uint cls = in.cls;
    if (u.regionCount > 0 && all(cropUV >= 0.0) && all(cropUV < 1.0)) {
        uint2 texel = uint2(cropUV.x * float(regionMask.get_width()), (1.0 - cropUV.y) * float(regionMask.get_height()));
        uint ri = regionMask.read(texel).r;
        if (ri > 0 && int(ri) <= u.regionCount) {
            ClassRegion r = regions[ri - 1];
            if (zDrawing >= r.z.x && zDrawing <= r.z.y && (r.fromClass < 0 || r.fromClass == int(in.cls))) cls = uint(r.toClass);
        }
    }
    // Volume operations: selected pieces as crops, classifications and the live highlight.
    bool volumeHidden = false, highlighted = false;
    if (u.volumeOpCount > 0) {
        float3 pd = float3(cropUV * u.cropSize, zDrawing);     // drawing space relative to the crop origin
        for (int oi = 0; oi < u.volumeOpCount; oi++) {
            VolumeOp op = volumeOps[oi];
            bool inside = false;
            for (int pi = 0; pi < op.pieceCount; pi++) {
                VolumePiece pc = volumePieces[op.pieceStart + pi];
                bool inPiece = pc.planeCount > 0;
                for (int k = 0; k < pc.planeCount && inPiece; k++) {
                    float4 pl = volumePlanes[pc.planeStart + k];
                    if (dot(pl.xyz, pd) > pl.w) inPiece = false;
                }
                if (inPiece) inside = (pc.subtract == 0);
            }
            if (op.kind == 0) { if (inside == (op.inverted != 0)) volumeHidden = true; }
            else if (op.kind == 1) { if (inside && (op.fromClass < 0 || op.fromClass == int(cls))) cls = uint(op.toClass); }
            else if (inside) highlighted = true;
        }
    }
    float3 render = n.originRel + u.toRender * local;    // camera-relative render space
    float4 clip = u.viewProj * float4(render, 1.0);
    out.position = clip;
    // The depth the eye-dome shading compares. In perspective, the distance from the eye. In a parallel view
    // there is no eye to be far from: depth is measured along the line of sight, whichever way the view is
    // turned, and given as a power of two so that the shading (which compares logarithms) goes by how far
    // apart two points are in depth against the height of the view, the same all over the picture.
    float depth;
    if (!u.isOrtho) depth = length(render);
    else if (dot(u.sightDepth.xyz, u.sightDepth.xyz) > 0.0) depth = exp2(clamp(dot(render, u.sightDepth.xyz) + u.sightDepth.w, -100.0, 100.0));
    else depth = -render.z;
    out.depth = depth;
    // Adaptive size: fill the node's spacing on screen, between pointSize and maxPointSize pixels.
    float px = u.isOrtho ? n.spacing * u.projFactor : n.spacing * u.projFactor / max(depth, 1e-3);
    out.size = clamp(px * 1.3, u.pointSize, u.maxPointSize);

    float4 color;
    switch (u.colorMode) {
        case 1: {
            float t = (float(in.intensity) - u.intensityRange.x) / max(u.intensityRange.y - u.intensityRange.x, 1.0);
            t = clamp(t, 0.0, 1.0);
            color = float4(t, t, t, 1.0);
            break;
        }
        case 2: {
            float z = zDrawing;
            float t = (z - u.elevationRange.x) / max(u.elevationRange.y - u.elevationRange.x, 1e-6);
            color = float4(rampColor(t), 1.0);
            break;
        }
        case 3: color = classColors[cls]; break;
        case 4: color = u.singleColor; break;
        default: color = float4(in.rgba) / 255.0; break;
    }
    if (highlighted) color = float4(mix(color.rgb, float3(0.2, 0.55, 1.0), 0.75), 1.0);
    // Hidden classes carry alpha 0 in the class table; volume crops hide the same way.
    if (classColors[cls].a == 0.0 || volumeHidden) { color.a = 0.0; out.size = 0.0; out.position = float4(2, 2, 2, 1); }
    out.color = color;
    out.cropUV = cropUV;
    out.zDrawing = zDrawing;
    return out;
}

struct PointFragOut {
    float4 color [[color(0)]];
    float  depth [[color(1)]];
};

fragment PointFragOut pointFragment(PointOut in [[stage_in]],
                                    float2 pc [[point_coord]],
                                    constant CloudUniforms &u [[buffer(2)]],
                                    texture2d<float> cropMask [[texture(0)]]) {
    float2 c = pc - 0.5;
    if (dot(c, c) > 0.25) discard_fragment();          // round points
    if (u.hasCrop) {
        float inside = 0.0;
        if (all(in.cropUV >= 0.0) && all(in.cropUV <= 1.0)) {
            constexpr sampler s(coord::normalized, filter::nearest, address::clamp_to_zero);
            inside = cropMask.sample(s, float2(in.cropUV.x, 1.0 - in.cropUV.y)).r;
        }
        if ((inside > 0.5) == (u.cropInverted != 0)) discard_fragment();
    }
    if (u.cropZEnabled && (in.zDrawing < u.cropZ.x || in.zDrawing > u.cropZ.y)) discard_fragment();
    PointFragOut o;
    o.color = float4(in.color.rgb, 1.0);
    o.depth = in.depth;
    return o;
}

// MARK: - Full-screen passes

struct ScreenOut {
    float4 position [[position]];
    float2 uv;
};

vertex ScreenOut fullscreenVertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid == 1) ? 3.0 : -1.0, (vid == 2) ? 3.0 : -1.0);
    ScreenOut o;
    o.position = float4(p, 0.0, 1.0);
    o.uv = float2((p.x + 1.0) * 0.5, 1.0 - (p.y + 1.0) * 0.5);
    return o;
}

struct EdlUniforms {
    float2 texelSize;
    float  radius;
    float  strength;
    int    enabled;
    int    pad0, pad1, pad2;
};

/// Eye-Dome Lighting (Boucheny 2009): darken a pixel by how much nearer its
/// ring neighbours are, using log depth; needs no normals.
fragment float4 edlFragment(ScreenOut in [[stage_in]],
                            texture2d<float> color [[texture(0)]],
                            texture2d<float> depthTex [[texture(1)]],
                            constant EdlUniforms &e [[buffer(0)]]) {
    constexpr sampler s(coord::normalized, filter::nearest, address::clamp_to_edge);
    float4 c = color.sample(s, in.uv);
    float d = depthTex.sample(s, in.uv).r;
    if (d <= 0.0) return float4(0.0);                   // no point here
    if (!e.enabled) return float4(c.rgb, 1.0);
    float ld = log2(d);
    float sum = 0.0;
    const float2 dirs[8] = { float2(1,0), float2(0.7071,0.7071), float2(0,1), float2(-0.7071,0.7071), float2(-1,0), float2(-0.7071,-0.7071), float2(0,-1), float2(0.7071,-0.7071) };
    for (int i = 0; i < 8; i++) {
        float dn = depthTex.sample(s, in.uv + dirs[i] * e.texelSize * e.radius).r;
        if (dn <= 0.0) continue;                        // background neighbours do not shade
        sum += max(0.0, ld - log2(dn));
    }
    float response = sum / 8.0;
    float shade = exp(-response * 300.0 * e.strength);
    return float4(c.rgb * shade, 1.0);
}

struct CompositeOut {
    float4 color [[color(0)]];
    float  depth [[depth(any)]];
};

/// Draws the point cloud image into SceneKit's pass, writing its depth so the
/// CAD geometry occludes and is occluded correctly.
fragment CompositeOut compositeFragment(ScreenOut in [[stage_in]],
                                        texture2d<float> color [[texture(0)]],
                                        texture2d<float> ndcDepth [[texture(1)]]) {
    constexpr sampler s(coord::normalized, filter::nearest, address::clamp_to_edge);
    float4 c = color.sample(s, in.uv);
    if (c.a <= 0.0) discard_fragment();
    CompositeOut o;
    o.color = float4(c.rgb, 1.0);
    o.depth = ndcDepth.sample(s, in.uv).r;
    return o;
}
"""#
}
