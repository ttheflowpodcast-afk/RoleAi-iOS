#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Only the monochrome glyphs enter this layer. The system handles the glass
// material behind them. Sample coverage, never the screen or another window.
[[ stitchable ]] half4 resonaLens(float2 p, SwiftUI::Layer glyphs,
                                 float2 center, float2 radii, float lift, float dark) {
    float2 d = p - center;
    float flat = max(0.0f, radii.x - radii.y);
    float2 q = d - float2(clamp(d.x, -flat, flat), 0.0f);
    float radius = length(q);
    float depth = radii.y - radius;
    if (depth <= 0.0f || lift <= 0.0f) return glyphs.sample(p);

    float2 normal = q / max(radius, 0.001f);
    float edge = smoothstep(0.0f, 3.5f, depth) * (1.0f - smoothstep(3.5f, 13.0f, depth));
    float2 uv = p - lift * (d * (0.085f * smoothstep(0.0f, 12.0f, depth))
                            + normal * (3.3f * edge));
    half4 base = glyphs.sample(uv);
    if (edge <= 0.0f) return base;

    // A sub-point spectral edge. Reconstruct premultiplied alpha so both
    // black and white icons composite correctly over transparent glass.
    float2 offset = normal * (0.52f * lift * edge);
    half3 coverage = half3(glyphs.sample(uv + offset).a, base.a, glyphs.sample(uv - offset).a);
    half alpha = max(coverage.r, max(coverage.g, coverage.b));
    return half4(dark > 0.5f ? coverage : half3(alpha) - coverage, alpha);
}
