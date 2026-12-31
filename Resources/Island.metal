#include <metal_stdlib>
using namespace metal;

// SwiftUI supplies positions in points. Only the corner bands need curved coverage.
// Subtracting the product rounds a little less than a circle, matching the continuous corners.
static float corner(float2 p, float radius) {
    float2 q = max(p, 0.0f) / radius;
    float2 sq = q * q;
    return (sq.x + sq.y - 0.28f * sq.x * sq.y - 1.0f) * (0.5f * radius);
}

[[ stitchable ]] half4 islandShell(float2 position, float4 bounds, float4 geometry) {
    float2 p = position - bounds.xy;
    float x = abs(p.x - bounds.z * 0.5f) - (bounds.z * 0.5f - geometry.x);
    float lip = geometry.y;
    float radius = min(geometry.z, bounds.w * 0.5f);
    float distance = x;
    if (x >= lip) return half4(0);
    if (p.y < lip && x > 0.0f) {
        distance = -corner(float2(lip - x, lip - p.y), lip);
    } else if (p.y > bounds.w - radius && x > -radius) {
        distance = corner(float2(x + radius, p.y - bounds.w + radius), radius);
    }
    return half4(0, 0, 0, saturate(0.5f - distance * geometry.w));
}

// Over an opaque black island, painting two narrow black strips is equivalent to
// masking the whole scrolling layer, without an intermediate list-sized texture.
[[ stitchable ]] half4 islandScrollEdge(float2 position, float4 bounds, float bottom) {
    float t = (position.y - bounds.y) / bounds.w;
    return half4(0, 0, 0, smoothstep(0.0f, 1.0f, bottom > 0 ? t : 1.0f - t));
}

// The lifted row's silhouette and soft shadow share one distance evaluation.
[[ stitchable ]] half4 islandLift(float2 position, float4 bounds, float4 style) {
    float2 halfSize = bounds.zw * 0.5f;
    float2 q = abs(position - bounds.xy - halfSize) - halfSize + style.x + style.y;
    float d = length(max(q, 0.0f)) + min(max(q.x, q.y), 0.0f) - style.y;
    half fill = half(saturate(0.5f - d * style.w) * style.z);
    half shadow = 0.5h * half(exp2(-max(d, 0.0f) * 0.42f));
    return half4(fill, fill, fill, fill + shadow * (1.0h - fill));
}
