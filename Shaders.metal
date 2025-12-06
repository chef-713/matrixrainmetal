#include <metal_stdlib>
using namespace metal;

struct Vertex {
    float2 position;
    float2 texCoord;
    float4 color;
};

struct VertexOut {
    float4 position [[position]];
    float2 texCoord;
    float4 color;
};

vertex VertexOut vertex_main(const device Vertex* vertices [[buffer(0)]],
                              uint vid [[vertex_id]]) {
    VertexOut out;
    out.position = float4(vertices[vid].position, 0.0, 1.0);
    out.texCoord = vertices[vid].texCoord;
    out.color = vertices[vid].color;
    return out;
}

fragment float4 fragment_main(VertexOut in [[stage_in]],
                               texture2d<float> texture [[texture(0)]]) {
    constexpr sampler textureSampler(mag_filter::linear, min_filter::linear);
    
    float4 texColor = texture.sample(textureSampler, in.texCoord);
    
    // Use texture alpha and apply color
    return float4(in.color.rgb * texColor.a, texColor.a * in.color.a);
}

fragment float4 fragment_glow(VertexOut in [[stage_in]]) {
    // Calculate distance from center (0.5, 0.5)
    float2 center = float2(0.5, 0.5);
    float dist = distance(in.texCoord, center);
    
    // Soft glow falloff (Gaussian-ish)
    // 0.0 at center, 0.5 at edge
    float glow = 1.0 - smoothstep(0.0, 0.5, dist);
    glow = pow(glow, 2.0); // Make it fall off faster
    
    return float4(in.color.rgb, in.color.a * glow);
}
